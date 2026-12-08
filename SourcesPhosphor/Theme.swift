import AppKit

/// "Phosphor" theme: a one-colour amber instrument display. Square geometry, monospaced type,
/// inverse video for anything selected, dotted leaders and measuring ticks instead of ornament.
/// The engine files in ../Sources are shared with the XP build and talk to the theme through
/// the `XP` name, so this file aliases it at the bottom.
enum Phos {
    static func rgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }

    // Surfaces (warm blacks)
    static let void = hex(0x0A0805)        // window base, also the "ink" on inverse-video controls
    static let panel = hex(0x110E09)
    static let panelHi = hex(0x1B160D)
    static let line = hex(0x3D311B)        // structural hairlines
    static let workspace = hex(0x070604)   // behind the canvas

    // The one phosphor colour, at three intensities
    static let amber = hex(0xFFB000)
    static let amberDim = hex(0x8F6200)
    static let bright = hex(0xFFDF9E)

    static let text = hex(0xF0B95A)
    static let textDim = hex(0x9C7A40)
    static let grayText = hex(0x5C4A2A)

    /// Marquee and handle colour used by the shared canvas (alternates with white dashes,
    /// so it has to read on a white picture as well as on the dark workspace).
    static let selection = hex(0xE05A00)

    // Type: one monospaced family throughout.
    static func mono(_ size: CGFloat = 10) -> NSFont {
        NSFont(name: "PTMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
    static func bold(_ size: CGFloat = 10) -> NSFont {
        NSFont(name: "PTMono-Bold", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .bold)
    }
    static let uiFont = mono(11)

    // MARK: Drawing helpers (all in flipped coordinates: minY is the top)

    /// Runs `body` with a soft phosphor bloom behind whatever it draws.
    static func glow(_ c: NSColor = Phos.amber, radius: CGFloat = 4, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = c.withAlphaComponent(0.7)
        s.shadowBlurRadius = radius
        s.shadowOffset = .zero
        s.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func fill(_ r: NSRect, _ c: NSColor) { c.setFill(); r.fill() }

    static func frame(_ r: NSRect, _ c: NSColor) { c.setFill(); r.frame(withWidth: 1) }

    /// L-shaped marks on the four corners of `r`, drawn inside it.
    static func corners(_ r: NSRect, _ c: NSColor, len: CGFloat = 6, width: CGFloat = 1) {
        c.setFill()
        for x in [r.minX, r.maxX - len] {
            NSRect(x: x, y: r.minY, width: len, height: width).fill()
            NSRect(x: x, y: r.maxY - width, width: len, height: width).fill()
        }
        for y in [r.minY, r.maxY - len] {
            NSRect(x: r.minX, y: y, width: width, height: len).fill()
            NSRect(x: r.maxX - width, y: y, width: width, height: len).fill()
        }
    }

    /// Horizontal dotted leader.
    static func dots(fromX x0: CGFloat, toX x1: CGFloat, y: CGFloat, _ c: NSColor, step: CGFloat = 4) {
        c.setFill()
        var x = x0.rounded()
        while x < x1 { NSRect(x: x, y: y, width: 1, height: 1).fill(); x += step }
    }

    static func attrs(_ color: NSColor, _ font: NSFont, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .kern: kern]
    }

    static func drawText(_ s: String, at p: NSPoint, color: NSColor = Phos.text, font: NSFont = Phos.uiFont, kern: CGFloat = 0) {
        (s as NSString).draw(at: p, withAttributes: attrs(color, font, kern: kern))
    }

    static func textSize(_ s: String, font: NSFont = Phos.uiFont, kern: CGFloat = 0) -> NSSize {
        (s as NSString).size(withAttributes: attrs(.white, font, kern: kern))
    }

    /// Text centred in `r`.
    static func drawText(_ s: String, in r: NSRect, color: NSColor = Phos.text, font: NSFont = Phos.uiFont, kern: CGFloat = 0) {
        let sz = textSize(s, font: font, kern: kern)
        drawText(s, at: NSPoint(x: (r.midX - (sz.width - kern) / 2).rounded(), y: (r.midY - sz.height / 2).rounded()), color: color, font: font, kern: kern)
    }
}

/// Base class for flipped chrome views.
class PhosView: NSView {
    override var isFlipped: Bool { true }
    var background: NSColor? = Phos.panel

    override func draw(_ dirtyRect: NSRect) {
        if let bg = background { bg.setFill(); bounds.fill() }
    }
}

/// The shared tool icons are coloured pixel art; a one-colour display can't show hue, so each
/// pixel is redrawn by its brightness alone. `inverse` is for icons sitting on a lit (amber) cell.
enum PhosIcons {
    static func image(_ rows: [String], inverse: Bool = false, scale: CGFloat = 1) -> NSImage {
        let h = rows.count, w = rows.map(\.count).max() ?? 0
        // Dark art pixels are the drawn lines: they become the lit colour, light ones recede.
        let ink = inverse ? Phos.void : Phos.bright
        let paper = inverse ? Phos.hex(0xFFE2A8) : Phos.panelHi
        return NSImage(size: NSSize(width: CGFloat(w) * scale, height: CGFloat(h) * scale), flipped: true) { _ in
            NSGraphicsContext.current?.shouldAntialias = false
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() {
                    guard let p = Icons.palette[ch] else { continue }
                    let lum = (0.299 * CGFloat(p.r) + 0.587 * CGFloat(p.g) + 0.114 * CGFloat(p.b)) / 255
                    (ink.blended(withFraction: lum, of: paper) ?? ink).setFill()
                    NSRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale, width: scale, height: scale).fill()
                }
            }
            return true
        }
    }

    private static var cache: [Int: NSImage] = [:]

    static func tool(_ t: Tool, inverse: Bool = false) -> NSImage {
        let key = t.rawValue * 2 + (inverse ? 1 : 0)
        if let c = cache[key] { return c }
        let img = image(Icons.art[t] ?? [], inverse: inverse)
        cache[key] = img
        return img
    }
}

// Names the shared engine and the dialog layouts compile against.
typealias XP = Phos
typealias XPView = PhosView
