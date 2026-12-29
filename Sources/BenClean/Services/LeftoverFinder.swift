import Foundation

/// 残留文件查找器：按 Bundle ID 段边界（高置信度，默认勾选）与显示名词边界（疑似关联，默认不勾选）
/// 在标准 Library 目录中查找应用关联文件，并内置 macOS 系统组件硬白名单保护。
final class LeftoverFinder {
    private let fm = FileManager.default

    private struct SearchRoot {
        let url: URL
        let kind: String
        let allowDisplayNameMatch: Bool
    }

    /// 搜索根目录 → 分类名与是否允许按显示名模糊匹配
    private func searchRoots() -> [SearchRoot] {
        let home = fm.homeDirectoryForCurrentUser
        let lib = home.appendingPathComponent("Library", isDirectory: true)
        return [
            SearchRoot(url: lib.appendingPathComponent("Application Support", isDirectory: true), kind: "支持文件", allowDisplayNameMatch: true),
            SearchRoot(url: lib.appendingPathComponent("Caches", isDirectory: true), kind: "缓存", allowDisplayNameMatch: true),
            SearchRoot(url: lib.appendingPathComponent("Preferences", isDirectory: true), kind: "偏好设置", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("Logs", isDirectory: true), kind: "日志", allowDisplayNameMatch: true),
            SearchRoot(url: lib.appendingPathComponent("Saved Application State", isDirectory: true), kind: "窗口状态", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("Cookies", isDirectory: true), kind: "Cookies", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("Application Scripts", isDirectory: true), kind: "脚本", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("Containers", isDirectory: true), kind: "沙盒容器", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("Group Containers", isDirectory: true), kind: "共享容器", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("WebKit", isDirectory: true), kind: "WebKit", allowDisplayNameMatch: true),
            SearchRoot(url: lib.appendingPathComponent("HTTPStorages", isDirectory: true), kind: "HTTP 存储", allowDisplayNameMatch: false),
            SearchRoot(url: lib.appendingPathComponent("LaunchAgents", isDirectory: true), kind: "登录项", allowDisplayNameMatch: false),
            SearchRoot(url: URL(fileURLWithPath: "/Library/Application Support", isDirectory: true), kind: "系统支持文件", allowDisplayNameMatch: true),
            SearchRoot(url: URL(fileURLWithPath: "/Library/Caches", isDirectory: true), kind: "系统缓存", allowDisplayNameMatch: true),
            SearchRoot(url: URL(fileURLWithPath: "/Library/Preferences", isDirectory: true), kind: "系统偏好设置", allowDisplayNameMatch: false),
            SearchRoot(url: URL(fileURLWithPath: "/Library/Logs", isDirectory: true), kind: "系统日志", allowDisplayNameMatch: true),
            SearchRoot(url: URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), kind: "系统登录项", allowDisplayNameMatch: false),
            SearchRoot(url: URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), kind: "守护进程", allowDisplayNameMatch: false),
            SearchRoot(url: URL(fileURLWithPath: "/Library/PrivilegedHelperTools", isDirectory: true), kind: "特权助手", allowDisplayNameMatch: false)
        ]
    }

    /// 系统核心目录与通用泛词保护表（永不作为第三方 App 残留返回）
    private static let protectedExactNames: Set<String> = [
        "apple", "icloud", "clouddocs", "keychains", "mobilesync", "safari",
        "mail", "messages", "notes", "photos", "music", "podcasts", "tv",
        "addressbook", "calendars", "reminders", "dock", "finder", "spotlight",
        "knowledge", "accounts", "coresimulator", "xcode", "caches", "logs",
        "preferences", "launchagents", "launchdaemons", "extensions", "webkit"
    ]

    /// 过于宽泛的英文单词禁止用于显示名匹配
    private static let genericDisplayNames: Set<String> = [
        "app", "mac", "macos", "pro", "lite", "free", "plus", "mini",
        "helper", "agent", "daemon", "service", "updater", "installer",
        "client", "server", "player", "viewer", "editor", "reader",
        "studio", "tools", "tool", "utility", "utilities", "manager",
        "browser", "terminal", "monitor", "launcher", "cleaner"
    ]

    /// 查找残留；completion 在主线程回调
    func findLeftovers(for app: AppEntry, completion: @escaping ([LeftoverItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let selfID = (Bundle.main.bundleIdentifier ?? "local.bart222.BenClean").lowercased()
            let bundleID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let displayName = app.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let canUseName = Self.isValidDisplayNameForSearch(displayName)

            var seen = Set<String>()
            var out: [LeftoverItem] = []

            for root in self.searchRoots() {
                guard self.fm.fileExists(atPath: root.url.path) else { continue }
                guard let entries = try? self.fm.contentsOfDirectory(
                    at: root.url,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for e in entries {
                    let rawName = e.lastPathComponent
                    if Self.isProtectedSystemEntry(rawName, selfBundleID: selfID) { continue }
                    if IgnoreListStore.shared.shouldIgnore(url: e) { continue }

                    let nameLC = rawName.lowercased()
                    var highConfidence = false
                    var matched = false

                    if Self.matchesBundleID(fileNameLC: nameLC, bundleID: bundleID) {
                        matched = true
                        highConfidence = true
                    } else if root.allowDisplayNameMatch && canUseName &&
                              Self.matchesDisplayName(fileNameLC: nameLC, displayName: displayName) {
                        matched = true
                        highConfidence = false
                    }

                    guard matched else { continue }
                    let std = e.standardizedFileURL.path
                    guard seen.insert(std).inserted else { continue }

                    out.append(LeftoverItem(
                        url: e,
                        name: rawName,
                        size: SizeUtil.sizeOf(e),
                        kindDescription: root.kind,
                        isHighConfidence: highConfidence
                    ))
                }
            }

            // 高置信度排前面，同级按占用大小降序
            out.sort {
                if $0.isHighConfidence != $1.isHighConfidence {
                    return $0.isHighConfidence && !$1.isHighConfidence
                }
                return $0.size > $1.size
            }
            DispatchQueue.main.async { completion(out) }
        }
    }

    // ===== 匹配规则（暴露为 internal static 便于独立测试验证） =====

    static func isProtectedSystemEntry(_ rawName: String, selfBundleID: String) -> Bool {
        let lower = rawName.lowercased()
        let noExt = (lower as NSString).deletingPathExtension
        // 严禁触碰任何 Apple 官方命名空间（含 group.com.apple.* 或 <TeamID>.com.apple.*）
        if lower.hasPrefix("com.apple.") || lower.contains(".com.apple.") { return true }
        if lower == "benclean" || noExt == selfBundleID || lower.hasPrefix(selfBundleID + ".") { return true }
        if IgnoreListStore.isBuiltInProtectedName(rawName) { return true }
        if protectedExactNames.contains(lower) || protectedExactNames.contains(noExt) { return true }
        return false
    }

    /// Bundle ID 段边界匹配：
    /// 命中示例：`com.foo.bar.plist`、`com.foo.bar.helper`、`TEAMID.com.foo.bar`、`com.foo.bar-2026.log`
    /// 拒绝示例：`com.foo.barpro.plist`、`mycom.foo.bar`（杜绝前缀/子串连坐）
    static func matchesBundleID(fileNameLC: String, bundleID: String) -> Bool {
        guard !bundleID.isEmpty, bundleID.contains(".") else { return false }
        let segments = bundleID.split(separator: ".")
        // 少于 3 段的简短 ID（如 local.foo）要求去扩展名后精确相等，防止误伤同前缀所有项
        if segments.count < 3 {
            let noExt = (fileNameLC as NSString).deletingPathExtension
            return fileNameLC == bundleID || noExt == bundleID
        }

        let boundaryChars: Set<Character> = [".", "-", "_", " "]
        var searchRange = fileNameLC.startIndex..<fileNameLC.endIndex
        while let range = fileNameLC.range(of: bundleID, range: searchRange) {
            let leftOK: Bool = (range.lowerBound == fileNameLC.startIndex)
                || boundaryChars.contains(fileNameLC[fileNameLC.index(before: range.lowerBound)])
            let rightOK: Bool = (range.upperBound == fileNameLC.endIndex)
                || boundaryChars.contains(fileNameLC[range.upperBound])
            if leftOK && rightOK {
                return true
            }
            searchRange = range.upperBound..<fileNameLC.endIndex
        }
        return false
    }

    static func isValidDisplayNameForSearch(_ displayName: String) -> Bool {
        let lower = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, !genericDisplayNames.contains(lower), !protectedExactNames.contains(lower) else {
            return false
        }
        let hasNonASCII = lower.unicodeScalars.contains { !$0.isASCII }
        // 中文/日文等非 ASCII 名称至少 2 个字符；纯英文/ASCII 名称至少 3 个字符
        return hasNonASCII ? (lower.count >= 2) : (lower.count >= 3)
    }

    /// 显示名完整词边界匹配：
    /// 前后必须为字符串首尾或非字母数字分隔符，杜绝 `Ray` 命中 `Raycast`、`Arc` 命中 `Archiver`/`Search`。
    static func matchesDisplayName(fileNameLC: String, displayName: String) -> Bool {
        let target = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return false }

        func isWordChar(_ c: Character) -> Bool {
            c.isLetter || c.isNumber
        }

        var searchRange = fileNameLC.startIndex..<fileNameLC.endIndex
        while let range = fileNameLC.range(of: target, range: searchRange) {
            let leftOK: Bool = (range.lowerBound == fileNameLC.startIndex)
                || !isWordChar(fileNameLC[fileNameLC.index(before: range.lowerBound)])
            let rightOK: Bool = (range.upperBound == fileNameLC.endIndex)
                || !isWordChar(fileNameLC[range.upperBound])
            if leftOK && rightOK {
                return true
            }
            searchRange = range.upperBound..<fileNameLC.endIndex
        }
        return false
    }
}
