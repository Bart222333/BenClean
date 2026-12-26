import Foundation

/// 删除执行器：先FileManager直删；非用户目录下权限失败的，批量走 osascript 管理员授权兜底。
/// （CleanMyMac 用常驻特权 Agent，BenClean 简化为按需授权，见分析手记 §六）
final class Cleaner {
    struct Outcome {
        var deleted: [URL] = []
        var failed: [URL] = []
        var usedAdmin = false
    }

    private let fm = FileManager.default
    private let workQueue = DispatchQueue(label: "local.bart222.BenClean.clean", qos: .userInitiated)

    func delete(urls: [URL], completion: @escaping (Outcome) -> Void) {
        workQueue.async { [weak self] in
            guard let self else { return }
            var outcome = Outcome()
            var adminCandidates: [URL] = []
            let homePath = NSHomeDirectory()

            for url in urls {
                do {
                    try self.fm.removeItem(at: url)
                    outcome.deleted.append(url)
                } catch {
                    if !url.path.hasPrefix(homePath) {
                        adminCandidates.append(url)
                    } else {
                        outcome.failed.append(url)
                    }
                }
            }

            if !adminCandidates.isEmpty {
                outcome.usedAdmin = true
                self.deleteWithAdmin(adminCandidates)
                for url in adminCandidates {
                    if fm.fileExists(atPath: url.path) {
                        outcome.failed.append(url)
                    } else {
                        outcome.deleted.append(url)
                    }
                }
            }

            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// 用一次 osascript「with administrator privileges」批量 rm -rf
    private func deleteWithAdmin(_ urls: [URL]) {
        func shellQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let joined = urls.map { shellQuote($0.path) }.joined(separator: " ")
        let script = "do shell script \"rm -rf \(joined)\" with administrator privileges with prompt \"BenClean 需要管理员权限来删除系统位置的文件。\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            // osascript 启动失败：全部计为失败由上层处理
        }
    }
}
