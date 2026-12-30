import AppKit

/// 菜单栏里的岛仔标识。用矢量绘制，避免缩放时出现位图毛边。
enum MenuBarLogo {
    static func image() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }

        let capsule = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 1.5, width: 17, height: 15), xRadius: 7.5, yRadius: 7.5)
        NSColor(calibratedWhite: 0.05, alpha: 1).setFill()
        capsule.fill()

        let face = NSBezierPath(roundedRect: NSRect(x: 5, y: 5.5, width: 8, height: 7), xRadius: 3.5, yRadius: 3.5)
        NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
        face.fill()
        return image
    }
}
