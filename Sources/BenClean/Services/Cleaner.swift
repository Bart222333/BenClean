import Darwin
import Foundation

/// 删除执行器：
/// 1. 支持分级删除：用户应用/残留/安装包优先移入废纸篓（trashItem），缓存/日志/废纸篓走物理直删；
/// 2. 支持仅清空容器内部子项（保留 DerivedData 等外层目录壳）；
/// 3. 支持删除 LaunchAgents/LaunchDaemons 前先执行 launchctl bootout 停止后台服务；
/// 4. 权限受限项（含 ~/Library 下的 root 残留文件）统一通过 osascript `on run argv` + `quoted form of` 提权执行，彻底杜绝文件名引号/特殊字符命令注入。
final class Cleaner {
    struct Target {
        let url: URL
        var preferTrash: Bool = false
        var cleanContentsOnly: Bool = false
        var bootoutLaunchJob: Bool = false
    }

    struct Outcome {
        var deleted: [URL] = []
        var failed: [URL] = []
        var usedAdmin = false
        var adminCancelled = false
    }

    private let fm = FileManager.default
    private let workQueue = DispatchQueue(label: "local.bart222.BenClean.clean", qos: .userInitiated)

    func delete(targets: [Target], completion: @escaping (Outcome) -> Void) {
        workQueue.async { [weak self] in
            guard let self else { return }
            var outcome = Outcome()

            // 记录每个顶层 Target 展开后的待提权子路径与先期结果
            struct PendingAdminItem {
                let target: Target
                let concretePaths: [String]
                let bootoutPaths: [String]
            }
            var pendingAdmins: [PendingAdminItem] = []
            let uid = getuid()

            for target in targets {
                let url = target.url
                guard self.fm.fileExists(atPath: url.path) else {
                    // 目标已不存在，视作已清理
                    outcome.deleted.append(url)
                    continue
                }

                // 用户级 LaunchAgents 先在当前 GUI session 执行 bootout
                if target.bootoutLaunchJob && self.isUserLaunchAgent(url) {
                    self.runUserLaunchctlBootout(plistPath: url.path, uid: uid)
                }

                if target.cleanContentsOnly {
                    // 仅清空容器目录内部所有直接子项，保留目录壳
                    guard let children = try? self.fm.contentsOfDirectory(
                        at: url,
                        includingPropertiesForKeys: nil,
                        options: []
                    ) else {
                        pendingAdmins.append(PendingAdminItem(
                            target: target,
                            concretePaths: [url.path],
                            bootoutPaths: []
                        ))
                        continue
                    }
                    if children.isEmpty {
                        outcome.deleted.append(url)
                        continue
                    }
                    var failedChildrenForAdmin: [String] = []
                    var hardFailed = false
                    for child in children {
                        if IgnoreListStore.shared.shouldIgnore(url: child) { continue }
                        do {
                            try self.removeSingle(child, preferTrash: target.preferTrash)
                        } catch {
                            if self.shouldFallbackToAdmin(error: error, url: child) {
                                failedChildrenForAdmin.append(child.path)
                            } else {
                                hardFailed = true
                            }
                        }
                    }
                    if !failedChildrenForAdmin.isEmpty {
                        pendingAdmins.append(PendingAdminItem(
                            target: target,
                            concretePaths: failedChildrenForAdmin,
                            bootoutPaths: []
                        ))
                    } else if hardFailed {
                        outcome.failed.append(url)
                    } else {
                        outcome.deleted.append(url)
                    }
                } else {
                    // 系统级 LaunchAgents / LaunchDaemons 必须走管理员 bootout + 删除，避免遗留活跃守护进程
                    if target.bootoutLaunchJob && self.isSystemLaunchJob(url) {
                        pendingAdmins.append(PendingAdminItem(
                            target: target,
                            concretePaths: [url.path],
                            bootoutPaths: [url.path]
                        ))
                        continue
                    }

                    do {
                        try self.removeSingle(url, preferTrash: target.preferTrash)
                        outcome.deleted.append(url)
                    } catch {
                        if self.shouldFallbackToAdmin(error: error, url: url) {
                            let bootouts = (target.bootoutLaunchJob && self.isSystemLaunchJob(url)) ? [url.path] : []
                            pendingAdmins.append(PendingAdminItem(
                                target: target,
                                concretePaths: [url.path],
                                bootoutPaths: bootouts
                            ))
                        } else {
                            outcome.failed.append(url)
                        }
                    }
                }
            }

            if !pendingAdmins.isEmpty {
                let allDeletePaths = pendingAdmins.flatMap { $0.concretePaths }
                let allBootoutPaths = pendingAdmins.flatMap { $0.bootoutPaths }
                let adminRes = self.deleteWithAdmin(deletePaths: allDeletePaths, bootoutPaths: allBootoutPaths)
                outcome.usedAdmin = adminRes.invoked && !adminRes.cancelled
                outcome.adminCancelled = adminRes.cancelled

                for item in pendingAdmins {
                    let allGone = item.concretePaths.allSatisfy { !self.fm.fileExists(atPath: $0) }
                    if allGone {
                        outcome.deleted.append(item.target.url)
                    } else {
                        outcome.failed.append(item.target.url)
                    }
                }
            }

            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func removeSingle(_ url: URL, preferTrash: Bool) throws {
        if preferTrash {
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                return
            } catch let err as NSError {
                // 若所在卷不支持废纸篓但当前用户有直接写权限，则尝试直删；否则抛出交由上层决定是否提权
                if err.domain == NSCocoaErrorDomain && err.code == NSFeatureUnsupportedError {
                    try fm.removeItem(at: url)
                    return
                }
                throw err
            }
        } else {
            try fm.removeItem(at: url)
        }
    }

    /// 判断删除失败是否应走管理员提权兜底（涵盖 /Library、/Applications 以及 ~/Library 下由 pkg 创建的 root:wheel 文件）
    private func shouldFallbackToAdmin(error: Error, url: URL) -> Bool {
        let nsErr = error as NSError
        if nsErr.domain == NSCocoaErrorDomain {
            if nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileWriteVolumeReadOnlyError {
                // 只读卷不提权，仅权限不足提权
                return nsErr.code == NSFileWriteNoPermissionError
            }
            if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError,
               underlying.domain == NSPOSIXErrorDomain,
               (underlying.code == Int(EACCES) || underlying.code == Int(EPERM)) {
                return true
            }
        }
        if nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM)) {
            return true
        }
        // 非用户主目录下的删除失败（如 /Applications 或 /Library）默认允许尝试一次提权
        let homePrefix = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path + "/"
        if !url.standardizedFileURL.path.hasPrefix(homePrefix) {
            return true
        }
        return false
    }

    private func isUserLaunchAgent(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        let homeLA = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/LaunchAgents").standardizedFileURL.path + "/"
        return p.hasPrefix(homeLA) && p.lowercased().hasSuffix(".plist")
    }

    private func isSystemLaunchJob(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return (p.hasPrefix("/Library/LaunchAgents/") || p.hasPrefix("/Library/LaunchDaemons/"))
            && p.lowercased().hasSuffix(".plist")
    }

    private func runUserLaunchctlBootout(plistPath: String, uid: uid_t) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(uid)", plistPath]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
    }

    /// 通过 `osascript -e 'on run argv'` + AppleScript 原生 `quoted form of` 安全传递参数，
    /// 彻底避免将任意文件名拼入 AppleScript/Shell 代码字面量引发的引号破壳与 root 命令注入。
    private func deleteWithAdmin(deletePaths: [String], bootoutPaths: [String]) -> (invoked: Bool, cancelled: Bool) {
        guard !deletePaths.isEmpty else { return (false, false) }

        // argv 协议：第 1 个参数为当前用户 UID，第 2 个参数为 bootout 数量，随后是 bootout plist 路径与待 rm -rf 路径
        let appleScript = """
        on run argv
            set userUID to item 1 of argv
            set bootCount to (item 2 of argv) as integer
            set totalCount to count of argv
            set scriptLines to {}
            if bootCount > 0 then
                repeat with i from 3 to (2 + bootCount)
                    set p to item i of argv
                    if p starts with "/Library/LaunchAgents/" then
                        set end of scriptLines to "/bin/launchctl bootout gui/" & userUID & " " & (quoted form of p) & " >/dev/null 2>&1 || true"
                    end if
                    set end of scriptLines to "/bin/launchctl bootout system " & (quoted form of p) & " >/dev/null 2>&1 || true"
                end repeat
            end if
            if totalCount >= (3 + bootCount) then
                set rmCmd to "/bin/rm -rf --"
                repeat with i from (3 + bootCount) to totalCount
                    set p to item i of argv
                    set rmCmd to rmCmd & " " & (quoted form of p)
                end repeat
                set end of scriptLines to rmCmd
            end if
            set AppleScript's text item delimiters to " ; "
            set fullCmd to scriptLines as text
            set AppleScript's text item delimiters to ""
            do shell script fullCmd with administrator privileges with prompt "BenClean 需要管理员权限来清理受保护的系统位置文件。"
        end run
        """

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        var args = ["-e", appleScript, "--", "\(getuid())", "\(bootoutPaths.count)"]
        args.append(contentsOf: bootoutPaths)
        args.append(contentsOf: deletePaths)
        p.arguments = args

        let errPipe = Pipe()
        p.standardOutput = Pipe()
        p.standardError = errPipe

        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8) ?? ""
                // AppleScript 用户点击取消错误码为 -128
                let cancelled = errText.contains("(-128)") || errText.lowercased().contains("user canceled")
                return (true, cancelled)
            }
            return (true, false)
        } catch {
            return (false, false)
        }
    }
}
