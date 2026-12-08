import AppKit

/// Borderless window that draws its own instrument frame.
class PhosWindow: NSWindow {
    var restoreFrame: NSRect?

    init(contentRect: NSRect, resizable: Bool) {
        super.init(contentRect: contentRect, styleMask: resizable ? [.borderless, .resizable, .miniaturizable] : [.borderless, .miniaturizable],
                   backing: .buffered, defer: false)
        isOpaque = true
        backgroundColor = Phos.void
        hasShadow = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isMaximized: Bool { restoreFrame != nil }

    func toggleMaximize() {
        if let r = restoreFrame {
            restoreFrame = nil
            setFrame(r, display: true, animate: true)
        } else if let s = screen ?? NSScreen.main {
            restoreFrame = frame
            setFrame(s.visibleFrame, display: true, animate: true)
        }
        (contentView as? FrameView)?.titleBar.needsDisplay = true
        (contentView as? FrameView)?.titleBar.updateButtons()
    }
}

typealias XPWindow = PhosWindow

/// Root view: a square frame (title strip on top, measuring strip along the bottom) around a client view.
final class FrameView: NSView {
    static let titleHeight: CGFloat = 30
    static let side: CGFloat = 4
    static let footer: CGFloat = 14
    /// How much bigger than its client a framed window is.
    static let extra = NSSize(width: 2 * side, height: titleHeight + footer)

    let titleBar: TitleBarView
    let client: NSView
    let resizable: Bool
    let isDialog: Bool

    init(title: String, client: NSView, isDialog: Bool, resizable: Bool) {
        self.client = client
        self.resizable = resizable
        self.isDialog = isDialog
        titleBar = TitleBarView(title: title, isDialog: isDialog)
        super.init(frame: .zero)
        addSubview(titleBar)
        addSubview(client)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var isActive: Bool { window?.isKeyWindow ?? true }

    override func layout() {
        super.layout()
        let f = FrameView.self
        titleBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: f.titleHeight)
        client.frame = NSRect(x: f.side, y: f.titleHeight, width: bounds.width - 2 * f.side, height: bounds.height - f.titleHeight - f.footer)
    }

    override func draw(_ dirtyRect: NSRect) {
        let f = FrameView.self
        let active = isActive
        let b = bounds
        Phos.fill(b, Phos.void)
        Phos.fill(NSRect(x: 0, y: 0, width: b.width, height: f.titleHeight), Phos.panel)
        // Double rule under the title strip.
        Phos.fill(NSRect(x: 0, y: f.titleHeight - 1, width: b.width, height: 1), active ? Phos.amberDim : Phos.line)
        Phos.fill(NSRect(x: 0, y: f.titleHeight - 3, width: b.width, height: 1), Phos.line)

        // Measuring strip along the bottom: a tick every 8 pt, a taller one every 40.
        let fy = b.height - f.footer
        var x: CGFloat = 8, i = 0
        while x < b.width - 8 {
            let tall = i % 5 == 0
            Phos.fill(NSRect(x: x, y: b.height - (tall ? 9 : 6), width: 1, height: tall ? 5 : 2), tall && active ? Phos.amberDim : Phos.line)
            x += 8; i += 1
        }
        _ = fy

        Phos.frame(b, active ? Phos.amberDim : Phos.line)
        if active { Phos.corners(b, Phos.amber, len: 12, width: 2) }
    }

    // MARK: Edge resizing

    private func edges(at p: NSPoint) -> (l: Bool, r: Bool, t: Bool, b: Bool) {
        let g: CGFloat = 6
        let corner = p.x > bounds.width - 18 && p.y > bounds.height - 18
        return (p.x < g, p.x > bounds.width - g || corner, false, p.y > bounds.height - FrameView.footer)
    }

    override func resetCursorRects() {
        guard resizable, let w = window as? PhosWindow, !w.isMaximized else { return }
        let b = bounds, g: CGFloat = 6, fh = FrameView.footer
        addCursorRect(NSRect(x: 0, y: g, width: g, height: b.height - fh - g), cursor: .frameResize(position: .left, directions: .all))
        addCursorRect(NSRect(x: b.width - g, y: g, width: g, height: b.height - 18 - g), cursor: .frameResize(position: .right, directions: .all))
        addCursorRect(NSRect(x: g, y: b.height - fh, width: b.width - 18 - g, height: fh), cursor: .frameResize(position: .bottom, directions: .all))
        addCursorRect(NSRect(x: 0, y: b.height - fh, width: g, height: fh), cursor: .frameResize(position: .bottomLeft, directions: .all))
        addCursorRect(NSRect(x: b.width - 18, y: b.height - 18, width: 18, height: 18), cursor: .frameResize(position: .bottomRight, directions: .all))
    }

    override func mouseDown(with event: NSEvent) {
        guard resizable, let w = window as? PhosWindow, !w.isMaximized else { return }
        let e = edges(at: convert(event.locationInWindow, from: nil))
        guard e.l || e.r || e.t || e.b else { return }
        FrameView.trackResize(window: w, event: event, left: e.l, right: e.r, top: e.t, bottom: e.b)
    }

    /// Manual live-resize loop for a borderless window.
    static func trackResize(window w: NSWindow, event: NSEvent, left: Bool, right: Bool, top: Bool, bottom: Bool) {
        let start = NSEvent.mouseLocation
        let f0 = w.frame
        let minS = w.minSize
        while let ev = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if ev.type == .leftMouseUp { break }
            let p = NSEvent.mouseLocation
            let dx = p.x - start.x, dy = p.y - start.y
            var f = f0
            if right { f.size.width = max(minS.width, f0.width + dx) }
            if left { f.size.width = max(minS.width, f0.width - dx); f.origin.x = f0.maxX - f.width }
            if bottom { f.size.height = max(minS.height, f0.height - dy); f.origin.y = f0.maxY - f.height }
            if top { f.size.height = max(minS.height, f0.height + dy) }
            w.setFrame(f, display: true)
        }
        w.invalidateShadow()
    }
}

/// Title strip: dot-matrix mark, the document written as a path, round caption buttons.
/// The strip's background is drawn by FrameView.
final class TitleBarView: NSView {
    var title: String { didSet { needsDisplay = true } }
    let isDialog: Bool
    private var buttons: [TitleButton] = []
    var onClose: (() -> Void)?

    init(title: String, isDialog: Bool) {
        self.title = title
        self.isDialog = isDialog
        super.init(frame: .zero)
        let kinds: [TitleButton.Kind] = isDialog ? [.close] : [.minimize, .maximize, .close]
        for k in kinds {
            let b = TitleButton(kind: k)
            b.action = { [weak self, weak b] in self?.buttonPressed(b?.kind ?? k) }
            buttons.append(b)
            addSubview(b)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    var isActive: Bool { window?.isKeyWindow ?? true }

    func updateButtons() {
        for b in buttons where b.kind == .maximize || b.kind == .restore {
            b.kind = (window as? PhosWindow)?.isMaximized == true ? .restore : .maximize
        }
    }

    private let buttonSize: CGFloat = 16

    override func layout() {
        super.layout()
        var x = bounds.width - 10 - buttonSize
        for b in buttons.reversed() {
            b.frame = NSRect(x: x, y: 6, width: buttonSize, height: buttonSize)
            x -= buttonSize + 7
        }
    }

    private func buttonPressed(_ k: TitleButton.Kind) {
        switch k {
        case .close: if let onClose { onClose() } else { window?.performClose(nil) }
        case .minimize: window?.miniaturize(nil)
        case .maximize, .restore: (window as? PhosWindow)?.toggleMaximize()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = isActive
        let midY: CGFloat = 14
        var x: CGFloat = 12

        // 3×3 dot-matrix mark: a lit diagonal, like a stroke.
        for row in 0..<3 {
            for col in 0..<3 {
                let lit = col == 2 - row
                Phos.fill(NSRect(x: x + CGFloat(col) * 4, y: midY - 5 + CGFloat(row) * 4, width: 2, height: 2),
                          lit && active ? Phos.amber : Phos.line.blended(withFraction: lit ? 0.5 : 0, of: Phos.textDim)!)
            }
        }
        x += 18

        // The main window's "name - Paint" is shown as a path: PAINT:/NAME
        var name = title
        var prefix = ":: "
        if !isDialog {
            if name.hasSuffix(" - Paint") { name.removeLast(8) }
            prefix = "PAINT:/"
        }
        let s = NSMutableAttributedString(string: prefix, attributes: Phos.attrs(active ? Phos.textDim : Phos.grayText, Phos.mono(11)))
        s.append(NSAttributedString(string: name.uppercased(), attributes: Phos.attrs(active ? Phos.bright : Phos.textDim, Phos.bold(11), kern: 0.5)))
        let limit = (buttons.first?.frame.minX ?? bounds.width) - x - 26
        let h = s.size().height
        let w = min(s.size().width, max(0, limit))
        let ty = (midY - h / 2).rounded()
        let draw = { s.draw(with: NSRect(x: x, y: ty, width: max(0, limit), height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        if active { Phos.glow(radius: 3, draw) } else { draw() }
        // Block cursor after the name.
        if active { Phos.fill(NSRect(x: x + w + 3, y: midY - 5, width: 6, height: 11), Phos.amber) }

        // Dotted leader out to the caption buttons.
        let lx = x + w + 18, rx = (buttons.first?.frame.minX ?? bounds.width) - 10
        if rx - lx > 30 { Phos.dots(fromX: lx, toX: rx, y: midY, active ? Phos.amberDim : Phos.line) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, !isDialog {
            (window as? PhosWindow)?.toggleMaximize()
            return
        }
        if (window as? PhosWindow)?.isMaximized == true { return }
        window?.performDrag(with: event)
    }
}

/// Round minimise / maximise / close caption button.
final class TitleButton: NSView {
    enum Kind { case minimize, maximize, restore, close }
    var kind: Kind { didSet { needsDisplay = true } }
    var action: (() -> Void)?
    private var hover = false, pressed = false

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        pressed = true; needsDisplay = true
        while let ev = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = bounds.contains(convert(ev.locationInWindow, from: nil))
            if ev.type == .leftMouseUp {
                pressed = false; hover = false; needsDisplay = true
                if inside { action?() }
                return
            }
            if pressed != inside { pressed = inside; needsDisplay = true }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = window?.isKeyWindow ?? true
        let c = active || hover ? Phos.amber : Phos.textDim
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        let lit = hover || pressed
        if lit {
            (pressed ? Phos.bright : c).setFill()
            Phos.glow(radius: 4) { ring.fill() }
        } else {
            c.withAlphaComponent(0.7).setStroke()
            ring.lineWidth = 1
            ring.stroke()
        }

        let ink = lit ? Phos.void : c
        ink.setFill(); ink.setStroke()
        NSGraphicsContext.current?.shouldAntialias = kind == .close
        let cx = bounds.midX, cy = bounds.midY
        switch kind {
        case .close:
            let x = NSBezierPath()
            x.move(to: NSPoint(x: cx - 3, y: cy - 3)); x.line(to: NSPoint(x: cx + 3, y: cy + 3))
            x.move(to: NSPoint(x: cx + 3, y: cy - 3)); x.line(to: NSPoint(x: cx - 3, y: cy + 3))
            x.lineWidth = 1.4
            x.stroke()
        case .minimize:
            NSRect(x: cx - 3, y: cy + 2, width: 6, height: 1).fill()
        case .maximize:
            NSRect(x: cx - 3, y: cy - 3, width: 6, height: 6).frame(withWidth: 1)
        case .restore:
            NSRect(x: cx - 1, y: cy - 4, width: 5, height: 5).frame(withWidth: 1)
            NSRect(x: cx - 4, y: cy - 1, width: 5, height: 5).fill()
        }
    }
}

/// Square push button, labelled like a terminal prompt choice: [ OK ]
final class PhosButton: NSView {
    var title: String { didSet { needsDisplay = true } }
    var isDefault = false
    var isEnabled = true { didSet { needsDisplay = true } }
    var action: (() -> Void)?
    private var hover = false, pressed = false

    init(title: String, action: (() -> Void)? = nil) {
        self.title = title
        self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: 75, height: 23))
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true; needsDisplay = true
        while let ev = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = bounds.contains(convert(ev.locationInWindow, from: nil))
            if ev.type == .leftMouseUp {
                pressed = false; needsDisplay = true
                if inside { action?() }
                return
            }
            if pressed != inside { pressed = inside; needsDisplay = true }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // The default action is shown in inverse video; pressing any button inverts it.
        let lit = isEnabled && (isDefault != pressed)
        var ink = isEnabled ? Phos.amber : Phos.grayText
        if lit {
            let c = pressed || hover ? Phos.bright : Phos.amber
            if hover { Phos.glow(radius: 4) { Phos.fill(bounds, c) } } else { Phos.fill(bounds, c) }
            ink = Phos.void
        } else {
            Phos.fill(bounds, Phos.panelHi)
            Phos.frame(bounds, !isEnabled ? Phos.line : (hover ? Phos.amber : Phos.amberDim))
            if hover && isEnabled { ink = Phos.bright }
        }
        Phos.drawText(title.uppercased(), in: bounds, color: ink, font: Phos.bold(10), kern: 0.6)
    }
}

typealias XPButton = PhosButton

/// Scroll bar: dotted track, solid bar.
final class PhosScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { false }

    private var vertical: Bool { bounds.height > bounds.width }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        Phos.fill(bounds, Phos.void)
        Phos.line.setFill()
        if vertical {
            var y: CGFloat = 2
            while y < bounds.height { NSRect(x: bounds.midX.rounded(.down), y: y, width: 1, height: 1).fill(); y += 4 }
        } else {
            Phos.dots(fromX: 2, toX: bounds.width, y: bounds.midY.rounded(.down), Phos.line)
        }
    }

    override func drawKnob() {
        let k = rect(for: .knob)
        let r = vertical ? k.insetBy(dx: 5, dy: 2) : k.insetBy(dx: 2, dy: 5)
        guard r.width > 2, r.height > 2 else { return }
        Phos.fill(r, Phos.amberDim)
    }
}

/// The in-window menu strip. The item under the pointer is shown in inverse video.
final class MenuBarView: PhosView {
    static let height: CGFloat = 22
    private var items: [(title: String, menu: NSMenu, rect: NSRect)] = []
    private var hoverIndex: Int?
    private var openIndex: Int?
    private let font = Phos.bold(10)
    private let kern: CGFloat = 0.8

    func setMenus(_ menus: [NSMenu]) {
        var x: CGFloat = 8
        items = menus.map { m in
            let w = (Phos.textSize(m.title.uppercased(), font: font, kern: kern).width + 16).rounded()
            defer { x += w }
            return (m.title.uppercased(), m, NSRect(x: x, y: 3, width: w, height: MenuBarView.height - 7))
        }
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    private func index(at e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return items.firstIndex { $0.rect.insetBy(dx: 0, dy: -3).contains(p) }
    }

    override func mouseMoved(with event: NSEvent) {
        let i = index(at: event)
        if i != hoverIndex { hoverIndex = i; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) { hoverIndex = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard let i = index(at: event) else { return }
        openIndex = i
        needsDisplay = true
        display()
        let it = items[i]
        it.menu.popUp(positioning: nil, at: NSPoint(x: it.rect.minX, y: bounds.maxY + 1), in: self)
        openIndex = nil
        hoverIndex = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Phos.fill(NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), Phos.line)
        for (i, it) in items.enumerated() {
            var color = Phos.text
            if i == openIndex {
                Phos.glow(radius: 4) { Phos.fill(it.rect, Phos.bright) }
                color = Phos.void
            } else if i == hoverIndex {
                Phos.fill(it.rect, Phos.amber)
                color = Phos.void
            }
            Phos.drawText(it.title, in: it.rect, color: color, font: font, kern: kern)
        }
    }
}

/// Status strip: prompt-style help text plus boxed cursor position and size readouts.
final class StatusBarView: PhosView {
    static let height: CGFloat = 22
    var help = PaintState.defaultHelp { didSet { needsDisplay = true } }
    var coords = "" { didSet { needsDisplay = true } }
    var size = "" { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        background = Phos.void
        super.draw(dirtyRect)
        let b = bounds
        Phos.fill(NSRect(x: 0, y: 0, width: b.width, height: 1), Phos.line)
        let mono = Phos.mono(10)
        let ty = ((b.height - Phos.textSize("X", font: mono).height) / 2).rounded() + 1

        let cellW: CGFloat = 118
        let readouts = [("X,Y", coords), ("W×H", size)]
        let helpMax = b.width - CGFloat(readouts.count) * (cellW + 4) - 8

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: 1, width: max(0, helpMax), height: b.height - 1)).addClip()
        Phos.drawText(">", at: NSPoint(x: 8, y: ty), color: Phos.amber, font: Phos.bold(10))
        Phos.drawText(help, at: NSPoint(x: 20, y: ty), color: Phos.textDim, font: mono)
        NSGraphicsContext.restoreGraphicsState()

        var x = b.width - CGFloat(readouts.count) * (cellW + 4)
        for (name, value) in readouts {
            let r = NSRect(x: x, y: 4, width: cellW, height: b.height - 7)
            Phos.frame(r, Phos.line)
            // Label in an inverse-video cell, value beside it.
            let lw: CGFloat = 30
            Phos.fill(NSRect(x: r.minX, y: r.minY, width: lw, height: r.height), Phos.line)
            Phos.drawText(name, in: NSRect(x: r.minX, y: r.minY, width: lw, height: r.height), color: Phos.text, font: Phos.mono(9))
            Phos.drawText(value.isEmpty ? "---" : value, at: NSPoint(x: r.minX + lw + 6, y: ty), color: value.isEmpty ? Phos.grayText : Phos.bright, font: mono)
            x += cellW + 4
        }
    }
}
