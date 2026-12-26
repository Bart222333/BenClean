import AppKit
import Darwin

/// 应用列表行选择：与侧边栏选中态一致的绿色底 + 白色文字（替代系统蓝）。
/// 新 SDK 的 NSTableRowView 注册 API 有变，改由 delegate 在选中态变化时直接给 cell 上色。
enum RowTextColors {
    /// 选中 → 绿底白字；取消 → 恢复常规层级色
    static func apply(_ cell: NSView, selected: Bool) {
        cell.wantsLayer = true
        cell.layer?.cornerRadius = 7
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

/// 卸载软件页：应用列表 + 残留文件查找 + 卸载。
/// 功能范围对应 CleanMyMac「卸载程序」模块（去掉 App 更新子项），见分析手记 §六。
final class UninstallerViewController: NSViewController {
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

    // UI
    private let searchField = NSTextField()
    private let refreshButton = NSButton()
    private let appsTable = NSTableView()
    private let appsScroll = NSScrollView()
    private let appsProgressLabel = NSTextField(labelWithString: "")
    private var appsScrollTop: NSLayoutConstraint!

    private let emptyLabel = NSTextField(labelWithString: "选择左侧应用，查看残留文件并卸载")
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
        left.widthAnchor.constraint(equalTo: split.widthAnchor, multiplier: 0.42).priority = NSLayoutConstraint.Priority(rawValue: 500)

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
        appsProgressLabel.isHidden = true
        left.addSubview(appsProgressLabel)

        appsScroll.translatesAutoresizingMaskIntoConstraints = false
        appsScroll.hasVerticalScroller = true
        appsScroll.borderType = .lineBorder
        appsScroll.wantsLayer = true
        appsScroll.layer?.cornerRadius = 8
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
            searchField.topAnchor.constraint(equalTo: left.topAnchor, constant: 14),
            searchField.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            searchField.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -8),
            refreshButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            refreshButton.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),
            appsProgressLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            appsProgressLabel.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 16),
            appsScrollTop,
            appsScroll.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            appsScroll.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),
            appsScroll.bottomAnchor.constraint(equalTo: left.bottomAnchor, constant: -14)
        ])

        // ===== 右 pane：详情 =====
        let right = NSView()
        split.addArrangedSubview(right)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = NSFont.systemFont(ofSize: 13)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        right.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: right.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: right.centerYAnchor)
        ])

        detailView.translatesAutoresizingMaskIntoConstraints = false
        detailView.isHidden = true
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
        leftoverTitle.stringValue = "残留文件"
        detailView.addSubview(leftoverTitle)

        leftoverSummary.translatesAutoresizingMaskIntoConstraints = false
        leftoverSummary.font = NSFont.systemFont(ofSize: 12)
        leftoverSummary.textColor = .secondaryLabelColor
        leftoverSummary.alignment = .right
        detailView.addSubview(leftoverSummary)

        leftoverScroll.translatesAutoresizingMaskIntoConstraints = false
        leftoverScroll.hasVerticalScroller = true
        leftoverScroll.borderType = .lineBorder
        leftoverScroll.wantsLayer = true
        leftoverScroll.layer?.cornerRadius = 8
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

        uninstallHint.translatesAutoresizingMaskIntoConstraints = false
        uninstallHint.font = NSFont.systemFont(ofSize: 11.5)
        uninstallHint.textColor = .tertiaryLabelColor
        uninstallHint.lineBreakMode = .byTruncatingTail
        detailView.addSubview(uninstallHint)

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
        detailView.addSubview(uninstallButton)

        NSLayoutConstraint.activate([
            detailIcon.topAnchor.constraint(equalTo: detailView.topAnchor, constant: 16),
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
            leftoverSummary.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),

            leftoverScroll.topAnchor.constraint(equalTo: leftoverTitle.bottomAnchor, constant: 10),
            leftoverScroll.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            leftoverScroll.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),
            leftoverScroll.bottomAnchor.constraint(equalTo: uninstallHint.topAnchor, constant: -10),

            leftoverBusy.topAnchor.constraint(equalTo: leftoverScroll.topAnchor),
            leftoverBusy.bottomAnchor.constraint(equalTo: leftoverScroll.bottomAnchor),
            leftoverBusy.leadingAnchor.constraint(equalTo: leftoverScroll.leadingAnchor),
            leftoverBusy.trailingAnchor.constraint(equalTo: leftoverScroll.trailingAnchor),

            uninstallHint.leadingAnchor.constraint(equalTo: detailView.leadingAnchor, constant: 16),
            uninstallHint.bottomAnchor.constraint(equalTo: detailView.bottomAnchor, constant: -16),
            uninstallHint.trailingAnchor.constraint(lessThanOrEqualTo: uninstallButton.leadingAnchor, constant: -10),
            uninstallButton.trailingAnchor.constraint(equalTo: detailView.trailingAnchor, constant: -16),
            uninstallButton.bottomAnchor.constraint(equalTo: detailView.bottomAnchor, constant: -12),
            uninstallButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 110)
        ])

        self.view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if apps.isEmpty && !isLoadingApps { loadApps() }
    }

    // ===== 应用列表加载 =====

    @objc private func refreshClicked() {
        guard !isLoadingApps else { return }
        loadApps()
    }

    private func loadApps() {
        isLoadingApps = true
        setAppsProgressVisible(true, text: "正在加载应用列表…")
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

    private func updateEmptyState() {
        let hasSelection = currentApp != nil
        emptyLabel.isHidden = hasSelection
        detailView.isHidden = !hasSelection
        if !hasSelection && apps.isEmpty && !isLoadingApps {
            emptyLabel.stringValue = filteredApps.isEmpty && !searchQuery.isEmpty
                ? "没有匹配的应用"
                : "未找到可卸载的应用"
        } else if !hasSelection {
            emptyLabel.stringValue = "选择左侧应用，查看残留文件并卸载"
        }
    }

    private func updateAppRow(_ app: AppEntry) {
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

    // ===== 残留文件 =====

    private func showDetail(for app: AppEntry) {
        currentApp = app
        leftoverItems = []
        leftoverTable.reloadData()
        updateEmptyState()

        detailIcon.image = app.icon ?? NSImage(named: NSImage.applicationIconName)
        var info = "\(app.bundleID) · \(app.version)"
        if let size = app.sizeBytes { info += " · \(Theme.formatBytes(size))" }
        if app.isSystem { info += " · 系统自带" }
        detailInfo.stringValue = info
        detailName.stringValue = app.displayName

        leftoverSummary.stringValue = ""
        leftoverScroll.isHidden = true
        leftoverBusy.isHidden = false
        uninstallButton.isEnabled = false
        uninstallHint.stringValue = app.isSystem ? "系统自带应用，不可卸载" : "正在查找残留文件…"

        finder.findLeftovers(for: app) { [weak self] items in
            guard let self, self.currentApp === app else { return }
            self.leftoverItems = items
            self.leftoverTable.reloadData()
            self.leftoverBusy.isHidden = true
            self.leftoverScroll.isHidden = false
            self.uninstallButton.isEnabled = !app.isSystem && !self.isUninstalling
            self.uninstallHint.stringValue = app.isSystem
                ? "系统自带应用，不可卸载"
                : "卸载时将一并删除勾选的残留文件"
            self.updateLeftoverSummary()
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
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .filter { !$0.isTerminated }
        if running.isEmpty {
            performUninstall(app)
            return
        }
        let alert = NSAlert()
        alert.messageText = "「\(app.displayName)」正在运行"
        alert.informativeText = "卸载前需要先退出该应用。"
        alert.addButton(withTitle: "退出并卸载")
        alert.addButton(withTitle: "强制退出并卸载")
        alert.addButton(withTitle: "取消")
        let resp = alert.runModal()
        switch resp {
        case .alertFirstButtonReturn:
            quitAndWait(app, force: false) { [weak self] in self?.performUninstall(app) }
        case .alertSecondButtonReturn:
            quitAndWait(app, force: true) { [weak self] in self?.performUninstall(app) }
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
                    // 超时未退 → 强制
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

    private func performUninstall(_ app: AppEntry) {
        isUninstalling = true
        uninstallButton.isEnabled = false
        uninstallHint.stringValue = "正在卸载…"

        let sizeByPath = Dictionary(uniqueKeysWithValues: leftoverItems.map {
            ($0.url.standardizedFileURL.path, $0.size)
        })
        var targets: [URL] = [app.url]
        targets += leftoverItems.filter { $0.isSelected }.map { $0.url }

        cleaner.delete(urls: targets) { [weak self] outcome in
            guard let self else { return }
            self.isUninstalling = false

            var freed = app.sizeBytes ?? 0
            for u in outcome.deleted {
                freed += sizeByPath[u.standardizedFileURL.path] ?? 0
            }
            let appDeleted = outcome.deleted.contains {
                $0.standardizedFileURL.path == app.url.standardizedFileURL.path
            }
            if appDeleted {
                self.apps.removeAll { $0 === app }
                self.applyFilter()
            }
            self.clearDetail()

            let alert = NSAlert()
            if outcome.failed.isEmpty && appDeleted {
                alert.messageText = "已成功卸载"
                var msg = "「\(app.displayName)」已卸载，共释放 \(Theme.formatBytes(freed))。"
                if outcome.usedAdmin { msg += "\n部分系统位置的文件已经管理员授权删除。" }
                alert.informativeText = msg
            } else {
                alert.messageText = "部分文件未能删除"
                alert.informativeText = "成功 \(outcome.deleted.count) 项，失败 \(outcome.failed.count) 项。\n请确保退出所有相关的应用程序，然后重试。"
            }
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    // ===== 复选框 =====

    @objc private func leftoverCheckboxClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let row = Int(id), row >= 0, row < leftoverItems.count else { return }
        leftoverItems[row].isSelected = (sender.state == .on)
        updateLeftoverSummary()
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
        tableView === appsTable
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
            return makeAppCell(app: filteredApps[row], row: row)
        } else {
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
        cell.addSubview(name)

        var sub = app.bundleID
        if app.isSystem { sub += " · 系统自带" }
        let subLabel = NSTextField(labelWithString: sub)
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.identifier = NSUserInterfaceItemIdentifier("appSub")
        subLabel.font = NSFont.systemFont(ofSize: 11)
        subLabel.textColor = .tertiaryLabelColor
        subLabel.lineBreakMode = .byTruncatingMiddle
        cell.addSubview(subLabel)

        let sizeLabel = NSTextField(labelWithString: app.sizeBytes.map { Theme.formatBytes($0) } ?? "计算中…")
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.identifier = NSUserInterfaceItemIdentifier("appSize")
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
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
        // 构建时按当前选中态上色（行视图复用时 selectionDidChange 不会重发）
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
        cell.addSubview(name)

        let kind = NSTextField(labelWithString: item.kindDescription)
        kind.translatesAutoresizingMaskIntoConstraints = false
        kind.font = NSFont.systemFont(ofSize: 11)
        kind.textColor = .tertiaryLabelColor
        cell.addSubview(kind)

        let sizeLabel = NSTextField(labelWithString: Theme.formatBytes(item.size))
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            kind.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
            kind.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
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
