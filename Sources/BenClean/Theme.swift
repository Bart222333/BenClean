import AppKit

/// BenClean 视觉主题：低饱和深绿（#4e9a7e 风格），与用户定制界面偏好一致
enum Theme {
    /// 主强调色 #4e9a7e
    static let accent = NSColor(srgbRed: 0.306, green: 0.604, blue: 0.494, alpha: 1.0)
    /// 深绿（按压/深色态）
    static let accentDark = NSColor(srgbRed: 0.208, green: 0.455, blue: 0.365, alpha: 1.0)
    /// 浅绿选中底色（侧边栏未选中悬停等）
    static let accentSoft = NSColor(srgbRed: 0.306, green: 0.604, blue: 0.494, alpha: 0.16)

    static let windowTitle = "BenClean"

    static func primaryButton(_ title: String, target: AnyObject?, action: Selector?) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .large
        b.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        b.bezelColor = accent
        b.contentTintColor = .white
        return b
    }

    static func secondaryButton(_ title: String, target: AnyObject?, action: Selector?) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .regular
        return b
    }

    static func sectionTitle(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = NSFont.systemFont(ofSize: 20, weight: .bold)
        return f
    }

    static func caption(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = NSFont.systemFont(ofSize: 12)
        f.textColor = .secondaryLabelColor
        f.lineBreakMode = .byTruncatingTail
        return f
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useGB, .useMB, .useKB, .useBytes]
        return f.string(fromByteCount: bytes)
    }
}
