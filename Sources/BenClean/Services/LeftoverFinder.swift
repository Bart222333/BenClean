import Foundation

/// 残留文件查找器：按 bundle id / 显示名在标准 Library 目录中查找应用关联文件。
/// 查找器拆分思路参考 CleanMyMac UninstallerScanning 的 23 个 CM*Fetcher（见分析手记 §四）。
final class LeftoverFinder {
    private let fm = FileManager.default

    /// 搜索根目录 → 友好分类名
    private func searchRoots() -> [(URL, String)] {
        let home = fm.homeDirectoryForCurrentUser
        let lib = home.appendingPathComponent("Library", isDirectory: true)
        var roots: [(URL, String)] = [
            (lib.appendingPathComponent("Application Support", isDirectory: true), "支持文件"),
            (lib.appendingPathComponent("Caches", isDirectory: true), "缓存"),
            (lib.appendingPathComponent("Preferences", isDirectory: true), "偏好设置"),
            (lib.appendingPathComponent("Logs", isDirectory: true), "日志"),
            (lib.appendingPathComponent("Saved Application State", isDirectory: true), "窗口状态"),
            (lib.appendingPathComponent("Cookies", isDirectory: true), "Cookies"),
            (lib.appendingPathComponent("Application Scripts", isDirectory: true), "脚本"),
            (lib.appendingPathComponent("Containers", isDirectory: true), "沙盒容器"),
            (lib.appendingPathComponent("Group Containers", isDirectory: true), "共享容器"),
            (lib.appendingPathComponent("WebKit", isDirectory: true), "WebKit"),
            (lib.appendingPathComponent("HTTPStems", isDirectory: true), "HTTPStems"),
            (lib.appendingPathComponent("LaunchAgents", isDirectory: true), "登录项"),
            (lib.appendingPathComponent("Developer/Xcode/DerivedData", isDirectory: true), "DerivedData"),
            (URL(fileURLWithPath: "/Library/Application Support", isDirectory: true), "支持文件"),
            (URL(fileURLWithPath: "/Library/Caches", isDirectory: true), "缓存"),
            (URL(fileURLWithPath: "/Library/Preferences", isDirectory: true), "偏好设置"),
            (URL(fileURLWithPath: "/Library/Logs", isDirectory: true), "日志"),
            (URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), "登录项"),
            (URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), "守护进程"),
            (URL(fileURLWithPath: "/Library/PrivilegedHelperTools", isDirectory: true), "特权助手"),
            (URL(fileURLWithPath: "/Library/Extensions", isDirectory: true), "内核扩展")
        ]
        return roots
    }

    private func kindLabel(for rootName: String) -> String { rootName }

    /// 查找残留；completion 在主线程回调
    func findLeftovers(for app: AppEntry, completion: @escaping ([LeftoverItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = self.fm
            let selfID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
            let bundleID = app.bundleID.lowercased()
            let displayName = app.displayName
            let useName = displayName.count >= 3
            var seen = Set<String>()
            var out: [LeftoverItem] = []

            for (root, kind) in self.searchRoots() {
                guard fm.fileExists(atPath: root.path) else { continue }
                guard let entries = try? fm.contentsOfDirectory(at: root,
                            includingPropertiesForKeys: [.isDirectoryKey],
                            options: [.skipsHiddenFiles]) else { continue }
                for e in entries {
                    let nameLC = e.lastPathComponent.lowercased()
                    var matched = false
                    if !bundleID.isEmpty && nameLC.contains(bundleID) { matched = true }
                    if !matched && useName && nameLC.contains(displayName.lowercased()) { matched = true }
                    if !matched { continue }
                    // 排除 BenClean 自身的条目（精确匹配，避免前缀误伤如 BenCleanTest）
                    let nameNoExt = (e.lastPathComponent as NSString).deletingPathExtension.lowercased()
                    if nameNoExt == selfID.lowercased() { continue }
                    let std = e.standardizedFileURL.path
                    if seen.contains(std) { continue }
                    seen.insert(std)
                    out.append(LeftoverItem(url: e, name: e.lastPathComponent,
                                            size: SizeUtil.sizeOf(e),
                                            kindDescription: self.kindLabel(for: kind)))
                }
            }

            // 按大小降序
            out.sort { $0.size > $1.size }
            DispatchQueue.main.async { completion(out) }
        }
    }
}
