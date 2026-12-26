import Foundation

/// 垃圾扫描器：按分类后台扫描，进度回调到主线程。
/// 分类与任务体系参考 CleanMyMac 5 的 SystemJunkScanning / TrashJunkScanning（见分析手记 §三）。
final class JunkScanner {
    private let fm = FileManager.default
    private var cancelled = false
    private let scanQueue = DispatchQueue(label: "local.bart222.BenClean.junkscan", qos: .userInitiated)

    func cancel() { cancelled = true }

    /// 本次扫描应包含的分类（Xcode 垃圾仅在检测到 Xcode 时出现）
    func activeCategories() -> [JunkCategoryID] {
        var cats: [JunkCategoryID] = [.systemCaches, .logs, .trash]
        if hasXcode() { cats.append(.xcode) }
        cats.append(.installers)
        return cats
    }

    private func hasXcode() -> Bool {
        if fm.fileExists(atPath: "/Applications/Xcode.app") { return true }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run(); p.waitUntilExit() } catch { return false }
        return p.terminationStatus == 0
    }

    /// 全量扫描；onProgress/onFinished 均在主线程回调
    func scan(onProgress: @escaping (JunkScanProgress) -> Void,
              onFinished: @escaping ([JunkGroup]) -> Void) {
        cancelled = false
        scanQueue.async { [weak self] in
            guard let self else { return }
            let cats = self.activeCategories()
            var groups: [JunkGroup] = []
            for (i, cat) in cats.enumerated() {
                if self.cancelled { break }
                DispatchQueue.main.async {
                    onProgress(JunkScanProgress(category: cat, categoryIndex: i,
                                                totalCategories: cats.count, foundItems: 0))
                }
                let g = JunkGroup(category: cat)
                switch cat {
                case .systemCaches: g.items = self.scanCaches()
                case .logs: g.items = self.scanLogs()
                case .trash: g.items = self.scanTrash()
                case .xcode: g.items = self.scanXcode()
                case .installers: g.items = self.scanInstallers()
                }
                groups.append(g)
                let found = g.items.count
                DispatchQueue.main.async {
                    onProgress(JunkScanProgress(category: cat, categoryIndex: i,
                                                totalCategories: cats.count, foundItems: found))
                }
            }
            DispatchQueue.main.async { onFinished(groups) }
        }
    }

    // ===== 各分类扫描 =====

    /// 顶层目录条目 → JunkItem 列表（含递归大小）
    private func items(in dir: URL, category: JunkCategoryID,
                       skipNames: Set<String> = [], suffixFilter: ((String) -> Bool)? = nil) -> [JunkItem] {
        guard let entries = try? fm.contentsOfDirectory(at: dir,
                        includingPropertiesForKeys: [.isDirectoryKey],
                        options: [.skipsHiddenFiles]) else { return [] }
        var out: [JunkItem] = []
        for e in entries {
            let name = e.lastPathComponent
            if skipNames.contains(name) { continue }
            if let f = suffixFilter, !f(name) { continue }
            let isDir = (try? e.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            out.append(JunkItem(url: e, category: category, name: name,
                                size: SizeUtil.sizeOf(e), isDirectory: isDir))
        }
        return out
    }

    private func scanCaches() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let selfID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
        var out: [JunkItem] = []
        out += items(in: home.appendingPathComponent("Library/Caches"),
                     category: .systemCaches, skipNames: [selfID])
        out += items(in: URL(fileURLWithPath: "/Library/Caches"),
                     category: .systemCaches, skipNames: [selfID])
        return out
    }

    private func scanLogs() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        var out: [JunkItem] = []
        out += items(in: home.appendingPathComponent("Library/Logs"), category: .logs)
        out += items(in: URL(fileURLWithPath: "/Library/Logs"), category: .logs)
        return out
    }

    private func scanTrash() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        var seen = Set<String>()
        var out: [JunkItem] = []

        func collect(_ dir: URL, label: String?) {
            guard let entries = try? fm.contentsOfDirectory(at: dir,
                            includingPropertiesForKeys: [.isDirectoryKey],
                            options: [.skipsHiddenFiles]) else { return }
            for e in entries {
                let std = e.standardizedFileURL.resolvingSymlinksInPath().path
                if seen.contains(std) { continue }
                seen.insert(std)
                let name = label == nil ? e.lastPathComponent : "\(label!) · \(e.lastPathComponent)"
                let isDir = (try? e.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                out.append(JunkItem(url: e, category: .trash, name: name,
                                    size: SizeUtil.sizeOf(e), isDirectory: isDir))
            }
        }

        collect(home.appendingPathComponent(".Trash"), label: nil)
        // 各挂载卷的 .Trashes/<uid>/
        let volumes = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        if let vols = try? fm.contentsOfDirectory(at: volumes,
                         includingPropertiesForKeys: [.isDirectoryKey],
                         options: [.skipsHiddenFiles]) {
            for v in vols {
                let trashes = v.appendingPathComponent(".Trashes", isDirectory: true)
                guard fm.fileExists(atPath: trashes.path) else { continue }
                if let uids = try? fm.contentsOfDirectory(at: trashes,
                     includingPropertiesForKeys: [.isDirectoryKey],
                     options: [.skipsHiddenFiles]) {
                    for uid in uids {
                        collect(uid, label: v.lastPathComponent)
                    }
                }
            }
        }
        return out
    }

    private func scanXcode() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let dev = home.appendingPathComponent("Library/Developer", isDirectory: true)
        // 名称变体都要覆盖：真实目录是 "iOS DeviceSupport"（DeviceSupport 连写），
        // 旧版 Xcode 才是 "iOS Device Support" 三词写法
        var candidates: [(String, URL)] = [
            ("DerivedData", dev.appendingPathComponent("Xcode/DerivedData")),
            ("Archives", dev.appendingPathComponent("Xcode/Archives")),
            ("iOS 设备支持", dev.appendingPathComponent("Xcode/iOS Device Support")),
            ("iOS 设备支持", dev.appendingPathComponent("Xcode/iOS DeviceSupport")),
            ("watchOS 设备支持", dev.appendingPathComponent("Xcode/watchOS Device Support")),
            ("watchOS 设备支持", dev.appendingPathComponent("Xcode/watchOS DeviceSupport")),
            ("模拟器缓存", dev.appendingPathComponent("CoreSimulator/Caches")),
            ("模拟器设备数据", dev.appendingPathComponent("CoreSimulator/Devices")),
            ("Xcode 下载缓存", dev.appendingPathComponent("DVTDownloads")),
            ("CoreDevice 数据", dev.appendingPathComponent("CoreDevice"))
        ]
        var out: [JunkItem] = []
        var seenPaths = Set<String>()
        for (name, url) in candidates {
            let std = url.standardizedFileURL.path
            guard fm.fileExists(atPath: url.path), !seenPaths.contains(std) else { continue }
            seenPaths.insert(std)
            out.append(JunkItem(url: url, category: .xcode, name: name,
                                size: SizeUtil.sizeOf(url), isDirectory: true))
        }
        return out
    }

    private func scanInstallers() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads", isDirectory: true)
        return items(in: downloads, category: .installers) { name in
            let lower = name.lowercased()
            return lower.hasSuffix(".dmg") || lower.hasSuffix(".pkg") || lower.hasSuffix(".mpkg")
        }
    }
}
