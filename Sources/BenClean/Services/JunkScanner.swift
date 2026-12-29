import Darwin
import Foundation

/// 垃圾扫描器：按分类后台扫描，进度回调到主线程。
/// 分类与任务体系参考 CleanMyMac 5 的 SystemJunkScanning / TrashJunkScanning（见分析手记 §三），
/// 并强化本机安全边界：废纸篓跳过 SMB/NFS 等网络挂载卷（绝不触碰 NAS）且仅限当前 UID；
/// Xcode 的 Archives 与模拟器整机 Devices 默认不勾选且清理时仅清空目录内部子项。
final class JunkScanner {
    private let fm = FileManager.default
    private let lock = NSLock()
    private var _cancelled = false
    private let scanQueue = DispatchQueue(label: "local.bart222.BenClean.junkscan", qos: .userInitiated)

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    func cancel() {
        lock.lock()
        _cancelled = true
        lock.unlock()
    }

    /// 本次扫描应包含的分类（Xcode 垃圾仅在检测到 Xcode 或 Developer 目录存在时出现）
    func activeCategories() -> [JunkCategoryID] {
        var cats: [JunkCategoryID] = [.systemCaches, .logs, .trash]
        if hasXcode() { cats.append(.xcode) }
        cats.append(.installers)
        return cats
    }

    private func hasXcode() -> Bool {
        if fm.fileExists(atPath: "/Applications/Xcode.app") { return true }
        let devXcode = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode")
        if fm.fileExists(atPath: devXcode.path) { return true }
        return false
    }

    /// 全量扫描；onProgress/onFinished 均在主线程回调
    func scan(onProgress: @escaping (JunkScanProgress) -> Void,
              onFinished: @escaping ([JunkGroup]) -> Void) {
        lock.lock()
        _cancelled = false
        lock.unlock()

        scanQueue.async { [weak self] in
            guard let self else { return }
            let cats = self.activeCategories()
            var groups: [JunkGroup] = []
            for (i, cat) in cats.enumerated() {
                if self.isCancelled { break }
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

    private static let metadataSkipNames: Set<String> = [".DS_Store", ".localized"]

    /// 顶层目录条目 → JunkItem 列表（含递归物理大小）
    private func items(in dir: URL,
                       category: JunkCategoryID,
                       includeHidden: Bool = false,
                       skipNames: Set<String> = [],
                       suffixFilter: ((String) -> Bool)? = nil) -> [JunkItem] {
        let opts: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: opts
        ) else { return [] }

        var out: [JunkItem] = []
        for e in entries {
            if isCancelled { break }
            let name = e.lastPathComponent
            if Self.metadataSkipNames.contains(name) || skipNames.contains(name) { continue }
            if IgnoreListStore.shared.shouldIgnore(url: e) { continue }
            if let f = suffixFilter, !f(name) { continue }
            let isDir = (try? e.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let size = SizeUtil.sizeOf(e)
            out.append(JunkItem(url: e, category: category, name: name,
                                size: size, isDirectory: isDir))
        }
        return out.sorted { $0.size > $1.size }
    }

    private func scanCaches() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let selfID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
        // CloudKit / FamilyCircle / iCloud Drive 等系统同步元数据缓存由系统强保护且清完即重建，默认跳过减少无意义报错
        let protectedCaches: Set<String> = [
            selfID,
            "CloudKit",
            "FamilyCircle",
            "GeoServices",
            "com.apple.bird",
            "com.apple.nsurlsessiond",
            "com.apple.HomeKit",
            "com.apple.Safari",
            "com.apple.LaunchServices.dv"
        ]
        var out: [JunkItem] = []
        out += items(in: home.appendingPathComponent("Library/Caches"),
                     category: .systemCaches, skipNames: protectedCaches)
        out += items(in: URL(fileURLWithPath: "/Library/Caches"),
                     category: .systemCaches, skipNames: protectedCaches)
        return out.sorted { $0.size > $1.size }
    }

    private func scanLogs() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        var out: [JunkItem] = []
        out += items(in: home.appendingPathComponent("Library/Logs"), category: .logs)
        out += items(in: URL(fileURLWithPath: "/Library/Logs"), category: .logs)
        return out.sorted { $0.size > $1.size }
    }

    private func scanTrash() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let currentUID = String(getuid())
        var seen = Set<String>()
        var out: [JunkItem] = []

        func collect(_ dir: URL, label: String?) {
            // 不使用 .skipsHiddenFiles，确保被拖入废纸篓的 .env / .git 等隐藏文件也能被扫出并清空
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ) else { return }
            for e in entries {
                if isCancelled { break }
                let rawName = e.lastPathComponent
                if Self.metadataSkipNames.contains(rawName) { continue }
                if IgnoreListStore.shared.shouldIgnore(url: e) { continue }
                // 注意不可对符号链接调 resolvingSymlinksInPath，否则会追踪到废纸篓外的原目标
                let std = e.standardizedFileURL.path
                if seen.contains(std) { continue }
                seen.insert(std)
                let displayName = label == nil ? rawName : "\(label!) · \(rawName)"
                let isDir = (try? e.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                out.append(JunkItem(url: e, category: .trash, name: displayName,
                                    size: SizeUtil.sizeOf(e), isDirectory: isDir))
            }
        }

        collect(home.appendingPathComponent(".Trash"), label: nil)

        // 仅扫描本机物理挂载的可写非根卷下「当前用户 UID」的 .Trashes/<uid>，
        // 严格过滤掉 SMB/NFS/AFP 网络卷（如 QNAP NAS）与只读挂载的 DMG 镜像
        let volumes = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        let volKeys: Set<URLResourceKey> = [
            .volumeIsLocalKey,
            .volumeIsReadOnlyKey,
            .volumeIsRootFileSystemKey,
            .volumeURLForRemountingKey,
            .isSymbolicLinkKey
        ]
        if let vols = try? fm.contentsOfDirectory(
            at: volumes,
            includingPropertiesForKeys: Array(volKeys),
            options: [.skipsHiddenFiles]
        ) {
            for v in vols {
                guard let vals = try? v.resourceValues(forKeys: volKeys) else { continue }
                if vals.isSymbolicLink == true { continue }
                guard vals.volumeIsLocal == true,
                      vals.volumeIsReadOnly != true,
                      vals.volumeIsRootFileSystem != true else { continue }
                // 双重保险：存在远程重挂载 URL（smb://, nfs://, afp:// 等）一律跳过
                if vals.volumeURLForRemounting != nil { continue }
                // 跳过 Time Machine 备份卷，绝不触碰备份盘文件
                if fm.fileExists(atPath: v.appendingPathComponent("Backups.backupdb").path) ||
                   fm.fileExists(atPath: v.appendingPathComponent(".com.apple.timemachine.donotpresent").path) ||
                   v.lastPathComponent.contains("备份") ||
                   v.lastPathComponent.lowercased().contains("timemachine") {
                    continue
                }

                let userTrash = v.appendingPathComponent(".Trashes/\(currentUID)", isDirectory: true)
                guard fm.fileExists(atPath: userTrash.path) else { continue }
                collect(userTrash, label: v.lastPathComponent)
            }
        }
        return out.sorted { $0.size > $1.size }
    }

    private func scanXcode() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let dev = home.appendingPathComponent("Library/Developer", isDirectory: true)

        struct XcodeCandidate {
            let name: String
            let url: URL
            let defaultSelected: Bool
            let cautionNote: String?
        }

        let candidates: [XcodeCandidate] = [
            XcodeCandidate(name: "DerivedData（编译中间产物）",
                           url: dev.appendingPathComponent("Xcode/DerivedData"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "Archives（历史发版归档与 dSYM）",
                           url: dev.appendingPathComponent("Xcode/Archives"),
                           defaultSelected: false, cautionNote: "含发版归档，谨慎勾选"),
            XcodeCandidate(name: "iOS 设备支持符号",
                           url: dev.appendingPathComponent("Xcode/iOS Device Support"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "iOS 设备支持符号",
                           url: dev.appendingPathComponent("Xcode/iOS DeviceSupport"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "watchOS 设备支持符号",
                           url: dev.appendingPathComponent("Xcode/watchOS Device Support"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "watchOS 设备支持符号",
                           url: dev.appendingPathComponent("Xcode/watchOS DeviceSupport"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "模拟器运行时缓存",
                           url: dev.appendingPathComponent("CoreSimulator/Caches"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "模拟器设备整机数据",
                           url: dev.appendingPathComponent("CoreSimulator/Devices"),
                           defaultSelected: false, cautionNote: "会清空全部模拟器实例"),
            XcodeCandidate(name: "Xcode 下载组件缓存",
                           url: dev.appendingPathComponent("DVTDownloads"),
                           defaultSelected: true, cautionNote: nil),
            XcodeCandidate(name: "CoreDevice 调试缓存",
                           url: dev.appendingPathComponent("CoreDevice"),
                           defaultSelected: true, cautionNote: nil)
        ]

        var out: [JunkItem] = []
        var seenPaths = Set<String>()
        for c in candidates {
            if isCancelled { break }
            if IgnoreListStore.shared.shouldIgnore(url: c.url) { continue }
            let std = c.url.standardizedFileURL.path
            guard fm.fileExists(atPath: c.url.path), !seenPaths.contains(std) else { continue }
            // 容器目录若已经为空（无非元数据且未被忽略的子文件），不列入垃圾列表，避免清理后重扫反复出现 0 KB 空壳
            let children = (try? fm.contentsOfDirectory(at: c.url, includingPropertiesForKeys: nil, options: []))?
                .filter {
                    !Self.metadataSkipNames.contains($0.lastPathComponent)
                        && !IgnoreListStore.shared.shouldIgnore(url: $0)
                } ?? []
            guard !children.isEmpty else { continue }

            let size = children.reduce(Int64(0)) { sum, child in
                if isCancelled { return sum }
                return sum + SizeUtil.sizeOf(child)
            }
            guard size > 0 else { continue }

            seenPaths.insert(std)
            out.append(JunkItem(
                url: c.url,
                category: .xcode,
                name: c.name,
                size: size,
                isDirectory: true,
                isSelected: c.defaultSelected,
                cleanContentsOnly: true,
                cautionNote: c.cautionNote
            ))
        }
        return out.sorted { $0.size > $1.size }
    }

    private func scanInstallers() -> [JunkItem] {
        let home = fm.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads", isDirectory: true)
        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let found = items(in: downloads, category: .installers) { name in
            let lower = name.lowercased()
            return lower.hasSuffix(".dmg") || lower.hasSuffix(".pkg") || lower.hasSuffix(".mpkg")
        }
        return found.map { item in
            if let mdate = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               mdate > sevenDaysAgo {
                return JunkItem(
                    url: item.url,
                    category: item.category,
                    name: item.name,
                    size: item.size,
                    isDirectory: item.isDirectory,
                    isSelected: false,
                    cleanContentsOnly: item.cleanContentsOnly,
                    cautionNote: "近 7 天下载，默认不勾选"
                )
            }
            return item
        }
    }
}
