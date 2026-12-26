import AppKit

/// 垃圾清理页：扫描系统缓存/日志/废纸篓/Xcode 垃圾/安装包，勾选后清理。
/// 功能范围对应 CleanMyMac「垃圾清理」模块（去掉邮件附件子项），见分析手记 §六。
final class JunkViewController: NSViewController {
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

    // UI
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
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

        let subtitle = Theme.caption("清理系统缓存、日志与废纸篓，释放存储空间")
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(subtitle)

        rescanButton.translatesAutoresizingMaskIntoConstraints = false
        rescanButton.title = "重新扫描"
        rescanButton.bezelStyle = .rounded
        rescanButton.target = self
        rescanButton.action = #selector(rescanClicked)
        root.addSubview(rescanButton)

        statusProgress.translatesAutoresizingMaskIntoConstraints = false
        statusProgress.style = .bar
        statusProgress.isHidden = true
        statusProgress.controlSize = .small
        root.addSubview(statusProgress)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.isHidden = true
        root.addSubview(statusLabel)

        // ===== 结果表格 =====
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .lineBorder
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 8
        scrollView.layer?.borderWidth = 0
        scrollView.drawsBackground = true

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
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        // ===== 底栏 =====
        selectionLabel.translatesAutoresizingMaskIntoConstraints = false
        selectionLabel.font = NSFont.systemFont(ofSize: 12)
        selectionLabel.textColor = .secondaryLabelColor
        root.addSubview(selectionLabel)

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
        root.addSubview(cleanButton)

        scrollTopConstraint = scrollView.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 14)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            rescanButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            rescanButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),

            statusProgress.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 10),
            statusProgress.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            statusProgress.widthAnchor.constraint(equalToConstant: 180),
            statusLabel.centerYAnchor.constraint(equalTo: statusProgress.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: statusProgress.trailingAnchor, constant: 8),

            scrollTopConstraint,
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: selectionLabel.topAnchor, constant: -12),

            selectionLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            selectionLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            cleanButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            cleanButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            cleanButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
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
            self.statusProgress.maxValue = Double(p.totalCategories)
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
            self.statusProgress.stopAnimation(nil)
            let total = result.reduce(Int64(0)) { $0 + $1.totalSize }
            let count = result.reduce(0) { $0 + $1.items.count }
            self.statusLabel.stringValue = "扫描完成：\(count) 个项目，共 \(Theme.formatBytes(total))"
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
        let confirm = NSAlert()
        confirm.messageText = "开始清理？"
        confirm.informativeText = "将删除 \(selected.count) 个项目，共 \(Theme.formatBytes(total))。废纸篓中的项目将被永久删除。"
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

        // 先记录待删项目的大小（删除后模型里就查不到了）
        let sizeByPath = Dictionary(uniqueKeysWithValues: selected.map {
            ($0.url.standardizedFileURL.path, $0.size)
        })

        cleaner.delete(urls: selected.map { $0.url }) { [weak self] outcome in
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
            self.updateFooter()
            NSLog("BENGCLEAN clean-completion deleted=%d failed=%d usedAdmin=%d",
                  outcome.deleted.count, outcome.failed.count, outcome.usedAdmin ? 1 : 0)

            let alert = NSAlert()
            if outcome.failed.isEmpty {
                alert.messageText = "清理完毕"
                var msg = "共删除 \(outcome.deleted.count) 个项目，释放 \(Theme.formatBytes(freed))。"
                if outcome.usedAdmin { msg += "\n部分系统位置的文件已经管理员授权删除。" }
                alert.informativeText = msg
            } else {
                alert.messageText = "部分项目未能删除"
                alert.informativeText = "成功 \(outcome.deleted.count) 项（释放 \(Theme.formatBytes(freed))），失败 \(outcome.failed.count) 项。\n请确保退出所有相关的应用程序，然后重试。"
            }
            alert.addButton(withTitle: "好")
            let resp = alert.runModal()
            NSLog("BENGCLEAN clean-alert-returned resp=%ld", resp.rawValue)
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
              case let .header(g) = rows[row] else { return }
        let allOn = g.items.allSatisfy { $0.isSelected }
        for it in g.items { it.isSelected = !allOn }
        tableView.reloadData()
        updateFooter()
    }

    @objc private func itemCheckboxClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, id.hasPrefix("i"),
              let row = Int(id.dropFirst(1)),
              case let .item(it, g) = rows[row] else { return }
        it.isSelected = (sender.state == .on)
        // 刷新该分组头行的复选框与大小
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
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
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
        cb.state = allOn ? .on : (anyOn ? .mixed : .off)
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
        cell.addSubview(title)

        let sizeLabel = NSTextField(labelWithString: Theme.formatBytes(g.totalSize))
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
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
        cell.addSubview(name)

        let sizeLabel = NSTextField(labelWithString: Theme.formatBytes(item.size))
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = NSFont.systemFont(ofSize: 12)
        sizeLabel.textColor = .secondaryLabelColor
        cell.addSubview(sizeLabel)

        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 34),
            cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.leadingAnchor.constraint(equalTo: cb.trailingAnchor, constant: 8),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            sizeLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            sizeLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
