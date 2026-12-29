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

    // MARK: - FlClash 4-Level Neutral Surfaces & Corner Scale
    static let surfacePage = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 17/255, green: 17/255, blue: 19/255, alpha: 1)
            : NSColor(srgbRed: 239/255, green: 239/255, blue: 241/255, alpha: 1)
    }
    static let surfaceCard = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 31/255, green: 31/255, blue: 35/255, alpha: 1)
            : NSColor(srgbRed: 250/255, green: 250/255, blue: 252/255, alpha: 1)
    }
    static let surfaceBlock = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 43/255, green: 43/255, blue: 48/255, alpha: 1)
            : NSColor(srgbRed: 239/255, green: 239/255, blue: 241/255, alpha: 1)
    }
    static let dividerColor = NSColor.labelColor.withAlphaComponent(0.14)

    static let cornerSM: CGFloat = 8
    static let cornerMD: CGFloat = 16
    static let cornerLG: CGFloat = 20

    static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 原生 Liquid Glass 浮层容器（macOS 26+ 使用 NSGlassEffectView，低版本回退 NSVisualEffectView 柔光玻璃）。
    /// 仅用于悬浮操作胶囊与顶栏按钮容器，绝不用于扫描结果列表行。
    static func makeGlassCapsule(cornerRadius: CGFloat = 22, tint: NSColor? = nil) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            if let tint {
                glass.tintColor = tint
            }
            return glass
        } else {
            let vfx = NSVisualEffectView()
            vfx.material = .hudWindow
            vfx.blendingMode = .withinWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = cornerRadius
            vfx.layer?.cornerCurve = .continuous
            vfx.layer?.borderWidth = 0.8
            vfx.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
            return vfx
        }
    }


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
