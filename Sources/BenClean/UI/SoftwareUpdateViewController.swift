import AppKit

/// 软件更新页：显示当前版本、同步启动静默检查结果、手动检查更新与下载入口。
/// 发版机制 = 推送 app-updates 仓库的 versions.json（与家族其他 App 一致）。
final class SoftwareUpdateViewController: NSViewController {
    private let checker = UpdateChecker.shared

    private enum State { case idle, checking, upToDate, newVersion, error }
    private var state: State = .idle
    private var pendingRelease: UpdateChecker.AppRelease?
    private var lastCheckError: String = ""

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let versionLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let statusIcon = NSImageView()
    private let statusTitle = NSTextField(labelWithString: "")
    private let statusNotes = NSTextField(wrappingLabelWithString: "")
    private let lastCheckLabel = NSTextField(labelWithString: "")
    private let downloadButton = NSButton()
    private let checkButton = NSButton()

    override func loadView() {
        let root = NSView()

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        root.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        titleLabel.stringValue = "BenClean"
        root.addSubview(titleLabel)

        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        versionLabel.font = NSFont.systemFont(ofSize: 13)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.stringValue = "当前版本 \(checker.currentVersion) (\(checker.currentBuild))"
        root.addSubview(versionLabel)

        let sep = NSBox()
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.boxType = .separator
        root.addSubview(sep)

        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusIcon)

        statusTitle.translatesAutoresizingMaskIntoConstraints = false
        statusTitle.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        root.addSubview(statusTitle)

        statusNotes.translatesAutoresizingMaskIntoConstraints = false
        statusNotes.font = NSFont.systemFont(ofSize: 12)
        statusNotes.textColor = .secondaryLabelColor
        statusNotes.alignment = .center
        statusNotes.isHidden = true
        root.addSubview(statusNotes)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isHidden = true
        root.addSubview(spinner)

        lastCheckLabel.translatesAutoresizingMaskIntoConstraints = false
        lastCheckLabel.font = NSFont.systemFont(ofSize: 11)
        lastCheckLabel.textColor = .tertiaryLabelColor
        root.addSubview(lastCheckLabel)

        checkButton.translatesAutoresizingMaskIntoConstraints = false
        checkButton.title = "检查更新"
        checkButton.bezelStyle = .rounded
        checkButton.controlSize = .large
        checkButton.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        checkButton.bezelColor = Theme.accent
        checkButton.contentTintColor = .white
        checkButton.target = self
        checkButton.action = #selector(checkClicked)
        root.addSubview(checkButton)

        downloadButton.translatesAutoresizingMaskIntoConstraints = false
        downloadButton.title = "前往下载"
        downloadButton.bezelStyle = .rounded
        downloadButton.controlSize = .regular
        downloadButton.target = self
        downloadButton.action = #selector(downloadClicked)
        downloadButton.isHidden = true
        root.addSubview(downloadButton)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: root.topAnchor, constant: 48),
            iconView.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 84),
            iconView.heightAnchor.constraint(equalToConstant: 84),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 14),
            titleLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            versionLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            versionLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            sep.topAnchor.constraint(equalTo: versionLabel.bottomAnchor, constant: 22),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 48),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -48),

            statusIcon.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 28),
            statusIcon.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            statusIcon.widthAnchor.constraint(equalToConstant: 28),
            statusIcon.heightAnchor.constraint(equalToConstant: 28),

            statusTitle.topAnchor.constraint(equalTo: statusIcon.bottomAnchor, constant: 10),
            statusTitle.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 24),
            statusTitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            statusTitle.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            statusNotes.topAnchor.constraint(equalTo: statusTitle.bottomAnchor, constant: 8),
            statusNotes.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 48),
            statusNotes.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -48),

            downloadButton.topAnchor.constraint(equalTo: statusNotes.bottomAnchor, constant: 12),
            downloadButton.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            spinner.centerYAnchor.constraint(equalTo: statusIcon.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            lastCheckLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            lastCheckLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            checkButton.bottomAnchor.constraint(equalTo: lastCheckLabel.topAnchor, constant: -24),
            checkButton.centerXAnchor.constraint(equalTo: root.centerXAnchor)
        ])

        self.view = root
        syncStateFromChecker()
        renderState()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        syncStateFromChecker()
        renderState()
    }

    /// 同步启动静默检查已缓存的结果，避免用户切进更新页仍看到「未检查」
    private func syncStateFromChecker() {
        if checker.isChecking {
            state = .checking
            return
        }
        guard state == .idle, checker.lastCheckDate != nil else { return }
        if let err = checker.lastCheckError {
            state = .error
            lastCheckError = err
        } else if checker.hasUpdate {
            state = .newVersion
            pendingRelease = checker.latest
        } else {
            state = .upToDate
        }
    }

    func triggerCheck() {
        _ = self.view
        guard state != .checking else { return }
        checkClicked()
    }

    @objc private func checkClicked() {
        state = .checking
        pendingRelease = nil
        spinner.startAnimation(nil)
        renderState()
        checker.check(interactive: true, completion: { [weak self] error in
            guard let self else { return }
            self.spinner.stopAnimation(nil)
            if let error {
                self.state = .error
                self.lastCheckError = error
            } else {
                self.state = self.checker.hasUpdate ? .newVersion : .upToDate
                if self.state == .newVersion { self.pendingRelease = self.checker.latest }
            }
            self.renderState()
        })
    }

    @objc private func downloadClicked() {
        guard let urlStr = pendingRelease?.download_url,
              let url = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(url)
    }

    private func renderState() {
        checkButton.isEnabled = (state != .checking)
        spinner.isHidden = (state != .checking)
        if state == .checking { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        statusNotes.isHidden = true
        downloadButton.isHidden = true

        switch state {
        case .idle:
            statusIcon.image = symbol("info.circle", color: .tertiaryLabelColor)
            statusTitle.stringValue = "点按「检查更新」获取新版本"
        case .checking:
            statusIcon.image = nil
            statusTitle.stringValue = "正在检查更新…"
        case .upToDate:
            statusIcon.image = symbol("checkmark.circle.fill", color: Theme.accent)
            statusTitle.stringValue = "已是最新版本"
        case .newVersion:
            statusIcon.image = symbol("arrow.down.circle.fill", color: Theme.accent)
            var t = "发现新版本 \(pendingRelease?.version ?? "")"
            if let build = pendingRelease?.build { t += " (\(build))" }
            if let d = pendingRelease?.release_date { t += " · \(d)" }
            statusTitle.stringValue = t
            statusNotes.isHidden = false
            statusNotes.stringValue = pendingRelease?.notes ?? ""
            downloadButton.isHidden = (pendingRelease?.download_url ?? "").isEmpty
        case .error:
            statusIcon.image = symbol("exclamationmark.triangle.fill", color: .systemOrange)
            statusTitle.stringValue = "检查失败"
            statusNotes.isHidden = false
            statusNotes.stringValue = lastCheckError
        }

        if let d = checker.lastCheckDate {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm"
            lastCheckLabel.stringValue = "上次检查：\(f.string(from: d))"
        } else {
            lastCheckLabel.stringValue = ""
        }
    }

    private func symbol(_ name: String, color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 26, weight: .regular))?
            .tinted(with: color)
    }
}

extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let img = NSImage(size: size, flipped: false) { [weak self] rect in
            guard let self else { return false }
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        img.isTemplate = false
        return img
    }
}
