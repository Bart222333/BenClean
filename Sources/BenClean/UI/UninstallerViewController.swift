import AppKit
import Darwin

/// 应用列表行选择：与侧边栏选中态一致的绿色底 + 白色文字（替代系统蓝）。
enum RowTextColors {
    /// 选中 → 绿底白字；取消 → 恢复常规层级色
    static func apply(_ cell: NSView, selected: Bool) {
        cell.wantsLayer = true
        cell.layer?.cornerRadius = Theme.cornerSM
        cell.layer?.cornerCurve = .continuous
        cell.layer?.backgroundColor = selected ? Theme.accent.cgColor : NSColor.clear.cgColor
        for sv in cell.subviews {
            guard let tf = sv as? NSTextField else { continue }
            switch sv.identifier?.rawValue {
            case "appTitle":
                tf.textColor = selected ? .white : .labelColor
            case "appSub":
                tf.textColor = selected ? NSColor.white.withAlphaComponent(0.8) : .tertiaryLabelColor
            case "appSize":
                tf.textColor = selected ? NSColor.white.withAlphaComponent(0.9) : .secondaryLabelColor
            default:
                break
            }
        }
    }
}

/// 卸载软件页：应用列表 + 分级残留文件查找（高置信度默认勾选 / 疑似关联默认不勾）+ 安全卸载（优先废纸篓 + launchctl bootout）。
final class UninstallerViewController: NSViewController {
    var onIgnoreListChanged: (() -> Void)?

    private let library = AppLibrary.shared
    private let finder = LeftoverFinder()
    private let cleaner = Cleaner()

    private var apps: [AppEntry] = []
    private var filteredApps: [AppEntry] = []
    private var leftoverItems: [LeftoverItem] = []
    private var currentApp: AppEntry?
    private var isLoadingApps = false
    private var isUninstalling = false
    private var searchQuery = ""

    var isBusyWithUninstall: Bool { isUninstalling }

    // UI
    private let searchField = NSTextField()
    private let refreshButton = NSButton()
    private let appsTable = NSTableView()
    private let appsScroll = NSScrollView()
    private let appsProgressLabel = NSTextField(labelWithString: "")
    private var appsScrollTop: NSLayoutConstraint!
    private var splitView: NSSplitView!
    private var rightPane: NSView!

    private let detailView = NSView()
    private let detailIcon = NSImageView()
    private let detailName = NSTextField(labelWithString: "")
    private let detailInfo = NSTextField(labelWithString: "")
    private let leftoverTitle = NSTextField(labelWithString: "残留文件")
    private let leftoverSummary = NSTextField(labelWithString: "")
    private let leftoverTable = NSTableView()
    private let leftoverScroll = NSScrollView()
    private let leftoverBusy = NSView()
    private let uninstallButton = NSButton()
    private let uninstallHint = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView()
        let split = NSSplitView()
        split.translatesAutoresizingMaskIntoConstraints = false
        split.isVertical = true
        split.dividerStyle = .thin
        splitView = split
        root.addSubview(split)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: root.topAnchor),
            split.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])

        // ===== 左 pane：搜索 + 应用列表 =====
        let left = NSView()
        split.addArrangedSubview(left)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "搜索应用…"
        searchField.bezelStyle = .roundedBezel
        searchField.focusRingType = .none
        searchField.delegate = self
        left.addSubview(searchField)

        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        refreshButton.title = "刷新"
        refreshButton.bezelStyle = .rounded
        refreshButton.toolTip = "重新扫描应用目录"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        left.addSubview(refreshButton)

        appsProgressLabel.translatesAutoresizingMaskIntoConstraints = false
        appsProgressLabel.font = NSFont.systemFont(ofSize: 11)
        appsProgressLabel.textColor = .secondaryLabelColor
        appsProgressLabel.lineBreakMode = .byTruncatingTail
        appsProgressLabel.isHidden = true
        left.addSubview(appsProgressLabel)

        appsScroll.translatesAutoresizingMaskIntoConstraints = false
        appsScroll.hasVerticalScroller = true
        appsScroll.borderType = .lineBorder
        appsScroll.wantsLayer = true
        appsScroll.layer?.cornerRadius = Theme.cornerMD
        appsScroll.layer?.cornerCurve = .continuous
        appsTable.headerView = nil
        appsTable.rowSizeStyle = .custom
        appsTable.usesAlternatingRowBackgroundColors = false
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        col.resizingMask = .autoresizingMask
        appsTable.addTableColumn(col)
        appsTable.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        appsTable.dataSource = self
        appsTable.delegate = self
        appsTable.selectionHighlightStyle = .none
        appsScroll.documentView = appsTable
        left.addSubview(appsScroll)

        appsScrollTop = appsScroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: left.topAnchor, constant: 28),
            searchField.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            searchField.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -8),
            refreshButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            refreshButton.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),
            appsProgressLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            appsProgressLabel.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 16),
            appsProgressLabel.trailingAnchor.constraint(lessThanOrEqualTo: left.trailingAnchor, constant: -16),
            appsScrollTop,
            appsScroll.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            appsScroll.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),
            appsScroll.bottomAnchor.constraint(equalTo: left.bottomAnchor, constant: -14)
        ])

        // ===== 右 pane：详情（未选中应用时不加入 split view） =====
        let right = NSView()
        rightPane = right

        detailView.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(detailView)
        NSLayoutConstraint.activate([
            detailView.topAnchor.constraint(equalTo: right.topAnchor),
            detailView.bottomAnchor.constraint(equalTo: right.bottomAnchor),
            detailView.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: right.trailingAnchor)
        ])

        detailIcon.translatesAutoresizingMaskIntoConstraints = false
        detailIcon.imageScaling = .scaleProportionallyUpOrDown
        detailView.addSubview(detailIcon)

        detailName.translatesAutoresizingMaskIntoConstraints = false
        detailName.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        detailName.lineBreakMode = .byTruncatingMiddle
        detailView.addSubview(detailName)

        detailInfo.translatesAutoresizingMaskIntoConstraints = false
        detailInfo.font = NSFont.systemFont(ofSize: 12)
        detailInfo.textColor = .secondaryLabelColor
        detailInfo.lineBreakMode = .byTruncatingMiddle
        detailView.addSubview(detailInfo)

        let sep = NSBox()
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.boxType = .separator
        detailView.addSubview(sep)

        leftoverTitle.translatesAutoresizingMaskIntoConstraints = false
        leftoverTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        leftoverTitle.stringValue = "关联与残留文件"
        detailView.addSubview(leftoverTitle)

        leftoverSummary.translatesAutoresizingMaskIntoConstraints = false
        leftoverSummary.font = NSFont.systemFont(ofSize: 12)
        leftoverSummary.textColor = .secondaryLabelColor
        leftoverSummary.alignment = .right
        leftoverSummary.lineBreakMode = .byTruncatingTail
        detailView.addSubview(leftoverSummary)

        leftoverScroll.translatesAutoresizingMaskIntoConstraints = false
        leftoverScroll.hasVerticalScroller = true
        leftoverScroll.borderType = .lineBorder
        leftoverScroll.automaticallyAdjustsContentInsets = false
        leftoverScroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 78, right: 0)
        leftoverScroll.wantsLayer = true
        leftoverScroll.layer?.cornerRadius = Theme.cornerMD
        leftoverScroll.layer?.cornerCurve = .continuous
        leftoverTable.headerView = nil
        leftoverTable.rowSizeStyle = .custom
        leftoverTable.selectionHighlightStyle = .none
        leftoverTable.usesAlternatingRowBackgroundColors = false
        let lcol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lo"))
        lcol.resizingMask = .autoresizingMask
        leftoverTable.addTableColumn(lcol)
        leftoverTable.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        leftoverTable.dataSource = self
        leftoverTable.delegate = self
        let leftoverMenu = NSMenu()
        leftoverMenu.delegate = self
        leftoverTable.menu = leftoverMenu
        leftoverScroll.documentView = leftoverTable
        detailView.addSubview(leftoverScroll)

        leftoverBusy.translatesAutoresizingMaskIntoConstraints = false
        let spinner = NSProgressIndicator()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let busyLabel = NSTextField(labelWithString: "正在查找残留文件…")
        busyLabel.translatesAutoresizingMaskIntoConstraints = false
        busyLabel.font = NSFont.systemFont(ofSize: 12)
        busyLabel.textColor = .secondaryLabelColor
        leftoverBusy.addSubview(spinner)
        leftoverBusy.addSubview(busyLabel)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: leftoverBusy.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: leftoverBusy.centerYAnchor, constant: -12),
            busyLabel.centerXAnchor.constraint(equalTo: leftoverBusy.centerXAnchor),
            busyLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8)
        ])
        detailView.addSubview(leftoverBusy)

        // 底部悬浮液态玻璃胶囊（承载提示与卸载按钮，残留文件列表保持 100% 实底高对比）
        let bottomGlass = Theme.makeGlassCapsule(cornerRadius: 24)
        detailView.addSubview(bottomGlass)

        uninstallHint.translatesAutoresizingMaskIntoConstraints = false
        uninstallHint.font = NSFont.systemFont(ofSize: 11.5)
        uninstallHint.textColor = .secondaryLabelColor
        uninstallHint.lineBreakMode = .byTruncatingTail
        bottomGlass.addSubview(uninstallHint)

        uninstallButton.translatesAutoresizingMaskIntoConstraints = false
        uninstallButton.title = "卸载"
        uninstallButton.bezelStyle = .rounded
        uninstallButton.controlSize = .large
        uninstallButton.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        uninstallButton.bezelColor = Theme.accent
        uninstallButton.contentTintColor = .white
        uninstallButton.target = self
        uninstallButton.action = #selector(uninstallClicked)
        uninstallButton.isEnabled = false
        bottomGlass.addSubview(uninstallButton)

        NSLayoutConstraint.activate([
            detailIcon.topAnchor.constraint(equalTo: detailView.topAnchor, constant: 28),
            detailIcon.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            detailIcon.widthAnchor.constraint(equalToConstant: 44),
            detailIcon.heightAnchor.constraint(equalToConstant: 44),

            detailName.topAnchor.constraint(equalTo: detailIcon.topAnchor, constant: 2),
            detailName.leadingAnchor.constraint(equalTo: detailIcon.trailingAnchor, constant: 12),
            detailName.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),

            detailInfo.topAnchor.constraint(equalTo: detailName.bottomAnchor, constant: 3),
            detailInfo.leadingAnchor.constraint(equalTo: detailName.leadingAnchor),
            detailInfo.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),

            sep.topAnchor.constraint(equalTo: detailIcon.bottomAnchor, constant: 14),
            sep.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            sep.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),

            leftoverTitle.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 12),
            leftoverTitle.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            leftoverSummary.centerYAnchor.constraint(equalTo: leftoverTitle.centerYAnchor),
            leftoverSummary.leadingAnchor.constraint(greaterThanOrEqualTo: leftoverTitle.trailingAnchor, constant: 8),
            leftoverSummary.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),

            leftoverScroll.topAnchor.constraint(equalTo: leftoverTitle.bottomAnchor, constant: 10),
            leftoverScroll.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            leftoverScroll.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),
            leftoverScroll.bottomAnchor.constraint(equalTo: detailView.bottomAnchor, constant: -14),

            leftoverBusy.topAnchor.constraint(equalTo: leftoverScroll.topAnchor),
            leftoverBusy.bottomAnchor.constraint(equalTo: leftoverScroll.bottomAnchor),
            leftoverBusy.leadingAnchor.constraint(equalTo: leftoverScroll.leadingAnchor),
            leftoverBusy.trailingAnchor.constraint(equalTo: leftoverScroll.trailingAnchor),

            bottomGlass.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 22),
            bottomGlass.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -22),
            bottomGlass.bottomAnchor.constraint(equalTo: detailView.bottomAnchor, constant: -20),
            bottomGlass.heightAnchor.constraint(equalToConstant: 52),

            uninstallHint.leadingAnchor.constraint(equalTo: bottomGlass.leadingAnchor, constant: 16),
            uninstallHint.centerYAnchor.constraint(equalTo: bottomGlass.centerYAnchor),
            uninstallHint.trailingAnchor.constraint(lessThanOrEqualTo: uninstallButton.leadingAnchor, constant: -10),
            uninstallButton.trailingAnchor.constraint(equalTo: bottomGlass.trailingAnchor, constant: -10),
            uninstallButton.centerYAnchor.constraint(equalTo: bottomGlass.centerYAnchor),
            uninstallButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])

        self.view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if apps.isEmpty && !isLoadingApps { loadApps() }
    }

    // ===== 应用列表加载 =====

    @objc private func refreshClicked() {
        guard !isUninstalling else { return }
        loadApps()
    }

    private func loadApps() {
        isLoadingApps = true
        setAppsProgressVisible(true, text: "正在扫描应用目录…")
        library.load(onApps: { [weak self] result in
            guard let self else { return }
            self.apps = result
            self.clearDetail()
            self.applyFilter()
        }, onProgress: { [weak self] p in
            guard let self else { return }
            if p.phase == "完成" {
                self.isLoadingApps = false
                self.setAppsProgressVisible(false, text: "")
            } else {
                self.setAppsProgressVisible(true, text: "\(p.phase)（\(p.current)/\(p.total)）\(p.currentName)")
            }
        }, onAppUpdated: { [weak self] app in
            self?.updateAppRow(app)
        })
    }

    private func setAppsProgressVisible(_ visible: Bool, text: String) {
        appsProgressLabel.stringValue = text
        appsProgressLabel.isHidden = !visible
        appsScrollTop?.constant = visible ? 34 : 10
        view.layoutSubtreeIfNeeded()
    }

    private func applyFilter() {
        let q = searchQuery.lowercased()
        if q.isEmpty {
            filteredApps = apps
        } else {
            filteredApps = apps.filter {
                $0.displayName.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
            }
        }
        appsTable.reloadData()
        updateEmptyState()
    }

    /// 右列随选中态出现/收回：未选中时列表占满全宽，选中后 42%/58% 分栏
    private func setDetailVisible(_ visible: Bool) {
        if visible {
            if rightPane.superview == nil {
                splitView.addArrangedSubview(rightPane)
            }
            let w = splitView.bounds.width
            if w > 0 { splitView.setPosition(w * 0.42, ofDividerAt: 0) }
        } else {
            if rightPane.superview != nil {
                splitView.removeArrangedSubview(rightPane)
                rightPane.removeFromSuperview()
            }
        }
    }

    private func updateEmptyState() {
        setDetailVisible(currentApp != nil)
    }

    private func updateAppRow(_ app: AppEntry) {
        if currentApp === app {
            if let icon = app.icon { detailIcon.image = icon }
            detailInfo.stringValue = makeDetailInfoText(for: app)
        }
        guard let row = filteredApps.firstIndex(where: { $0 === app }) else { return }
        guard let cell = appsTable.view(atColumn: 0, row: row, makeIfNecessary: false) else { return }
        if let iconView = cell.subview(withIdentifier: NSUserInterfaceItemIdentifier("appIcon")) as? NSImageView,
           let icon = app.icon {
            iconView.image = icon
        }
        if let sizeLabel = cell.subview(withIdentifier: NSUserInterfaceItemIdentifier("appSize")) as? NSTextField {
            sizeLabel.stringValue = app.sizeBytes.map { Theme.formatBytes($0) } ?? "计算中…"
        }
    }

    private func makeDetailInfoText(for app: AppEntry) -> String {
        var info = "\(app.bundleID) · \(app.version)"
        if let size = app.sizeBytes { info += " · \(Theme.formatBytes(size))" }
        if app.isSystem { info += " · 系统自带" }
        return info
    }

    // ===== 残留文件 =====

    /// 忽略列表规则发生变化后，若当前已选中某个应用，重新刷新其残留文件列表
    func refreshCurrentAppLeftoversIfNeeded() {
        guard isViewLoaded, let app = currentApp, !isUninstalling else { return }
        showDetail(for: app)
    }

    private func showDetail(for app: AppEntry) {
        currentApp = app
        leftoverItems = []
        leftoverTable.reloadData()
        updateEmptyState()

        detailIcon.image = app.icon ?? NSImage(named: NSImage.applicationIconName)
        detailInfo.stringValue = makeDetailInfoText(for: app)
        detailName.stringValue = app.displayName

        leftoverSummary.stringValue = ""
        leftoverScroll.isHidden = true
        leftoverBusy.isHidden = false
        uninstallButton.isEnabled = false
        uninstallHint.stringValue = app.isSystem ? "系统自带应用，不可卸载" : "正在查找关联与残留文件…"

        finder.findLeftovers(for: app) { [weak self] items in
            guard let self, self.currentApp === app else { return }
            self.leftoverItems = items
            self.leftoverTable.reloadData()
            self.leftoverBusy.isHidden = true
            self.leftoverScroll.isHidden = false
            self.uninstallButton.isEnabled = !app.isSystem && !self.isUninstalling
            self.refreshUninstallHint(for: app)
            self.updateLeftoverSummary()
        }
    }

    private func refreshUninstallHint(for app: AppEntry) {
        let hasSuspect = leftoverItems.contains { !$0.isHighConfidence }
        if app.isSystem {
            uninstallHint.stringValue = "系统自带应用，不可卸载"
        } else if hasSuspect {
            uninstallHint.stringValue = "橙色「疑似关联」项默认未勾，请核对后再选"
        } else {
            uninstallHint.stringValue = "默认移入废纸篓，一并清理勾选的残留文件"
        }
    }

    private func updateLeftoverSummary() {
        let selected = leftoverItems.filter { $0.isSelected }
        let selSize = selected.reduce(Int64(0)) { $0 + $1.size }
        let totalSize = leftoverItems.reduce(Int64(0)) { $0 + $1.size }
        leftoverSummary.stringValue = "\(leftoverItems.count) 项 · \(Theme.formatBytes(totalSize))（已选 \(selected.count) 项 · \(Theme.formatBytes(selSize))）"
    }

    private func clearDetail() {
        currentApp = nil
        leftoverItems = []
        appsTable.deselectAll(nil)
        updateEmptyState()
    }

    // ===== 卸载 =====

    @objc private func uninstallClicked() {
        guard let app = currentApp, !app.isSystem, !isUninstalling else { return }
        let selectedLeftovers = leftoverItems.filter { $0.isSelected }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .filter { !$0.isTerminated }

        if !running.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "「\(app.displayName)」正在运行"
            alert.informativeText = "卸载前需要先退出该应用，随后将应用本体及已选的 \(selectedLeftovers.count) 项关联文件移入废纸篓（系统受保护目录项将请求管理员清理）。"
            alert.addButton(withTitle: "退出并卸载")
            alert.addButton(withTitle: "强制退出并卸载")
            alert.addButton(withTitle: "取消")
            let resp = alert.runModal()
            switch resp {
            case .alertFirstButtonReturn:
                quitAndWait(app, force: false) { [weak self] in self?.performUninstall(app, preferTrash: true) }
            case .alertSecondButtonReturn:
                quitAndWait(app, force: true) { [weak self] in self?.performUninstall(app, preferTrash: true) }
            default:
                break
            }
            return
        }

        // 未运行应用卸载二次确认：默认优先移入废纸篓，可选彻底物理删除
        let confirm = NSAlert()
        confirm.alertStyle = .warning
        confirm.messageText = "卸载「\(app.displayName)」？"
        confirm.informativeText = "将卸载应用本体及已勾选的 \(selectedLeftovers.count) 项关联文件。\n默认优先移入废纸篓以便误删恢复；系统目录受保护项将请求管理员权限清理。"
        confirm.addButton(withTitle: "移入废纸篓并卸载")
        confirm.addButton(withTitle: "彻底删除")
        confirm.addButton(withTitle: "取消")
        let resp = confirm.runModal()
        switch resp {
        case .alertFirstButtonReturn:
            performUninstall(app, preferTrash: true)
        case .alertSecondButtonReturn:
            performUninstall(app, preferTrash: false)
        default:
            break
        }
    }

    private func quitAndWait(_ app: AppEntry, force: Bool, then: @escaping () -> Void) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .filter { !$0.isTerminated }
        guard !running.isEmpty else { then(); return }
        if force {
            for r in running { kill(r.processIdentifier, SIGKILL) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { then() }
            return
        }
        for r in running { r.terminate() }
        var waited = 0.0
        func poll() {
            let alive = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                .contains { !$0.isTerminated }
            if !alive || waited >= 3.0 {
                if alive {
                    for r in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                        .filter({ !$0.isTerminated }) { kill(r.processIdentifier, SIGKILL) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: then)
                } else {
                    then()
                }
                return
            }
            waited += 0.3
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: poll)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: poll)
    }

    private func isLaunchJobPlist(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        guard p.lowercased().hasSuffix(".plist") else { return false }
        return p.contains("/Library/LaunchAgents/") || p.contains("/Library/LaunchDaemons/")
    }

    private func performUninstall(_ app: AppEntry, preferTrash: Bool) {
        isUninstalling = true
        uninstallButton.isEnabled = false
        refreshButton.isEnabled = false
        uninstallHint.stringValue = "正在卸载…"

        let selectedLeftovers = leftoverItems.filter { $0.isSelected }
        let leftoverSizeByPath = Dictionary(
            selectedLeftovers.map { ($0.url.standardizedFileURL.path, $0.size) },
            uniquingKeysWith: { first, _ in first }
        )
        let appStdPath = app.url.standardizedFileURL.path
        let cachedAppSize = app.sizeBytes

        var targets: [Cleaner.Target] = [
            Cleaner.Target(url: app.url, preferTrash: preferTrash, cleanContentsOnly: false, bootoutLaunchJob: false)
        ]
        targets += selectedLeftovers.map {
            Cleaner.Target(
                url: $0.url,
                preferTrash: preferTrash,
                cleanContentsOnly: false,
                bootoutLaunchJob: isLaunchJobPlist($0.url)
            )
        }

        // 若用户秒点卸载时后台尚未算完 App 大小，在后台补算后再调用删除，确保释放容量统计准确且不阻塞主线程
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let resolvedAppSize = cachedAppSize ?? SizeUtil.sizeOf(app.url)
            DispatchQueue.main.async {
                guard let self else { return }
                self.cleaner.delete(targets: targets) { [weak self] outcome in
                    guard let self else { return }
                    self.isUninstalling = false
                    self.refreshButton.isEnabled = true

                    let appDeleted = outcome.deleted.contains {
                        $0.standardizedFileURL.path == appStdPath
                    }
                    var freed: Int64 = appDeleted ? resolvedAppSize : 0
                    for u in outcome.deleted {
                        let p = u.standardizedFileURL.path
                        if p != appStdPath {
                            freed += leftoverSizeByPath[p] ?? 0
                        }
                    }

                    if appDeleted {
                        self.apps.removeAll { $0 === app }
                        self.applyFilter()
                        self.clearDetail()
                    } else if self.currentApp === app {
                        // 若仅部分残留被删而 App 本体未删成，移除已删残留并保持详情可重试
                        let deletedSet = Set(outcome.deleted.map { $0.standardizedFileURL.path })
                        self.leftoverItems.removeAll { deletedSet.contains($0.url.standardizedFileURL.path) }
                        self.leftoverTable.reloadData()
                        self.updateLeftoverSummary()
                        self.uninstallButton.isEnabled = true
                        self.uninstallHint.stringValue = "卸载未完成，可检查权限后重试"
                    }

                    let alert = NSAlert()
                    if outcome.failed.isEmpty && appDeleted {
                        alert.messageText = "已成功卸载"
                        var msg = "「\(app.displayName)」已卸载，共处理 \(outcome.deleted.count) 项（\(Theme.formatBytes(freed))）。"
                        if preferTrash && !outcome.usedAdmin {
                            msg += "\n文件已移入废纸篓，确认无误后可在「垃圾清理」中清空。"
                        } else if outcome.usedAdmin {
                            msg += "\n部分受保护位置的文件已通过管理员授权直接彻底删除（未经过废纸篓）。"
                        }
                        alert.informativeText = msg
                    } else {
                        alert.messageText = "部分文件未能删除"
                        var msg = "成功 \(outcome.deleted.count) 项（\(Theme.formatBytes(freed))），失败 \(outcome.failed.count) 项。"
                        if outcome.adminCancelled {
                            msg += "\n原因：已取消管理员密码授权。"
                        } else {
                            msg += "\n请确认相关后台进程已退出（或在系统设置 → 隐私与安全性 → App 管理中检查授权）后重试。"
                        }
                        alert.informativeText = msg
                    }
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            }
        }
    }

    // ===== 复选框 =====

    @objc private func leftoverCheckboxClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let row = Int(id), row >= 0, row < leftoverItems.count else { return }
        leftoverItems[row].isSelected = (sender.state == .on)
        updateLeftoverSummary()
    }

    @objc private func revealLeftoverInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func addLeftoverToIgnoreList(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? LeftoverItem else { return }
        let stdPath = item.url.standardizedFileURL.path
        guard !IgnoreListStore.isOverlyBroadPath(stdPath) else { return }
        IgnoreListStore.shared.addRule(.init(kind: .exactPath, value: stdPath))
        leftoverItems.removeAll { IgnoreListStore.shared.shouldIgnore(url: $0.url) }
        leftoverTable.reloadData()
        if let app = currentApp {
            refreshUninstallHint(for: app)
        }
        updateLeftoverSummary()
        onIgnoreListChanged?()
    }
}

// ===== 表格数据源/代理 =====

extension UninstallerViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === appsTable ? filteredApps.count : leftoverItems.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        tableView === appsTable ? 54 : 34
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        tableView === appsTable && !isUninstalling
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView, tv === appsTable else { return }
        let selectedRows = Set(appsTable.selectedRowIndexes)
        for i in 0..<appsTable.numberOfRows {
            guard let cell = appsTable.view(atColumn: 0, row: i, makeIfNecessary: false) else { continue }
            RowTextColors.apply(cell, selected: selectedRows.contains(i))
        }
        let row = appsTable.selectedRow
        guard row >= 0, row < filteredApps.count else {
            if currentApp != nil { clearDetail() }
            return
        }
        showDetail(for: filteredApps[row])
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === appsTable {
            guard row >= 0, row < filteredApps.count else { return nil }
            return makeAppCell(app: filteredApps[row], row: row)
        } else {
            guard row >= 0, row < leftoverItems.count else { return nil }
            return makeLeftoverCell(item: leftoverItems[row], row: row)
        }
    }

    private func makeAppCell(app: AppEntry, row: Int) -> NSView {
        let cell = NSTableCellView()
        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.identifier = NSUserInterfaceItemIdentifier("appIcon")
        iconView.image = app.icon ?? NSImage(named: NSImage.applicationIconName)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        cell.addSubview(iconView)

        let name = NSTextField(labelWithString: app.displayName)
        name.translatesAutoresizingMaskIntoConstraints = false
        name.identifier = NSUserInterfaceItemIdentifier("appTitle")
        name.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(name)

        var sub = app.bundleID
        if app.isSystem { sub += " · 系统自带" }
        let subLabel = NSTextField(labelWithString: sub)
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.identifier = NSUserInterfaceItemIdentifier("appSub")
        subLabel.font = NSFont.systemFont(ofSize: 11)
        subLabel.textColor = .tertiaryLabelColor
        subLabel.lineBreakMode = .byTruncatingMiddle
        subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(subLabel)

        let sizeLabel = NSTextField(labelWithString: app.sizeBytes.map { Theme.formatBytes($0) } ?? "计算中…")
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.identifier = NSUserInterfaceItemIdentifier("appSize")
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
            name.topAnchor.constraint(equalTo: cell.topAnchor, constant: 9),
            name.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            name.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -8),
            subLabel.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 2),
            subLabel.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            subLabel.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -8),
            sizeLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            sizeLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12)
        ])
        RowTextColors.apply(cell, selected: appsTable.isRowSelected(row))
        return cell
    }

    private func makeLeftoverCell(item: LeftoverItem, row: Int) -> NSView {
        let cell = NSTableCellView()
        let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(leftoverCheckboxClicked(_:)))
        cb.translatesAutoresizingMaskIntoConstraints = false
        cb.state = item.isSelected ? .on : .off
        cb.identifier = NSUserInterfaceItemIdentifier("\(row)")
        cell.addSubview(cb)

        let name = NSTextField(labelWithString: item.name)
        name.translatesAutoresizingMaskIntoConstraints = false
        name.font = NSFont.systemFont(ofSize: 12.5)
        name.lineBreakMode = .byTruncatingMiddle
        name.toolTip = item.url.path
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(name)

        let kindText = item.isHighConfidence ? item.kindDescription : "\(item.kindDescription) · 疑似关联"
        let kind = NSTextField(labelWithString: kindText)
        kind.translatesAutoresizingMaskIntoConstraints = false
        kind.font = NSFont.systemFont(ofSize: 11, weight: item.isHighConfidence ? .regular : .medium)
        kind.textColor = item.isHighConfidence ? .tertiaryLabelColor : .systemOrange
        kind.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        cell.addSubview(kind)

        let sizeLabel = NSTextField(labelWithString: Theme.formatBytes(item.size))
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            kind.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
            kind.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            kind.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -10),
            sizeLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            sizeLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

extension UninstallerViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField, tf === searchField else { return }
        searchQuery = tf.stringValue
        applyFilter()
    }
}

extension UninstallerViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard !isUninstalling else { return }
        let row = leftoverTable.clickedRow
        guard row >= 0, row < leftoverItems.count else { return }
        let item = leftoverItems[row]

        let reveal = NSMenuItem(title: "在访达中显示", action: #selector(revealLeftoverInFinder(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = item.url
        menu.addItem(reveal)

        menu.addItem(.separator())

        let ignore = NSMenuItem(title: "加入忽略列表", action: #selector(addLeftoverToIgnoreList(_:)), keyEquivalent: "")
        ignore.target = self
        ignore.representedObject = item
        menu.addItem(ignore)
    }
}
