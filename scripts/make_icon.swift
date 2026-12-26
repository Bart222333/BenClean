import AppKit
import CoreGraphics

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: make_icon.swift <iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

/// 四角星（闪光）路径
func sparklePath(center: CGPoint, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let inner = radius * 0.32
    for i in 0..<4 {
        let aOuter = CGFloat(i) * .pi / 2
        let aInner = aOuter + .pi / 4
        let outer = CGPoint(x: center.x + cos(aOuter) * radius, y: center.y + sin(aOuter) * radius)
        let left = CGPoint(x: center.x + cos(aInner) * inner, y: center.y + sin(aInner) * inner)
        let aOuter2 = aOuter + .pi / 2
        let outer2 = CGPoint(x: center.x + cos(aOuter2) * radius, y: center.y + sin(aOuter2) * radius)
        if i == 0 { path.move(to: outer) } else { path.move(to: outer) }
        path.line(to: left)
        path.line(to: outer2)
        path.line(to: CGPoint(x: center.x + cos(aOuter2 + .pi / 4) * inner, y: center.y + sin(aOuter2 + .pi / 4) * inner))
        path.close()
    }
    return path
}

func drawIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // 圆角背景留出标准 macOS 图标内边距
    let inset = s * 0.09
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = bgRect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: cornerRadius, yRadius: cornerRadius)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.05, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    NSColor(calibratedRed: 0.10, green: 0.20, blue: 0.16, alpha: 1.0).setFill()
    bgPath.fill()
    cg.restoreGState()

    cg.saveGState()
    bgPath.addClip()

    // 绿色系渐变底（深绿 → 低饱和深绿 #4e9a7e 风格 → 亮绿）
    let colors = [
        NSColor(calibratedRed: 0.11, green: 0.27, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.24, green: 0.48, blue: 0.39, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.36, green: 0.66, blue: 0.53, alpha: 1.0).cgColor
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.58, 1.0])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: bgRect.minX, y: bgRect.minY),
        end: CGPoint(x: bgRect.maxX, y: bgRect.maxY),
        options: []
    )

    // 顶部微光玻璃高光
    let highlightRect = CGRect(x: bgRect.minX, y: bgRect.midY, width: bgRect.width, height: bgRect.height * 0.55)
    let hlColors = [
        NSColor.white.withAlphaComponent(0.18).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor
    ] as CFArray
    let hlGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: hlColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(
        hlGrad,
        start: CGPoint(x: bgRect.midX, y: bgRect.maxY),
        end: CGPoint(x: bgRect.midX, y: highlightRect.minY),
        options: []
    )

    // ===== 白色扫帚（柄在右上、刷头在左下，斜向） =====
    let w = bgRect.width
    let ox = bgRect.minX, oy = bgRect.minY
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * w, y: oy + y * w) }

    let p1 = P(0.70, 0.74)   // 柄顶端（缩短）
    let p2 = P(0.48, 0.48)   // 柄底端（接刷头，往中心靠）
    let dir = CGVector(dx: p2.x - p1.x, dy: p2.y - p1.y)
    let len = sqrt(dir.dx * dir.dx + dir.dy * dir.dy)
    let d = CGVector(dx: dir.dx / len, dy: dir.dy / len)          // 扫帚方向（左下）
    let perp = CGVector(dx: -d.dy, dy: d.dx)                       // 垂直方向

    NSColor.white.withAlphaComponent(0.96).setStroke()
    // 柄：粗圆头线
    let handle = NSBezierPath()
    handle.move(to: p1)
    handle.line(to: p2)
    handle.lineWidth = w * 0.070
    handle.lineCapStyle = .round
    handle.stroke()

    // 刷头：梯形（短边接柄，长边朝左下）+ 独立刷毛
    let halfShort = w * 0.100
    let halfLong = w * 0.165
    let headDepth = w * 0.190
    let q1 = CGPoint(x: p2.x + perp.dx * halfShort, y: p2.y + perp.dy * halfShort)
    let q2 = CGPoint(x: p2.x - perp.dx * halfShort, y: p2.y - perp.dy * halfShort)
    let baseX = p2.x + d.dx * headDepth, baseY = p2.y + d.dy * headDepth
    let r1 = CGPoint(x: baseX + perp.dx * halfLong, y: baseY + perp.dy * halfLong)
    let r2 = CGPoint(x: baseX - perp.dx * halfLong, y: baseY - perp.dy * halfLong)
    let head = NSBezierPath()
    head.move(to: q1)
    head.line(to: r1)
    head.line(to: r2)
    head.line(to: q2)
    head.close()
    NSColor.white.withAlphaComponent(0.96).setFill()
    head.fill()

    // 刷毛：长边外伸的圆头细线
    NSColor.white.withAlphaComponent(0.9).setStroke()
    let bristles = 5
    for i in 0..<bristles {
        let t = 0.12 + 0.76 * CGFloat(i) / CGFloat(bristles - 1)
        let sx = r1.x + (r2.x - r1.x) * t
        let sy = r1.y + (r2.y - r1.y) * t
        let bristle = NSBezierPath()
        bristle.move(to: CGPoint(x: sx, y: sy))
        bristle.line(to: CGPoint(x: sx + d.dx * w * 0.080, y: sy + d.dy * w * 0.080))
        bristle.lineWidth = w * 0.030
        bristle.lineCapStyle = .round
        bristle.stroke()
    }

    // 刷头与柄连接处的小箍
    NSColor.white.withAlphaComponent(0.5).setStroke()
    let band = NSBezierPath()
    band.move(to: CGPoint(x: p2.x + perp.dx * halfShort * 0.6, y: p2.y + perp.dy * halfShort * 0.6))
    band.line(to: CGPoint(x: p2.x - perp.dx * halfShort * 0.6, y: p2.y - perp.dy * halfShort * 0.6))
    band.lineWidth = w * 0.018
    band.lineCapStyle = .round
    band.stroke()

    // ===== 闪光点缀（扫过的痕迹） =====
    NSColor.white.setFill()
    sparklePath(center: P(0.28, 0.72), radius: w * 0.052).fill()
    sparklePath(center: P(0.20, 0.58), radius: w * 0.034).fill()
    sparklePath(center: P(0.66, 0.30), radius: w * 0.028).fill()

    cg.restoreGState()

    // 外圈细腻内高光描边
    NSColor.white.withAlphaComponent(0.28).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.006)
    bgPath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for (name, size) in sizes {
    let rep = drawIcon(size: size)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: outputDir.appendingPathComponent(name))
}
