import AppKit

/// 侧边栏单个条目（图标 + 标题，选中态绿底白字）
private final class SidebarItemView: NSView {
    let index: Int
    var onClick: ((Int) -> Void)?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var selected = false { didSet { updateAppearance() } }

    init(index: Int, title: String, symbolName: String) {
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Theme.cornerSM
        layer?.cornerCurve = .continuous

        iconView.translatesAutoresizingMaskIntoConstraints = false
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)) {
            iconView.image = img
        }
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.stringValue = title
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ b: Bool) { selected = b }

    private func updateAppearance() {
        if selected {
            layer?.backgroundColor = Theme.accent.cgColor
            iconView.contentTintColor = .white
            titleLabel.textColor = .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = .secondaryLabelColor
            titleLabel.textColor = .labelColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(index)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    // 无障碍：暴露为按钮，支持 AXPress 点击（VoiceOver / 自动化测试）
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { titleLabel.stringValue }
    override func accessibilityValue() -> Any? { selected ? 1 : 0 }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        onClick?(index)
        return true
    }
}

/// 主窗口：左侧边栏（垃圾清理 / 卸载软件 / 软件更新）+ 右侧内容区，含清理/卸载进行中退出保护
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let junkVC = JunkViewController()
    private let uninstallerVC = UninstallerViewController()
    private let updateVC = SoftwareUpdateViewController()
    private let contentContainer = NSView()
    private var sidebarItems: [SidebarItemView] = []
    private var currentModule = -1

    var isPerformingDestructiveTask: Bool {
        junkVC.isBusyWithClean || uninstallerVC.isBusyWithUninstall
    }

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = Theme.windowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 820, height: 520)
        window.setFrameAutosaveName("BenCleanMainWindow")
        window.center()
        self.init(window: window)
        window.delegate = self
        junkVC.onIgnoreListChanged = { [weak self] in
            self?.uninstallerVC.refreshCurrentAppLeftoversIfNeeded()
        }
        uninstallerVC.onIgnoreListChanged = { [weak self] in
            self?.junkVC.syncAfterExternalIgnoreChange()
        }
        buildUI()
        selectModule(0)
    }

    func openSoftwareUpdateAndCheck() {
        selectModule(2)
        updateVC.triggerCheck()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isPerformingDestructiveTask {
            return confirmInterruptTask()
        }
        return true
    }

    /// 清理/卸载进行中请求退出的二次确认（参考 CleanMyMac 退出中断保护文案）
    func confirmInterruptTask() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "正在执行清理或卸载操作"
        alert.informativeText = "现在退出应用程序将中断当前进程，并可能导致清理或卸载结果不完整。"
        alert.addButton(withTitle: "继续等待")
        alert.addButton(withTitle: "仍要退出")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func buildUI() {
        guard let window else { return }
        let content = window.contentView!

        // 侧边栏背景（毛玻璃）
        let sidebarBG = NSVisualEffectView()
        sidebarBG.translatesAutoresizingMaskIntoConstraints = false
        sidebarBG.material = .sidebar
        sidebarBG.blendingMode = .behindWindow
        sidebarBG.state = .active
        content.addSubview(sidebarBG)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(contentContainer)

        // 侧边栏条目标题
        let header = NSTextField(labelWithString: "BenClean")
        header.translatesAutoresizingMaskIntoConstraints = false
        header.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        header.textColor = Theme.accentDark
        content.addSubview(header)

        let itemClean = SidebarItemView(index: 0, title: "垃圾清理", symbolName: "sparkles")
        let itemUninstall = SidebarItemView(index: 1, title: "卸载软件", symbolName: "trash")
        let itemUpdate = SidebarItemView(index: 2, title: "软件更新", symbolName: "arrow.triangle.2.circlepath")
        for item in [itemClean, itemUninstall, itemUpdate] {
            item.translatesAutoresizingMaskIntoConstraints = false
            item.onClick = { [weak self] idx in self?.selectModule(idx) }
            content.addSubview(item)
        }
        sidebarItems = [itemClean, itemUninstall, itemUpdate]

        NSLayoutConstraint.activate([
            sidebarBG.topAnchor.constraint(equalTo: content.topAnchor),
            sidebarBG.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebarBG.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebarBG.widthAnchor.constraint(equalToConstant: 200),

            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 38),
            header.leadingAnchor.constraint(equalTo: sidebarBG.leadingAnchor, constant: 18),

            itemClean.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18),
            itemClean.leadingAnchor.constraint(equalTo: sidebarBG.leadingAnchor, constant: 10),
            itemClean.trailingAnchor.constraint(equalTo: sidebarBG.trailingAnchor, constant: -10),

            itemUninstall.topAnchor.constraint(equalTo: itemClean.bottomAnchor, constant: 4),
            itemUninstall.leadingAnchor.constraint(equalTo: sidebarBG.leadingAnchor, constant: 10),
            itemUninstall.trailingAnchor.constraint(equalTo: sidebarBG.trailingAnchor, constant: -10),

            itemUpdate.topAnchor.constraint(equalTo: itemUninstall.bottomAnchor, constant: 4),
            itemUpdate.leadingAnchor.constraint(equalTo: sidebarBG.leadingAnchor, constant: 10),
            itemUpdate.trailingAnchor.constraint(equalTo: sidebarBG.trailingAnchor, constant: -10),

            contentContainer.topAnchor.constraint(equalTo: content.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: sidebarBG.trailingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
    }

    private func selectModule(_ index: Int) {
        guard index != currentModule else { return }
        currentModule = index
        for (i, item) in sidebarItems.enumerated() { item.setSelected(i == index) }

        let vc: NSViewController
        switch index {
        case 0: vc = junkVC
        case 1: vc = uninstallerVC
        default: vc = updateVC
        }
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(vc.view)
        NSLayoutConstraint.activate([
            vc.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])
    }
}
