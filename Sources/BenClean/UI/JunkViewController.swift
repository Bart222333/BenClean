import AppKit

/// 垃圾清理页：扫描系统缓存/日志/本机废纸篓/Xcode 垃圾/安装包，勾选后分级清理。
/// 安装包默认移入废纸篓留后悔药；Xcode 高危项（Archives / 模拟器设备整机）默认不勾选且标橙色警示。
final class JunkViewController: NSViewController {
    var onIgnoreListChanged: (() -> Void)?

    private enum TableRow {
        case header(JunkGroup)
        case item(JunkItem, JunkGroup)
    }

    private let scanner = JunkScanner()
    private let cleaner = Cleaner()
    private var groups: [JunkGroup] = []
    private var rows: [TableRow] = []
    private var isScanning = false
    private var hasScanned = false
    private var isCleaning = false

    var isBusyWithClean: Bool { isCleaning }

    // UI
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let ignoreListButton = NSButton()
    private let rescanButton = NSButton()
    private let cleanButton = NSButton()
    private let selectionLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let statusProgress = NSProgressIndicator()
    private var scrollTopConstraint: NSLayoutConstraint!

    override func loadView() {
        let root = NSView()

        // ===== 头部 =====
        let title = Theme.sectionTitle("垃圾清理")
        title.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(title)

        let subtitle = Theme.caption("清理系统缓存、日志与本机废纸篓，安装包自动移入废纸篓")
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(subtitle)

        // ===== 顶栏操作玻璃胶囊 =====
        let topActionsCapsule = Theme.makeGlassCapsule(cornerRadius: 18)
        topActionsCapsule.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topActionsCapsule)

        ignoreListButton.translatesAutoresizingMaskIntoConstraints = false
        ignoreListButton.bezelStyle = .rounded
        ignoreListButton.target = self
        ignoreListButton.action = #selector(ignoreListClicked)
        topActionsCapsule.addSubview(ignoreListButton)
        updateIgnoreListButtonTitle()

        rescanButton.translatesAutoresizingMaskIntoConstraints = false
        rescanButton.title = "重新扫描"
        rescanButton.bezelStyle = .rounded
        rescanButton.target = self
        rescanButton.action = #selector(rescanClicked)
        topActionsCapsule.addSubview(rescanButton)

        statusProgress.translatesAutoresizingMaskIntoConstraints = false
        statusProgress.style = .bar
        statusProgress.isHidden = true
        statusProgress.controlSize = .small
        root.addSubview(statusProgress)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.isHidden = true
        root.addSubview(statusLabel)

        // ===== 结果表格（保持干净纯色行，内容从底部玻璃操作胶囊下方滚过） =====
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .lineBorder
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = Theme.cornerMD
        scrollView.layer?.cornerCurve = .continuous
        scrollView.layer?.borderWidth = 0
        scrollView.drawsBackground = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 78, right: 0)

        tableView.headerView = nil
        tableView.rowSizeStyle = .custom
        tableView.selectionHighlightStyle = .none
        tableView.usesAlternatingRowBackgroundColors = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        // ===== 底部悬浮 Liquid Glass 操作胶囊 =====
        let footerGlass = Theme.makeGlassCapsule(cornerRadius: 24)
        footerGlass.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerGlass)

        selectionLabel.translatesAutoresizingMaskIntoConstraints = false
        selectionLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        selectionLabel.textColor = .labelColor
        footerGlass.addSubview(selectionLabel)

        cleanButton.translatesAutoresizingMaskIntoConstraints = false
        cleanButton.title = "开始清理"
        cleanButton.bezelStyle = .rounded
        cleanButton.controlSize = .large
        cleanButton.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        cleanButton.bezelColor = Theme.accent
        cleanButton.contentTintColor = .white
        cleanButton.target = self
        cleanButton.action = #selector(cleanClicked)
        cleanButton.isEnabled = false
        footerGlass.addSubview(cleanButton)

        scrollTopConstraint = scrollView.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 14)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            topActionsCapsule.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            topActionsCapsule.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            ignoreListButton.leadingAnchor.constraint(equalTo: topActionsCapsule.leadingAnchor, constant: 8),
            ignoreListButton.topAnchor.constraint(equalTo: topActionsCapsule.topAnchor, constant: 5),
            ignoreListButton.bottomAnchor.constraint(equalTo: topActionsCapsule.bottomAnchor, constant: -5),
            rescanButton.leadingAnchor.constraint(equalTo: ignoreListButton.trailingAnchor, constant: 6),
            rescanButton.trailingAnchor.constraint(equalTo: topActionsCapsule.trailingAnchor, constant: -8),
            rescanButton.centerYAnchor.constraint(equalTo: ignoreListButton.centerYAnchor),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: topActionsCapsule.leadingAnchor, constant: -12),

            statusProgress.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 10),
            statusProgress.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            statusProgress.widthAnchor.constraint(equalToConstant: 180),
            statusLabel.centerYAnchor.constraint(equalTo: statusProgress.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: statusProgress.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),

            scrollTopConstraint,
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),

            footerGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
            footerGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
            footerGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
            footerGlass.heightAnchor.constraint(equalToConstant: 52),

            selectionLabel.leadingAnchor.constraint(equalTo: footerGlass.leadingAnchor, constant: 18),
            selectionLabel.trailingAnchor.constraint(lessThanOrEqualTo: cleanButton.leadingAnchor, constant: -12),
            selectionLabel.centerYAnchor.constraint(equalTo: footerGlass.centerYAnchor),

            cleanButton.trailingAnchor.constraint(equalTo: footerGlass.trailingAnchor, constant: -12),
            cleanButton.centerYAnchor.constraint(equalTo: footerGlass.centerYAnchor),
            cleanButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 118)
        ])

        self.view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !hasScanned && !isScanning { startScan() }
    }

    // ===== 扫描 =====

    @objc private func rescanClicked() {
        guard !isScanning, !isCleaning else { return }
        startScan()
    }

    private func updateIgnoreListButtonTitle() {
        let n = IgnoreListStore.shared.userRules.count
        ignoreListButton.title = n > 0 ? "忽略列表（\(n)）" : "忽略列表"
    }

    @objc private func ignoreListClicked() {
        let sheet = IgnoreListSheetController()
        sheet.onChanged = { [weak self] in
            guard let self else { return }
            self.updateIgnoreListButtonTitle()
            if !self.isScanning && !self.isCleaning {
                self.startScan()
            }
            self.onIgnoreListChanged?()
        }
        presentAsSheet(sheet)
    }

    /// 供其他页面（如卸载页右键加入忽略）变更规则后同步本页计数与当前列表
    func syncAfterExternalIgnoreChange() {
        guard isViewLoaded else { return }
        removeIgnoredItemsFromCurrentList()
    }

    private func removeIgnoredItemsFromCurrentList() {
        for g in groups {
            g.items.removeAll { IgnoreListStore.shared.shouldIgnore(url: $0.url) }
        }
        rebuildRows()
        tableView.reloadData()
        updateFooter()
        updateIgnoreListButtonTitle()
    }

    @objc private func revealInFinderMenuClicked(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func ignoreExactPathMenuClicked(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? JunkItem else { return }
        let stdPath = item.url.standardizedFileURL.path
        guard !IgnoreListStore.isOverlyBroadPath(stdPath) else { return }
        IgnoreListStore.shared.addRule(.init(kind: .exactPath, value: stdPath))
        removeIgnoredItemsFromCurrentList()
        onIgnoreListChanged?()
    }

    @objc private func ignorePrefixMenuClicked(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? JunkItem else { return }
        let rawName = item.url.lastPathComponent
        let stem = (rawName as NSString).deletingPathExtension
        let suggested = stem.isEmpty ? rawName : stem

        let alert = NSAlert()
        alert.messageText = "按前缀忽略同类项目"
        alert.informativeText = "命中该前缀（不区分大小写）的文件或目录将在垃圾清理与残留扫描中自动跳过："
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = suggested
        alert.accessoryView = field
        alert.addButton(withTitle: "加入忽略")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let prefix = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                IgnoreListStore.shared.addRule(.init(kind: .namePrefix, value: prefix))
                removeIgnoredItemsFromCurrentList()
                onIgnoreListChanged?()
            }
        }
    }

    private func setStatusVisible(_ visible: Bool) {
        statusProgress.isHidden = !visible
        statusLabel.isHidden = !visible
        scrollTopConstraint?.constant = visible ? 44 : 14
        view.layoutSubtreeIfNeeded()
    }

    private func startScan() {
        isScanning = true
        rescanButton.isEnabled = false
        cleanButton.isEnabled = false
        setStatusVisible(true)
        statusProgress.isIndeterminate = false
        statusProgress.startAnimation(nil)
        statusLabel.stringValue = "正在准备扫描…"

        scanner.scan(onProgress: { [weak self] p in
            guard let self else { return }
            self.statusProgress.minValue = 0
            self.statusProgress.maxValue = Double(max(1, p.totalCategories))
            self.statusProgress.doubleValue = Double(p.categoryIndex)
            self.statusLabel.stringValue = "正在扫描「\(p.category.title)」（\(p.categoryIndex + 1)/\(p.totalCategories)）"
        }, onFinished: { [weak self] result in
            guard let self else { return }
            self.groups = result
            self.rebuildRows()
            self.tableView.reloadData()
            self.isScanning = false
            self.hasScanned = true
            self.rescanButton.isEnabled = true
            self.statusProgress.doubleValue = self.statusProgress.maxValue
            self.statusProgress.stopAnimation(nil)
            let total = result.reduce(Int64(0)) { $0 + $1.totalSize }
            let count = result.reduce(0) { $0 + $1.items.count }
            self.statusLabel.stringValue = "扫描完成：发现 \(count) 个项目，总占用 \(Theme.formatBytes(total))"
            self.updateFooter()
        })
    }

    private func rebuildRows() {
        rows = []
        for g in groups {
            rows.append(.header(g))
            for it in g.items { rows.append(.item(it, g)) }
        }
    }

    // ===== 清理 =====

    @objc private func cleanClicked() {
        guard !isScanning, !isCleaning else { return }
        let selected = groups.flatMap { $0.selectedItems }
        guard !selected.isEmpty else {
            let a = NSAlert()
            a.messageText = "没有勾选任何项目"
            a.informativeText = "请先在列表中勾选要清理的项目。"
            a.addButton(withTitle: "好")
            a.runModal()
            return
        }

        let total = selected.reduce(Int64(0)) { $0 + $1.size }
        let hasCautious = selected.contains { $0.cautionNote != nil }
        let hasInstallers = selected.contains { $0.category.preferTrashOnClean }
        let hasDirect = selected.contains { !$0.category.preferTrashOnClean }

        var desc = "将处理 \(selected.count) 个项目，预计释放 \(Theme.formatBytes(total))。"
        if hasInstallers && hasDirect {
            desc += "\n• 下载目录中的安装包将移入废纸篓；\n• 缓存、日志与废纸篓中的项目将被永久删除。"
        } else if hasInstallers {
            desc += "\n所选安装包将移入废纸篓（可在废纸篓中恢复）。"
        } else {
            desc += "\n所选项目将被永久删除。"
        }
        if hasCautious {
            desc += "\n\n⚠️ 注意：您勾选了高危开发数据（如 Xcode 发版归档或模拟器整机数据），清理后不可恢复！"
        }

        let confirm = NSAlert()
        confirm.alertStyle = hasCautious ? .critical : .warning
        confirm.messageText = "确认开始清理？"
        confirm.informativeText = desc
        confirm.addButton(withTitle: "清理")
        confirm.addButton(withTitle: "取消")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        isCleaning = true
        cleanButton.isEnabled = false
        rescanButton.isEnabled = false
        setStatusVisible(true)
        statusProgress.isIndeterminate = true
        statusProgress.startAnimation(nil)
        statusLabel.stringValue = "正在清理…"

        let sizeByPath = Dictionary(
            selected.map { ($0.url.standardizedFileURL.path, $0.size) },
            uniquingKeysWith: { first, _ in first }
        )
        let targets = selected.map {
            Cleaner.Target(
                url: $0.url,
                preferTrash: $0.category.preferTrashOnClean,
                cleanContentsOnly: $0.cleanContentsOnly,
                bootoutLaunchJob: false
            )
        }

        cleaner.delete(targets: targets) { [weak self] outcome in
            guard let self else { return }
            let freed = outcome.deleted.reduce(Int64(0)) { sum, url in
                sum + (sizeByPath[url.standardizedFileURL.path] ?? 0)
            }
            let deletedPaths = Set(outcome.deleted.map { $0.standardizedFileURL.path })
            for g in self.groups {
                g.items.removeAll { deletedPaths.contains($0.url.standardizedFileURL.path) }
            }
            self.rebuildRows()
            self.tableView.reloadData()
            self.isCleaning = false
            self.rescanButton.isEnabled = true
            self.statusProgress.stopAnimation(nil)
            self.statusLabel.stringValue = "清理完成：已处理 \(outcome.deleted.count) 项（\(Theme.formatBytes(freed))）"
            self.updateFooter()

            let alert = NSAlert()
            if outcome.failed.isEmpty {
                alert.messageText = "清理完毕"
                var msg = "共清理 \(outcome.deleted.count) 个项目，释放 \(Theme.formatBytes(freed))。"
                if outcome.usedAdmin { msg += "\n部分受保护位置的文件已通过管理员授权清理。" }
                alert.informativeText = msg
            } else {
                alert.messageText = "部分项目未能删除"
                var msg = "成功 \(outcome.deleted.count) 项（释放 \(Theme.formatBytes(freed))），未能删除 \(outcome.failed.count) 项。"
                if outcome.adminCancelled {
                    msg += "\n原因：已取消管理员密码授权，受保护目录的文件被跳过。"
                } else {
                    msg += "\n部分文件可能正被运行中的应用程序或系统守护进程占用，请退出相关应用后重试。"
                }
                alert.informativeText = msg
            }
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    private func updateFooter() {
        let selected = groups.flatMap { $0.selectedItems }
        let total = selected.reduce(Int64(0)) { $0 + $1.size }
        selectionLabel.stringValue = "已选 \(selected.count) 项 · \(Theme.formatBytes(total))"
        cleanButton.isEnabled = !selected.isEmpty && !isScanning && !isCleaning
    }

    // ===== 复选框事件 =====

    @objc private func headerCheckboxClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, id.hasPrefix("h"),
              let row = Int(id.dropFirst(1)),
              row >= 0, row < rows.count,
              case let .header(g) = rows[row] else { return }
        let allOn = !g.items.isEmpty && g.items.allSatisfy { $0.isSelected }
        for it in g.items { it.isSelected = !allOn }
        tableView.reloadData()
        updateFooter()
    }

    @objc private func itemCheckboxClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, id.hasPrefix("i"),
              let row = Int(id.dropFirst(1)),
              row >= 0, row < rows.count,
              case let .item(it, g) = rows[row] else { return }
        it.isSelected = (sender.state == .on)
        // 刷新该分组头行的复选框三态与已选大小
        if let headerRow = rows.firstIndex(where: { r in
            if case let .header(h) = r { return h === g } else { return false }
        }) {
            tableView.reloadData(forRowIndexes: IndexSet(integer: headerRow), columnIndexes: IndexSet(integer: 0))
        }
        updateFooter()
    }
}

// ===== 表格数据源/代理 =====

extension JunkViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { 38 }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard row >= 0, row < rows.count else { return false }
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < rows.count else { return nil }
        switch rows[row] {
        case let .header(g):
            return makeHeaderCell(g: g, row: row)
        case let .item(it, _):
            return makeItemCell(item: it, row: row)
        }
    }

    private func makeHeaderCell(g: JunkGroup, row: Int) -> NSView {
        let cell = NSTableCellView()
        let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(headerCheckboxClicked(_:)))
        cb.translatesAutoresizingMaskIntoConstraints = false
        let allOn = !g.items.isEmpty && g.items.allSatisfy { $0.isSelected }
        let anyOn = g.items.contains { $0.isSelected }
        cb.allowsMixedState = anyOn && !allOn
        cb.state = allOn ? .on : (anyOn ? .mixed : .off)
        cb.isEnabled = !g.items.isEmpty
        cb.identifier = NSUserInterfaceItemIdentifier("h\(row)")
        cell.addSubview(cb)

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        if let img = NSImage(systemSymbolName: g.category.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)) {
            iconView.image = img
        }
        iconView.contentTintColor = Theme.accent
        cell.addSubview(iconView)

        let title = NSTextField(labelWithString: "\(g.category.title)（\(g.items.count) 项）")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        cell.addSubview(title)

        let sizeText: String
        if anyOn && !allOn {
            sizeText = "已选 \(Theme.formatBytes(g.selectedSize)) / \(Theme.formatBytes(g.totalSize))"
        } else {
            sizeText = Theme.formatBytes(g.totalSize)
        }
        let sizeLabel = NSTextField(labelWithString: sizeText)
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -10),
            sizeLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            sizeLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func makeItemCell(item: JunkItem, row: Int) -> NSView {
        let cell = NSTableCellView()
        let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(itemCheckboxClicked(_:)))
        cb.translatesAutoresizingMaskIntoConstraints = false
        cb.state = item.isSelected ? .on : .off
        cb.identifier = NSUserInterfaceItemIdentifier("i\(row)")
        cell.addSubview(cb)

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let symbol = item.isDirectory ? "folder" : "doc"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)) {
            iconView.image = img
        }
        iconView.contentTintColor = .tertiaryLabelColor
        cell.addSubview(iconView)

        let name = NSTextField(labelWithString: item.name)
        name.translatesAutoresizingMaskIntoConstraints = false
        name.font = NSFont.systemFont(ofSize: 12.5)
        name.lineBreakMode = .byTruncatingMiddle
        name.toolTip = item.url.path
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(name)

        let sizeLabel = NSTextField(labelWithString: Theme.formatBytes(item.size))
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(sizeLabel)

        var constraints: [NSLayoutConstraint] = [
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 34),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            sizeLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            sizeLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ]

        if let caution = item.cautionNote {
            let badge = NSTextField(labelWithString: "⚠ \(caution)")
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            badge.textColor = .systemOrange
            badge.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            cell.addSubview(badge)
            constraints += [
                badge.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
                badge.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                badge.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -10)
            ]
        } else {
            constraints.append(name.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -10))
        }

        NSLayoutConstraint.activate(constraints)
        return cell
    }
}

// ===== 右键上下文菜单 =====

extension JunkViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count, case let .item(item, _) = rows[row] else { return }

        let reveal = NSMenuItem(title: "在访达中显示", action: #selector(revealInFinderMenuClicked(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = item.url
        menu.addItem(reveal)

        menu.addItem(.separator())

        let ignorePath = NSMenuItem(title: "忽略此项（永不清理）", action: #selector(ignoreExactPathMenuClicked(_:)), keyEquivalent: "")
        ignorePath.target = self
        ignorePath.representedObject = item
        menu.addItem(ignorePath)

        let ignorePrefix = NSMenuItem(title: "按前缀忽略同类项目…", action: #selector(ignorePrefixMenuClicked(_:)), keyEquivalent: "")
        ignorePrefix.target = self
        ignorePrefix.representedObject = item
        menu.addItem(ignorePrefix)
    }
}
