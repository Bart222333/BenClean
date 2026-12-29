import AppKit

/// 忽略列表管理弹窗：查看内置自动化脚本豁免，管理用户自定义的忽略路径/前缀/名称规则。
final class IgnoreListSheetController: NSViewController {
    var onChanged: (() -> Void)?

    private let store = IgnoreListStore.shared
    private var rules: [IgnoreListStore.Rule] = []
    private var didModify = false

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "暂无自定义忽略规则。可在垃圾清理列表右键任意项快速忽略，或点击左下角添加。")
    private let countLabel = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 420))

        let title = Theme.sectionTitle("忽略列表")
        title.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(title)

        let builtInCard = NSView()
        builtInCard.translatesAutoresizingMaskIntoConstraints = false
        builtInCard.wantsLayer = true
        builtInCard.layer?.cornerRadius = Theme.cornerMD
        builtInCard.layer?.cornerCurve = .continuous
        builtInCard.layer?.backgroundColor = Theme.surfaceBlock.cgColor
        root.addSubview(builtInCard)

        let builtInTitle = NSTextField(labelWithString: "内置本机自动化脚本保护（始终生效）")
        builtInTitle.translatesAutoresizingMaskIntoConstraints = false
        builtInTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        builtInTitle.textColor = .labelColor
        builtInCard.addSubview(builtInTitle)

        let builtInList = NSTextField(wrappingLabelWithString: IgnoreListStore.builtInAutomationPrefixes.joined(separator: "  ·  "))
        builtInList.translatesAutoresizingMaskIntoConstraints = false
        builtInList.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        builtInList.textColor = .secondaryLabelColor
        builtInCard.addSubview(builtInList)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        root.addSubview(countLabel)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = Theme.cornerMD
        scrollView.layer?.cornerCurve = .continuous
        scrollView.drawsBackground = true

        tableView.headerView = nil
        tableView.rowHeight = 36
        tableView.selectionHighlightStyle = .none
        tableView.usesAlternatingRowBackgroundColors = false
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rule"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 2
        emptyLabel.lineBreakMode = .byWordWrapping
        root.addSubview(emptyLabel)

        let addPrefixBtn = NSButton(title: "+ 添加前缀/名称", target: self, action: #selector(addPrefixClicked))
        addPrefixBtn.translatesAutoresizingMaskIntoConstraints = false
        addPrefixBtn.bezelStyle = .rounded
        root.addSubview(addPrefixBtn)

        let addPathBtn = NSButton(title: "+ 选择文件/目录", target: self, action: #selector(addPathClicked))
        addPathBtn.translatesAutoresizingMaskIntoConstraints = false
        addPathBtn.bezelStyle = .rounded
        root.addSubview(addPathBtn)

        let doneBtn = NSButton(title: "完成", target: self, action: #selector(doneClicked))
        doneBtn.translatesAutoresizingMaskIntoConstraints = false
        doneBtn.bezelStyle = .rounded
        doneBtn.bezelColor = Theme.accent
        doneBtn.contentTintColor = .white
        doneBtn.keyEquivalent = "\r"
        root.addSubview(doneBtn)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            builtInCard.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            builtInCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            builtInCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            builtInTitle.topAnchor.constraint(equalTo: builtInCard.topAnchor, constant: 10),
            builtInTitle.leadingAnchor.constraint(equalTo: builtInCard.leadingAnchor, constant: 12),
            builtInTitle.trailingAnchor.constraint(equalTo: builtInCard.trailingAnchor, constant: -12),

            builtInList.topAnchor.constraint(equalTo: builtInTitle.bottomAnchor, constant: 4),
            builtInList.leadingAnchor.constraint(equalTo: builtInCard.leadingAnchor, constant: 12),
            builtInList.trailingAnchor.constraint(equalTo: builtInCard.trailingAnchor, constant: -12),
            builtInList.bottomAnchor.constraint(equalTo: builtInCard.bottomAnchor, constant: -10),

            countLabel.topAnchor.constraint(equalTo: builtInCard.bottomAnchor, constant: 14),
            countLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),

            scrollView.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: doneBtn.topAnchor, constant: -14),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -24),

            addPrefixBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            addPrefixBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),

            addPathBtn.leadingAnchor.constraint(equalTo: addPrefixBtn.trailingAnchor, constant: 8),
            addPathBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),

            doneBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            doneBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            doneBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 78)
        ])

        self.view = root
        reloadRules()
    }

    private func reloadRules() {
        rules = store.userRules
        countLabel.stringValue = "自定义忽略规则（\(rules.count) 条）"
        emptyLabel.isHidden = !rules.isEmpty
        tableView.reloadData()
    }

    @objc private func addPrefixClicked() {
        let alert = NSAlert()
        alert.messageText = "添加忽略规则"
        alert.informativeText = "选择匹配方式并输入文件或目录名（不区分大小写），例如 my-script 或 com.example.，命中后将在垃圾清理与残留扫描中自动跳过。"

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 62))
        let modeControl = NSSegmentedControl(labels: ["前缀匹配", "精确名称"], trackingMode: .selectOne, target: nil, action: nil)
        modeControl.selectedSegment = 0
        modeControl.frame = NSRect(x: 0, y: 34, width: 184, height: 26)
        accessory.addSubview(modeControl)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "例如：my-backup"
        accessory.addSubview(field)

        alert.accessoryView = accessory
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind: IgnoreListStore.Rule.Kind = (modeControl.selectedSegment == 1) ? .exactName : .namePrefix
            if !text.isEmpty, store.addRule(.init(kind: kind, value: text)) {
                didModify = true
                reloadRules()
            }
        }
    }

    @objc private func addPathClicked() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.message = "选择要在 BenClean 清理中永久跳过的文件或目录"
        panel.prompt = "加入忽略"
        if panel.runModal() == .OK {
            var added = false
            var rejectedPaths: [String] = []
            for url in panel.urls {
                let stdPath = url.standardizedFileURL.path
                if IgnoreListStore.isOverlyBroadPath(stdPath) {
                    rejectedPaths.append(stdPath)
                    continue
                }
                if store.addRule(.init(kind: .exactPath, value: stdPath)) {
                    added = true
                }
            }
            if added {
                didModify = true
                reloadRules()
            }
            if !rejectedPaths.isEmpty {
                let warn = NSAlert()
                warn.alertStyle = .warning
                warn.messageText = "不能忽略过宽的根路径"
                warn.informativeText = "以下路径范围过大，加入忽略会导致扫描大面积失效，请选择更具体的子目录或文件：\n" + rejectedPaths.joined(separator: "\n")
                warn.addButton(withTitle: "好")
                warn.runModal()
            }
        }
    }

    @objc private func removeRuleClicked(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < rules.count else { return }
        store.removeRule(id: rules[row].id)
        didModify = true
        reloadRules()
    }

    @objc private func doneClicked() {
        dismiss(self)
        if didModify {
            onChanged?()
        }
    }
}

extension IgnoreListSheetController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rules.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < rules.count else { return nil }
        let rule = rules[row]
        let cell = NSTableCellView()

        let badge = NSTextField(labelWithString: rule.kind.displayTitle)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        badge.textColor = Theme.accent
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4
        badge.layer?.cornerCurve = .continuous
        badge.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.12).cgColor
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(badge)

        let label = NSTextField(labelWithString: rule.value)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = rule.value
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)

        let removeBtn = NSButton(title: "移除", target: self, action: #selector(removeRuleClicked(_:)))
        removeBtn.translatesAutoresizingMaskIntoConstraints = false
        removeBtn.bezelStyle = .inline
        removeBtn.controlSize = .small
        removeBtn.tag = row
        removeBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        cell.addSubview(removeBtn)

        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            badge.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 36),

            label.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: removeBtn.leadingAnchor, constant: -10),

            removeBtn.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            removeBtn.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
