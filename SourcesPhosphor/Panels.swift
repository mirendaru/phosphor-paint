import AppKit

/// Small caps heading followed by a dotted leader.
private func drawHeading(_ s: String, at p: NSPoint, width: CGFloat) {
    let f = Phos.mono(9)
    Phos.drawText(s, at: p, color: Phos.textDim, font: f, kern: 1)
    let w = Phos.textSize(s, font: f, kern: 1).width
    Phos.dots(fromX: p.x + w + 3, toX: p.x + width, y: p.y + 6, Phos.line)
}

/// Tool rail: a 2-column grid of tool cells (the current one in inverse video) with its options underneath.
final class ToolBoxView: PhosView {
    static let width: CGFloat = 76
    let state: PaintState
    var onHelp: ((String?) -> Void)?
    var onMagnify: ((Int) -> Void)?
    private let btn: CGFloat = 31, pitch: CGFloat = 31, left: CGFloat = 7, top: CGFloat = 20
    private var hoverTool: Tool?

    init(state: PaintState) {
        self.state = state
        super.init(frame: .zero)
        for t in Tool.allCases { addToolTip(rect(for: t), owner: t.name as NSString, userData: nil) }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func rect(for t: Tool) -> NSRect {
        let i = t.rawValue
        return NSRect(x: left + CGFloat(i % 2) * pitch, y: top + CGFloat(i / 2) * pitch, width: btn + 1, height: btn + 1)
    }

    private var optionsRect: NSRect { NSRect(x: left, y: top + 8 * pitch + 20, width: 2 * pitch + 1, height: 70) }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let t = Tool.allCases.first { rect(for: $0).contains(p) }
        if t != hoverTool { hoverTool = t; onHelp?(t?.help); needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) { hoverTool = nil; onHelp?(nil); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Phos.fill(NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height), Phos.line)
        drawHeading("TOOLS", at: NSPoint(x: left, y: 5), width: 2 * pitch + 1)

        // Cells share their borders, like a table.
        for t in Tool.allCases {
            let r = rect(for: t)
            let sel = t == state.tool
            if !sel {
                Phos.fill(r, t == hoverTool ? Phos.panelHi : Phos.void)
                Phos.frame(r, Phos.line)
                if t == hoverTool { Phos.corners(r.insetBy(dx: 2, dy: 2), Phos.amber, len: 4) }
            }
        }
        for t in Tool.allCases {
            let r = rect(for: t)
            let sel = t == state.tool
            if sel { Phos.glow(radius: 5) { Phos.fill(r, Phos.amber) } }
            PhosIcons.tool(t, inverse: sel).draw(in: NSRect(x: r.minX + 8, y: r.minY + 8, width: 16, height: 16), from: .zero,
                                                 operation: .sourceOver, fraction: sel || t == hoverTool ? 1 : 0.85, respectFlipped: true, hints: nil)
        }

        let ob = optionsRect
        drawHeading("OPTION", at: NSPoint(x: left, y: ob.minY - 15), width: ob.width)
        Phos.fill(ob, Phos.void)
        Phos.frame(ob, Phos.line)
        NSGraphicsContext.current?.shouldAntialias = false
        for opt in options() {
            if opt.selected { Phos.fill(opt.rect, Phos.amber) }
            opt.draw(opt.rect, opt.selected ? Phos.void : Phos.text)
        }
        NSGraphicsContext.current?.shouldAntialias = true
    }

    // MARK: Options box

    private struct Option {
        let rect: NSRect
        let selected: Bool
        let draw: (NSRect, NSColor) -> Void
        let pick: () -> Void
    }

    private func options() -> [Option] {
        let ob = optionsRect.insetBy(dx: 2, dy: 2)
        let s = state
        func rows(_ n: Int, height: CGFloat? = nil, top: CGFloat = 0) -> [NSRect] {
            let h = height ?? (ob.height - top) / CGFloat(n)
            return (0..<n).map { NSRect(x: ob.minX + 1, y: ob.minY + top + CGFloat($0) * h, width: ob.width - 2, height: h) }
        }
        /// Shrinks a row to `w` wide, centred.
        func narrow(_ r: NSRect, _ w: CGFloat) -> NSRect { r.insetBy(dx: ((r.width - w) / 2).rounded(), dy: 0) }

        switch s.tool {
        case .select, .freeSelect, .text:
            let rs = rows(2, height: 26, top: 6)
            return [false, true].enumerated().map { i, transparent in
                Option(rect: rs[i], selected: s.transparentSelection == transparent, draw: { r, c in
                    ToolBoxView.drawSelectionMode(r, transparent: transparent, color: c)
                }, pick: { s.transparentSelection = transparent })
            }
        case .eraser:
            let rs = rows(4)
            return [4, 6, 8, 10].enumerated().map { i, size in
                Option(rect: narrow(rs[i], 20), selected: s.eraserSize == size, draw: { r, c in
                    c.setFill()
                    NSRect(x: r.midX - CGFloat(size / 2), y: r.midY - CGFloat(size / 2), width: CGFloat(size), height: CGFloat(size)).fill()
                }, pick: { s.eraserSize = size })
            }
        case .magnifier:
            let rs = rows(4)
            return [1, 2, 6, 8].enumerated().map { i, z in
                Option(rect: narrow(rs[i], 30), selected: s.magnifierLevel == z, draw: { r, c in
                    NSGraphicsContext.current?.shouldAntialias = true
                    Phos.drawText("\(z)×", in: r, color: c, font: Phos.mono(10))
                    NSGraphicsContext.current?.shouldAntialias = false
                }, pick: { [weak self] in
                    s.magnifierLevel = z
                    self?.onMagnify?(z)
                })
            }
        case .brush:
            var out: [Option] = []
            let cw = ((ob.width - 4) / 3).rounded(.down), ch = (ob.height / 4 - 1).rounded(.down)
            for (row, shape) in [BrushShape.circle, .square, .slash, .backslash].enumerated() {
                for col in 0..<3 {
                    let r = NSRect(x: ob.minX + 2 + CGFloat(col) * cw, y: ob.minY + 2 + CGFloat(row) * ch, width: cw, height: ch)
                    let size = shape == .circle ? [7, 4, 1][col] : [8, 5, 2][col]
                    out.append(Option(rect: r, selected: s.brushShape == shape && s.brushSize == col, draw: { r, c in
                        ToolBoxView.drawBrush(shape, size: size, in: r, color: c)
                    }, pick: { s.brushShape = shape; s.brushSize = col }))
                }
            }
            return out
        case .airbrush:
            let half = ((ob.width - 2) / 2).rounded(.down)
            let rs = [
                NSRect(x: ob.minX + 1, y: ob.minY + 2, width: half, height: 28),
                NSRect(x: ob.minX + 1 + half, y: ob.minY + 2, width: half, height: 28),
                NSRect(x: ob.minX + 1, y: ob.minY + 32, width: ob.width - 2, height: 32),
            ]
            return (0..<3).map { i in
                Option(rect: rs[i], selected: s.airbrushSize == i, draw: { r, c in
                    ToolBoxView.drawSpray(radius: [4, 8, 12][i], in: r, color: c)
                }, pick: { s.airbrushSize = i })
            }
        case .line, .curve:
            let rs = rows(5)
            return (1...5).map { w in
                Option(rect: rs[w - 1].insetBy(dx: 2, dy: 1), selected: s.lineWidth == w, draw: { r, c in
                    c.setFill()
                    NSRect(x: r.minX + 5, y: (r.midY - CGFloat(w) / 2).rounded(.down), width: r.width - 10, height: CGFloat(w)).fill()
                }, pick: { s.lineWidth = w })
            }
        case .rect, .polygon, .ellipse, .roundRect:
            let rs = rows(3, height: 20, top: 3)
            return [FillStyle.outline, .outlineFill, .fillOnly].enumerated().map { i, style in
                Option(rect: rs[i].insetBy(dx: 1, dy: 1), selected: s.fillStyle == style, draw: { r, c in
                    let box = NSRect(x: r.minX + 8, y: r.minY + 4, width: r.width - 16, height: r.height - 8)
                    let inner = c == Phos.void ? Phos.amberDim : Phos.textDim
                    switch style {
                    case .outline:
                        c.setFill(); box.frame(withWidth: 1)
                    case .outlineFill:
                        inner.setFill(); box.fill()
                        c.setFill(); box.frame(withWidth: 1)
                    case .fillOnly:
                        inner.setFill(); box.fill()
                    }
                }, pick: { s.fillStyle = style })
            }
        default:
            return []
        }
    }

    static func drawSelectionMode(_ r: NSRect, transparent: Bool, color: NSColor) {
        // Little picture of shapes, with or without an opaque backdrop.
        let box = NSRect(x: (r.midX - 15).rounded(), y: r.minY + 2, width: 30, height: r.height - 4)
        let selected = color == Phos.void
        if !transparent { (selected ? Phos.bright : Phos.line).setFill(); box.fill() }
        NSGraphicsContext.current?.shouldAntialias = true
        (selected ? Phos.hex(0x5A3E00) : Phos.amberDim).setFill()
        NSBezierPath(ovalIn: NSRect(x: box.minX + 3, y: box.minY + 3, width: 12, height: 12)).fill()
        (selected ? Phos.void : Phos.amber).setFill()
        NSRect(x: box.minX + 13, y: box.minY + 8, width: 13, height: 11).fill()
        (selected ? Phos.hex(0x8F6200) : Phos.bright).setFill()
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: box.minX + 8, y: box.maxY - 2))
        tri.line(to: NSPoint(x: box.minX + 16, y: box.minY + 10))
        tri.line(to: NSPoint(x: box.minX + 22, y: box.maxY - 2))
        tri.close()
        tri.fill()
        NSGraphicsContext.current?.shouldAntialias = false
        color.setFill()
        box.frame(withWidth: 1)
    }

    static func drawBrush(_ shape: BrushShape, size: Int, in r: NSRect, color: NSColor) {
        color.setFill()
        let cx = Int(r.midX), cy = Int(r.midY)
        let o = size / 2
        switch shape {
        case .circle:
            if size <= 1 { NSRect(x: cx, y: cy, width: 1, height: 1).fill(); return }
            let rad = Double(size) / 2
            for y in 0..<size {
                for x in 0..<size {
                    let dx = Double(x) + 0.5 - rad, dy = Double(y) + 0.5 - rad
                    if dx * dx + dy * dy <= rad * rad + 0.25 { NSRect(x: cx - o + x, y: cy - o + y, width: 1, height: 1).fill() }
                }
            }
        case .square:
            NSRect(x: cx - o, y: cy - o, width: size, height: size).fill()
        case .slash:
            for i in 0..<size { NSRect(x: cx - o + i, y: cy + o - i, width: 1, height: 1).fill() }
        case .backslash:
            for i in 0..<size { NSRect(x: cx - o + i, y: cy - o + i, width: 1, height: 1).fill() }
        }
    }

    static func drawSpray(radius: Int, in r: NSRect, color: NSColor) {
        color.setFill()
        var g = SeededRandom(seed: UInt64(radius))
        let cx = Int(r.midX), cy = Int(r.midY)
        for _ in 0..<(radius * 4) {
            let dx = Int(g.next() % UInt64(2 * radius + 1)) - radius
            let dy = Int(g.next() % UInt64(2 * radius + 1)) - radius
            if dx * dx + dy * dy <= radius * radius { NSRect(x: cx + dx, y: cy + dy, width: 1, height: 1).fill() }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let t = Tool.allCases.first(where: { rect(for: $0).contains(p) }) {
            state.tool = t
            return
        }
        if let o = options().first(where: { $0.rect.contains(p) }) { o.pick() }
    }
}

/// Tiny deterministic PRNG so the airbrush preview doesn't flicker between redraws.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

/// Current-colour well, the 28-colour palette and hex readouts.
final class ColorBoxView: PhosView {
    static let height: CGFloat = 50
    let state: PaintState
    var onEditColor: ((Int) -> Void)?
    var onHelp: ((String?) -> Void)?

    init(state: PaintState) {
        self.state = state
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    private let cols = 14

    private func cellRect(_ i: Int) -> NSRect {
        NSRect(x: 56 + CGFloat(i % cols) * 20, y: 9 + CGFloat(i / cols) * 17, width: 18, height: 15)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        onHelp?("Selects colors for drawing and filling. Right-click to select the background color.")
    }
    override func mouseExited(with event: NSEvent) { onHelp?(nil) }

    private func hex(_ p: Pixel) -> String { String(format: "#%02X%02X%02X", p.r, p.g, p.b) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Phos.fill(NSRect(x: 0, y: 0, width: bounds.width, height: 1), Phos.line)

        // Background colour chip (lower right) under the foreground chip (upper left).
        let fore = NSRect(x: 11, y: 8, width: 21, height: 21)
        let back = fore.offsetBy(dx: 12, dy: 12)
        for (r, c) in [(back, state.secondary), (fore, state.primary)] {
            Phos.fill(r.insetBy(dx: -2, dy: -2), Phos.panel)
            Phos.frame(r.insetBy(dx: -2, dy: -2), Phos.textDim)
            Phos.fill(r, c.nsColor)
        }

        // The palette is the one place real colour appears. Corner marks = foreground,
        // underline = background.
        for (i, c) in state.palette.enumerated() {
            let r = cellRect(i)
            Phos.fill(r, c.nsColor)
            Phos.frame(r, Phos.line)
            if c == state.primary { Phos.glow(radius: 3) { Phos.corners(r.insetBy(dx: -2, dy: -2), Phos.bright, len: 5) } }
            if c == state.secondary { Phos.fill(NSRect(x: r.minX + 4, y: r.maxY + 1, width: r.width - 8, height: 1), Phos.amber) }
        }

        // Hex readouts, when there is room for them.
        let x = cellRect(cols - 1).maxX + 18
        if bounds.width > x + 100 {
            for (i, (name, p)) in [("FG", state.primary), ("BG", state.secondary)].enumerated() {
                let y = 9 + CGFloat(i) * 17
                Phos.fill(NSRect(x: x, y: y + 1, width: 20, height: 13), Phos.line)
                Phos.drawText(name, in: NSRect(x: x, y: y + 1, width: 20, height: 13), color: Phos.text, font: Phos.mono(9))
                Phos.drawText(hex(p), at: NSPoint(x: x + 27, y: y + 1), color: Phos.bright, font: Phos.mono(10))
            }
        }
    }

    override func mouseDown(with event: NSEvent) { pick(event, secondary: false) }
    override func rightMouseDown(with event: NSEvent) { pick(event, secondary: true) }

    private func pick(_ event: NSEvent, secondary: Bool) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = state.palette.indices.first(where: { cellRect($0).insetBy(dx: -1, dy: -1).contains(p) }) else { return }
        if secondary { state.secondary = state.palette[i] } else { state.primary = state.palette[i] }
        if event.clickCount == 2 && !secondary { onEditColor?(i) }
    }
}

/// The font strip shown while using the Text tool.
final class TextToolbarView: PhosView {
    static let height: CGFloat = 30
    let state: PaintState
    private let fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var toggles: [ToggleButton] = []

    init(state: PaintState) {
        self.state = state
        super.init(frame: .zero)
        for p in [fontPopup, sizePopup] {
            p.controlSize = .small
            p.font = Phos.mono(10)
            p.target = self
            addSubview(p)
        }
        fontPopup.addItems(withTitles: NSFontManager.shared.availableFontFamilies)
        fontPopup.selectItem(withTitle: state.fontName)
        fontPopup.action = #selector(fontChanged)
        let sizes = [8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72]
        sizePopup.addItems(withTitles: sizes.map(String.init))
        sizePopup.selectItem(withTitle: String(state.fontSize))
        sizePopup.action = #selector(sizeChanged)
        for (i, label) in ["B", "I", "U"].enumerated() {
            let t = ToggleButton(label: label, style: i)
            t.onToggle = { [weak self] on in
                guard let s = self?.state else { return }
                switch i { case 0: s.bold = on; case 1: s.italic = on; default: s.underline = on }
            }
            toggles.append(t)
            addSubview(t)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        fontPopup.frame = NSRect(x: 48, y: 4, width: 180, height: 22)
        sizePopup.frame = NSRect(x: 232, y: 4, width: 60, height: 22)
        for (i, t) in toggles.enumerated() { t.frame = NSRect(x: 302 + CGFloat(i) * 27, y: 5, width: 24, height: 20) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Phos.fill(NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), Phos.line)
        Phos.drawText("FONT", at: NSPoint(x: 10, y: 9), color: Phos.textDim, font: Phos.mono(9), kern: 1)
    }

    @objc private func fontChanged() { state.fontName = fontPopup.titleOfSelectedItem ?? "Arial" }
    @objc private func sizeChanged() { state.fontSize = Int(sizePopup.titleOfSelectedItem ?? "12") ?? 12 }

    final class ToggleButton: NSView {
        let label: String
        let style: Int
        var isOn = false { didSet { needsDisplay = true } }
        var onToggle: ((Bool) -> Void)?

        init(label: String, style: Int) {
            self.label = label; self.style = style
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }

        override func mouseDown(with event: NSEvent) {
            isOn.toggle()
            onToggle?(isOn)
        }

        override func draw(_ dirtyRect: NSRect) {
            if isOn {
                Phos.glow(radius: 3) { Phos.fill(bounds, Phos.amber) }
            } else {
                Phos.fill(bounds, Phos.panelHi)
                Phos.frame(bounds, Phos.line)
            }
            var f = Phos.mono(12)
            let fm = NSFontManager.shared
            if style == 0 { f = fm.convert(f, toHaveTrait: .boldFontMask) }
            if style == 1 { f = fm.convert(f, toHaveTrait: .italicFontMask) }
            var a = Phos.attrs(isOn ? Phos.void : Phos.text, f)
            if style == 2 { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            let s = (label as NSString).size(withAttributes: a)
            (label as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: a)
        }
    }
}
