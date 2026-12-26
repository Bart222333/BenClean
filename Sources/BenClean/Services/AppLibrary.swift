import AppKit

/// 应用库：扫描应用目录，图标优先快速上屏，物理大小受控并发补算，
/// 所有 AppEntry 可变属性统一回到主线程写入以彻底消除多线程读写数据竞争。
final class AppLibrary {
    static let shared = AppLibrary()

    struct Progress {
        var phase: String        // "加载图标" / "计算大小" / "完成"
        var current: Int
        var total: Int
        var currentName: String
    }

    private let fm = FileManager.default
    private let enumQueue = DispatchQueue(label: "local.bart222.BenClean.applib.enum", qos: .userInitiated)
    private let iconQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "local.bart222.BenClean.icons"
        q.qualityOfService = .userInteractive
        q.maxConcurrentOperationCount = 6
        return q
    }()
    private let sizeQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "local.bart222.BenClean.sizes"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 4
        return q
    }()

    private var searchDirs: [(URL, Bool)] {
        let home = fm.homeDirectoryForCurrentUser
        return [
            (URL(fileURLWithPath: "/Applications", isDirectory: true), false),
            (URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true), false),
            (home.appendingPathComponent("Applications", isDirectory: true), false),
            (URL(fileURLWithPath: "/System/Applications", isDirectory: true), true),
            (URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true), true)
        ]
    }

    private var loadedApps: [AppEntry] = []
    private var loadGeneration: Int = 0

    /// 加载应用列表；取消上一轮未完任务，先回列表，随后图标秒级并发补齐、磁盘大小后台并发补算
    func load(onApps: @escaping ([AppEntry]) -> Void,
              onProgress: @escaping (Progress) -> Void,
              onAppUpdated: @escaping (AppEntry) -> Void) {
        assert(Thread.isMainThread)
        loadGeneration &+= 1
        let generation = loadGeneration
        iconQueue.cancelAllOperations()
        sizeQueue.cancelAllOperations()

        enumQueue.async { [weak self] in
            guard let self else { return }
            let selfID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
            var seenPaths = Set<String>()
            var apps: [AppEntry] = []

            for (dir, isSystem) in self.searchDirs {
                guard let entries = try? self.fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for e in entries where e.pathExtension.lowercased() == "app" {
                    let std = e.standardizedFileURL.path
                    guard seenPaths.insert(std).inserted else { continue }
                    guard let entry = self.makeEntry(e, isSystem: isSystem) else { continue }
                    if entry.bundleID == selfID { continue }
                    apps.append(entry)
                }
            }
            apps.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }

            DispatchQueue.main.async {
                guard self.loadGeneration == generation else { return }
                self.loadedApps = apps
                onApps(apps)
                self.scheduleIconsAndSizes(apps: apps, generation: generation,
                                           onProgress: onProgress, onAppUpdated: onAppUpdated)
            }
        }
    }

    private func scheduleIconsAndSizes(apps: [AppEntry],
                                       generation: Int,
                                       onProgress: @escaping (Progress) -> Void,
                                       onAppUpdated: @escaping (AppEntry) -> Void) {
        let total = apps.count
        guard total > 0 else {
            onProgress(Progress(phase: "完成", current: 0, total: 0, currentName: ""))
            return
        }

        // 1. 图标高优并发加载，确保列表立即有图标，不被 Xcode 等巨型应用的大小统计卡住
        for app in apps {
            let path = app.url.path
            let op = BlockOperation()
            op.addExecutionBlock { [weak self, weak op] in
                guard op?.isCancelled == false else { return }
                let icon = NSWorkspace.shared.icon(forFile: path)
                DispatchQueue.main.async {
                    guard let self, self.loadGeneration == generation else { return }
                    app.icon = icon
                    onAppUpdated(app)
                }
            }
            iconQueue.addOperation(op)
        }

        // 2. 物理占用大小后台并发计算，主线程汇总进度与写回属性
        var completedSizes = 0
        for app in apps {
            let url = app.url
            let name = app.displayName
            let op = BlockOperation()
            op.addExecutionBlock { [weak self, weak op] in
                guard op?.isCancelled == false else { return }
                let size = SizeUtil.sizeOf(url)
                guard op?.isCancelled == false else { return }
                DispatchQueue.main.async {
                    guard let self, self.loadGeneration == generation else { return }
                    app.sizeBytes = size
                    completedSizes += 1
                    onAppUpdated(app)
                    if completedSizes >= total {
                        onProgress(Progress(phase: "完成", current: total, total: total, currentName: ""))
                    } else {
                        onProgress(Progress(phase: "计算大小", current: completedSizes,
                                            total: total, currentName: name))
                    }
                }
            }
            sizeQueue.addOperation(op)
        }
    }

    private func makeEntry(_ url: URL, isSystem: Bool) -> AppEntry? {
        guard let bundle = Bundle(url: url) else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? url.deletingPathExtension().lastPathComponent
        var display = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? fm.displayName(atPath: url.path)
        if display.hasSuffix(".app") {
            display = String(display.dropLast(4))
        }
        if display.isEmpty { display = url.deletingPathExtension().lastPathComponent }
        let short = (info["CFBundleShortVersionString"] as? String) ?? "—"
        let build = (info["CFBundleVersion"] as? String) ?? ""
        let version = (build.isEmpty || build == short) ? short : "\(short) (\(build))"
        return AppEntry(url: url, bundleID: bundleID, displayName: display,
                        version: version, isSystem: isSystem)
    }

    func apps() -> [AppEntry] { loadedApps }
}
