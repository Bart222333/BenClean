import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 单实例保护：防止从不同路径启动多个实例
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "local.bart222.BenClean"
        if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { $0.processIdentifier != selfPID && !$0.isTerminated }) {
            existing.activate()
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        let wc = MainWindowController()
        mainWindowController = wc
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()

        // 启动后静默检查更新（24 小时节流），发现新版本才弹窗
        UpdateChecker.shared.checkInBackgroundIfNeeded { [weak self] release in
            self?.showNewVersionAlert(release)
        }
    }

    private func showNewVersionAlert(_ release: UpdateChecker.AppRelease) {
        let alert = NSAlert()
        if let build = release.build {
            alert.messageText = "发现新版本 BenClean \(release.version) (\(build))"
        } else {
            alert.messageText = "发现新版本 BenClean \(release.version)"
        }
        var msg = release.notes ?? ""
        if let d = release.release_date { msg += "\n发布日期：\(d)" }
        alert.informativeText = msg
        alert.addButton(withTitle: "前往下载")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn,
           let urlStr = release.download_url, let url = URL(string: urlStr) {
            NSWorkspace.shared.open(url)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let wc = mainWindowController, wc.isPerformingDestructiveTask {
            return wc.confirmInterruptTask() ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
            mainWindowController?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    @objc private func checkForUpdatesFromMenu() {
        mainWindowController?.showWindow(nil)
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        mainWindowController?.openSoftwareUpdateAndCheck()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 BenClean",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        let checkUpdateItem = NSMenuItem(title: "检查更新…",
                                         action: #selector(checkForUpdatesFromMenu),
                                         keyEquivalent: "")
        checkUpdateItem.target = self
        appMenu.addItem(checkUpdateItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 BenClean",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部显示",
                        action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 BenClean",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 编辑菜单（搜索框等文本输入需要）
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        _ = editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")

        NSApp.mainMenu = mainMenu
    }
}
