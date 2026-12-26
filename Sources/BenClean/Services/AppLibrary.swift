import AppKit

/// 应用库：扫描用户可卸载的应用目录，异步补算大小与图标。
/// 目录策略参考 CleanMyMac ApplicationsService（/Applications、/System/Applications、~/Applications）。
final class AppLibrary {
    static let shared = AppLibrary()

    struct Progress {
        var phase: String        // "枚举应用" / "计算大小" / "加载图标"
        var current: Int
        var total: Int
        var currentName: String
    }

    private let fm = FileManager.default
    private let workQueue = DispatchQueue(label: "local.bart222.BenClean.applib", qos: .userInitiated)
    private let iconQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "local.bart222.BenClean.icons"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 6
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

    /// 加载应用列表；apps 先回（大小/图标异步补齐，通过 onAppUpdated 逐条更新）
    func load(onApps: @escaping ([AppEntry]) -> Void,
              onProgress: @escaping (Progress) -> Void,
              onAppUpdated: @escaping (AppEntry) -> Void) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let selfID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
            var apps: [AppEntry] = []
            for (dir, isSystem) in self.searchDirs {
                guard let entries = try? self.fm.contentsOfDirectory(at: dir,
                            includingPropertiesForKeys: [.isDirectoryKey],
                            options: [.skipsHiddenFiles]) else { continue }
                for e in entries where e.pathExtension == "app" {
                    let entry = self.makeEntry(e, isSystem: isSystem)
                    guard let entry else { continue }
                    if entry.bundleID == selfID { continue }  // 排除 BenClean 自己
                    apps.append(entry)
                }
            }
            // 按名称排序
            apps.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            self.loadedApps = apps
            DispatchQueue.main.async { onApps(apps) }

            // 异步补大小
            for (i, app) in apps.enumerated() {
                let size = SizeUtil.sizeOf(app.url)
                app.sizeBytes = size
                DispatchQueue.main.async {
                    onProgress(Progress(phase: "计算大小", current: i + 1, total: apps.count,
                                        currentName: app.displayName))
                    onAppUpdated(app)
                }
            }

            // 异步补图标（受控并发）
            let group = DispatchGroup()
            for (i, app) in apps.enumerated() {
                group.enter()
                self.iconQueue.addOperation {
                    let icon = NSWorkspace.shared.icon(forFile: app.url.path)
                    app.icon = icon
                    DispatchQueue.main.async {
                        onProgress(Progress(phase: "加载图标", current: i + 1, total: apps.count,
                                            currentName: app.displayName))
                        onAppUpdated(app)
                    }
                    group.leave()
                }
            }
            group.notify(queue: DispatchQueue.main) {
                onProgress(Progress(phase: "完成", current: apps.count, total: apps.count,
                                    currentName: ""))
            }
        }
    }

    private func makeEntry(_ url: URL, isSystem: Bool) -> AppEntry? {
        guard let bundle = Bundle(url: url) else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? url.deletingPathExtension().lastPathComponent
        var display = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? fm.displayName(atPath: url.path)
        if display.isEmpty { display = url.deletingPathExtension().lastPathComponent }
        let short = (info["CFBundleShortVersionString"] as? String) ?? "—"
        let build = (info["CFBundleVersion"] as? String) ?? ""
        let version = build.isEmpty ? short : "\(short) (\(build))"
        return AppEntry(url: url, bundleID: bundleID, displayName: display,
                        version: version, isSystem: isSystem)
    }

    func apps() -> [AppEntry] { loadedApps }
}
