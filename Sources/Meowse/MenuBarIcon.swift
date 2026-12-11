import AppKit
import MeowseCore

/// The menu bar icon: a mouse with cat ears, from the website's 24-unit
/// outline scaled to the 16 pt height of a menu bar symbol, or the trackpad
/// it turns into while one scrolls. Every look has the same size, so the
/// glyph stays put as they change.
enum MenuBarIcon {

    /// A template image, so the menu bar tints it.
    static func image(_ look: MenuBarLook) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.set()
            if look.pad > 0 { drawTrackpad(look) } else { drawMouse(look) }
            if look.update {
                let dot = NSRect(x: 15.4, y: 0.4, width: 4.4, height: 4.4)
                // Clear a ring around the dot so it stands apart from the ear.
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.1, dy: -1.1)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Meowse"
        return image
    }

    /// From the outline's 24-unit grid to the image's points.
    @discardableResult
    private static func fit(_ path: NSBezierPath) -> NSBezierPath {
        path.transform(using: AffineTransform(scale: 0.8))
        path.transform(using: AffineTransform(translationByX: 0.4, byY: -0.2))
        return path
    }

    /// Strokes an outline path, `width` wide in the outline's grid.
    private static func stroke(_ path: NSBezierPath, width: CGFloat) {
        fit(path)
        path.lineWidth = width * 0.8
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    /// The wheel is shorter with eyes, to leave them room.
    private static func wheelLength(_ look: MenuBarLook) -> Double {
        look.eyes == .none ? 5 : 3.5
    }

    private static func drawMouse(_ look: MenuBarLook) {
        let glyph = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 4.5, width: 11, height: 16), xRadius: 5.5, yRadius: 5.5)
        for ear in [[(8.5, 5.5), (7.0, 2.5), (10.0, 4.5)], [(15.5, 5.5), (17.0, 2.5), (14.0, 4.5)]] {
            glyph.move(to: NSPoint(x: ear[0].0, y: ear[0].1))
            glyph.line(to: NSPoint(x: ear[1].0, y: ear[1].1))
            glyph.line(to: NSPoint(x: ear[2].0, y: ear[2].1))
        }
        if look.wheel {
            glyph.move(to: NSPoint(x: 12, y: 4.5))
            glyph.line(to: NSPoint(x: 12, y: 4.5 + wheelLength(look)))
        }
        stroke(glyph, width: 1.6)
        drawEyes(look, scale: 1)
        if look.wiggling {
            // Speed lines trailing the mouse, longest in the middle.
            for (y, length) in [(7.0, 2.6), (10.0, 3.4), (13.0, 2.6)] {
                let line = NSBezierPath()
                line.move(to: NSPoint(x: 1.2, y: y))
                line.line(to: NSPoint(x: 1.2 + length, y: y))
                line.lineWidth = 1.1
                line.lineCapStyle = .round
                line.stroke()
            }
        }
    }

    /// The mouse's eyes. While the mouse turns into the trackpad they shrink
    /// toward their middles by `scale`.
    private static func drawEyes(_ look: MenuBarLook, scale: CGFloat) {
        for x in [9.75, 14.25] {
            @discardableResult func place(_ path: NSBezierPath) -> NSBezierPath {
                if scale != 1 {
                    let middle = NSPoint(x: x, y: 13 - look.eyeLift)
                    path.transform(using: AffineTransform(m11: scale, m12: 0, m21: 0, m22: scale,
                                                          tX: middle.x * (1 - scale), tY: middle.y * (1 - scale)))
                }
                return fit(path)
            }
            switch look.eyes {
            case .none:
                break
            case .open:
                place(NSBezierPath(ovalIn: NSRect(x: x - 1, y: 12 - look.eyeLift, width: 2, height: 2))).fill()
            case .half:
                place(NSBezierPath(ovalIn: NSRect(x: x - 1, y: 12.55 - look.eyeLift, width: 2, height: 0.9))).fill()
            case .closed:
                let lid = NSBezierPath(), y = 12.8 - look.eyeLift
                lid.move(to: NSPoint(x: x - 1.25, y: y))
                lid.curve(to: NSPoint(x: x + 1.25, y: y),
                          controlPoint1: NSPoint(x: x - 0.6, y: y + 1), controlPoint2: NSPoint(x: x + 0.6, y: y + 1))
                place(lid)
                lid.lineWidth = 0.95 * scale
                lid.lineCapStyle = .round
                lid.stroke()
            }
        }
    }

    // MARK: - Trackpad

    // The trackpad, in the same 24-unit grid as the mouse.
    // As tall as the mouse with its ears, so it matches the menu bar's other
    // icons. The paw and face were drawn for a pad 13.5 tall and scale with it.
    private static let padRect = NSRect(x: 1.4, y: 3.5, width: 21.2, height: 16)
    private static let padRadius = 3.1
    private static let padScale: CGFloat = 16 / 13.5

    /// The trackpad, or a frame of the mouse turning into it: the body
    /// stretches while the ears, wheel and eyes draw in, then the paw (or
    /// face) stamps down a touch large and settles. No motion lines here for now.
    private static func drawTrackpad(_ look: MenuBarLook) {
        func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
        let s = smooth(min(1, look.pad / 0.55))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * s }
        let pad = padRect
        let body = NSRect(x: mix(6.5, pad.minX), y: mix(4.5, pad.minY), width: mix(11, pad.width), height: mix(16, pad.height))
        let radius = mix(5.5, padRadius)
        let glyph = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
        let e = 1 - s  // how much is left of the mouse's ears, wheel and eyes
        if e > 0.02 {
            for side in [1.0, -1.0] {
                func x(_ v: Double) -> Double { 12 + (v - 12) * side }
                let base = NSPoint(x: x(9.25), y: body.minY + 0.6)
                func toward(_ px: Double, _ py: Double) -> NSPoint {
                    NSPoint(x: base.x + (px - base.x) * e, y: base.y + (py - base.y) * e)
                }
                glyph.move(to: toward(x(8.5), 5.5))
                glyph.line(to: toward(x(7), 2.5))
                glyph.line(to: toward(x(10), 4.5))
            }
            if look.wheel {
                glyph.move(to: NSPoint(x: 12, y: body.minY))
                glyph.line(to: NSPoint(x: 12, y: body.minY + wheelLength(look) * e))
            }
        }
        stroke(glyph, width: 1.6)
        if e > 0.02 { drawEyes(look, scale: e) }

        if look.pad < 1 {
            guard look.pad > 0.4 else { return }
            let b = (look.pad - 0.4) / 0.6
            padContent(face: look.face > 0.5, x: 12, y: pad.midY, size: (1.3 - 0.3 * smooth(b)) * min(1, b * 2.2))
            return
        }
        // The paw and the face scroll up past each other inside the pad.
        NSGraphicsContext.saveGraphicsState()
        fit(NSBezierPath(roundedRect: pad.insetBy(dx: 1.45, dy: 1.45), xRadius: 1.3, yRadius: 1.3)).addClip()
        let f = smooth(look.face)
        if f < 1 { padContent(face: false, x: 12, y: pad.midY - 11.5 * f, size: 1) }
        if f > 0 { padContent(face: true, x: 12, y: pad.midY + 11.5 * (1 - f), size: 1) }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// What sits on the trackpad: the paw, or the face (ears in one stroke,
    /// and the eyes) while Keep Awake is on. Both are drawn around (x, y).
    private static func padContent(face: Bool, x: CGFloat, y: CGFloat, size: CGFloat) {
        guard size > 0.01 else { return }
        let size = size * padScale
        if !face {
            let p = paw()
            var t = AffineTransform(translationByX: x, byY: y - 0.35 * padScale)
            t.scale(size)
            p.transform(using: t)
            fit(p).fill()
            return
        }
        let ears = NSBezierPath()
        let points: [(CGFloat, CGFloat)] = [(-4, 1.85), (-4.6, -3.15), (-1.4, -1.15), (1.4, -1.15), (4.6, -3.15), (4, 1.85)]
        for (i, (px, py)) in points.enumerated() {
            let point = NSPoint(x: x + px * size, y: y - 0.1 * padScale + py * size)
            if i == 0 { ears.move(to: point) } else { ears.line(to: point) }
        }
        stroke(ears, width: 1.3)
        for dx in [-1.7, 1.7] as [CGFloat] {
            let r = 0.9 * size
            fit(NSBezierPath(ovalIn: NSRect(x: x + dx * size - r, y: y - 0.1 * padScale + 2.25 * size - r, width: 2 * r, height: 2 * r))).fill()
        }
    }

    /// A paw print centered on (0, 0).
    private static func paw() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 12, y: 12.2))
        p.curve(to: NSPoint(x: 15.4, y: 15.6), controlPoint1: NSPoint(x: 14.2, y: 12.2), controlPoint2: NSPoint(x: 15.6, y: 14.4))
        p.curve(to: NSPoint(x: 12, y: 16.5), controlPoint1: NSPoint(x: 15.2, y: 16.7), controlPoint2: NSPoint(x: 13.8, y: 16.5))
        p.curve(to: NSPoint(x: 8.6, y: 15.6), controlPoint1: NSPoint(x: 10.2, y: 16.5), controlPoint2: NSPoint(x: 8.8, y: 16.7))
        p.curve(to: NSPoint(x: 12, y: 12.2), controlPoint1: NSPoint(x: 8.4, y: 14.4), controlPoint2: NSPoint(x: 9.8, y: 12.2))
        p.close()
        for (x, y, ry) in [(8.6, 11.1, 1.3), (10.75, 9.4, 1.35), (13.25, 9.4, 1.35), (15.4, 11.1, 1.3)] {
            p.append(NSBezierPath(ovalIn: NSRect(x: x - 1.05, y: y - ry, width: 2.1, height: 2 * ry)))
        }
        let bounds = p.bounds
        p.transform(using: AffineTransform(translationByX: -bounds.midX, byY: -bounds.midY))
        return p
    }
}
