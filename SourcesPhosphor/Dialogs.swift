import AppKit

final class DialogWindow: XPWindow {
    var onReturn: (() -> Void)?
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?() } else { super.keyDown(with: event) }
    }
}

/// Hairline group box with the title set into its top edge.
final class GroupBox: PhosView {
    let title: String
    init(title: String, frame: NSRect) {
        self.title = title
        super.init(frame: frame)
        background = nil
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = NSRect(x: 0, y: 6, width: bounds.width, height: bounds.height - 6)
        Phos.frame(r, Phos.line)
        let f = Phos.mono(9)
        let t = title.uppercased()
        let s = Phos.textSize(t, font: f, kern: 1)
        Phos.fill(NSRect(x: 8, y: 0, width: s.width + 8, height: s.height), Phos.panel)
        Phos.drawText(t, at: NSPoint(x: 12, y: 0), color: Phos.amber, font: f, kern: 1)
    }
}

/// Small modal dialog with the instrument frame.
final class XPDialog {
    let window: DialogWindow
    let body: PhosView
    private var code = 0
    private var buttons: [PhosButton] = []
    var validate: (() -> Bool)?

    init(title: String, size: NSSize) {
        body = PhosView(frame: NSRect(origin: .zero, size: size))
        let frameSize = NSSize(width: size.width + FrameView.extra.width, height: size.height + FrameView.extra.height)
        window = DialogWindow(contentRect: NSRect(origin: .zero, size: frameSize), resizable: false)
        let fv = FrameView(title: title, client: body, isDialog: true, resizable: false)
        fv.frame = NSRect(origin: .zero, size: frameSize)
        window.contentView = fv
        fv.titleBar.onClose = { [weak self] in self?.finish(0) }
        window.onCancel = { [weak self] in self?.finish(0) }
    }

    /// Buttons are laid out right-to-left along the bottom; `codes` are returned from `run()`.
    @discardableResult
    func addButtons(_ specs: [(String, Int)], defaultCode: Int, vertical: Bool = false) -> [PhosButton] {
        var x = body.bounds.width - 10 - 75
        var y: CGFloat = 12
        for (title, c) in specs.reversed() {
            let b = PhosButton(title: title) { [weak self] in self?.finish(c) }
            b.isDefault = c == defaultCode
            if vertical {
                b.frame = NSRect(x: body.bounds.width - 10 - 75, y: y, width: 75, height: 23)
            } else {
                b.frame = NSRect(x: x, y: body.bounds.height - 10 - 23, width: 75, height: 23)
                x -= 81
            }
            body.addSubview(b)
            buttons.append(b)
        }
        if vertical {
            for (i, b) in buttons.reversed().enumerated() { b.frame.origin.y = y + CGFloat(i) * 29 }
            y += 0
        }
        window.onReturn = { [weak self] in self?.finish(defaultCode) }
        return buttons
    }

    private func finish(_ c: Int) {
        if c != 0, let v = validate, !v() { return }
        code = c
        NSApp.stopModal()
    }

    func run(over parent: NSWindow?) -> Int {
        if let p = parent {
            let f = window.frame
            window.setFrameOrigin(NSPoint(x: p.frame.midX - f.width / 2, y: p.frame.midY - f.height / 2 + 40))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: window)
        window.orderOut(nil)
        return code
    }

    // MARK: Control helpers

    @discardableResult
    func label(_ s: String, _ r: NSRect, in v: NSView? = nil) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = Phos.mono(10)
        l.textColor = Phos.text
        l.frame = r
        (v ?? body).addSubview(l)
        return l
    }

    func field(_ value: String, _ r: NSRect, in v: NSView? = nil) -> NSTextField {
        let f = NSTextField(string: value)
        f.frame = r
        f.font = Phos.mono(11)
        f.isBezeled = false
        f.isBordered = true
        f.drawsBackground = true
        f.backgroundColor = Phos.void
        f.textColor = Phos.bright
        f.target = self
        f.action = #selector(fieldReturn)
        (v ?? body).addSubview(f)
        return f
    }

    @objc private func fieldReturn() { window.onReturn?() }

    func radio(_ s: String, _ r: NSRect, in v: NSView? = nil, on: Bool = false) -> NSButton {
        let b = NSButton(radioButtonWithTitle: s, target: self, action: #selector(radioClicked(_:)))
        b.font = Phos.mono(10)
        b.controlSize = .small
        b.frame = r
        b.state = on ? .on : .off
        (v ?? body).addSubview(b)
        return b
    }

    @objc private func radioClicked(_ sender: NSButton) {
        // Radios sharing a superview and action form a group automatically.
    }

    func group(_ title: String, _ r: NSRect) -> GroupBox {
        let g = GroupBox(title: title, frame: r)
        body.addSubview(g)
        return g
    }

    // MARK: Icons

    /// Warning: an exclamation mark in an inverse-video block.
    static func warningIcon() -> NSImageView {
        let img = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { r in
            let box = r.insetBy(dx: 4, dy: 4)
            Phos.glow(radius: 4) { Phos.fill(box, Phos.amber) }
            Phos.fill(NSRect(x: 14.5, y: 9, width: 3, height: 9), Phos.void)
            Phos.fill(NSRect(x: 14.5, y: 20, width: 3, height: 3), Phos.void)
            return true
        }
        return NSImageView(image: img)
    }

    /// Information: an "i" in an outlined block.
    static func infoIcon() -> NSImageView {
        let img = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { r in
            let box = r.insetBy(dx: 4, dy: 4)
            Phos.frame(box, Phos.amber)
            Phos.corners(box.insetBy(dx: -3, dy: -3), Phos.amberDim, len: 5)
            Phos.fill(NSRect(x: 14.5, y: 9, width: 3, height: 3), Phos.amber)
            Phos.fill(NSRect(x: 14.5, y: 14, width: 3, height: 9), Phos.amber)
            return true
        }
        return NSImageView(image: img)
    }
}

enum Dialogs {
    /// Returns 1 = Yes, 2 = No, 0 = Cancel.
    static func confirmSave(name: String, over w: NSWindow?) -> Int {
        let d = XPDialog(title: "Paint", size: NSSize(width: 290, height: 100))
        let icon = XPDialog.warningIcon()
        icon.frame = NSRect(x: 14, y: 14, width: 32, height: 32)
        d.body.addSubview(icon)
        d.label("Save changes to \(name)?", NSRect(x: 60, y: 22, width: 220, height: 20))
        d.addButtons([("Yes", 1), ("No", 2), ("Cancel", 0)], defaultCode: 1)
        return d.run(over: w)
    }

    static func message(_ text: String, title: String = "Paint", info: Bool = false, over w: NSWindow?) {
        let size = XP.textSize(text)
        let lines = CGFloat(text.components(separatedBy: "\n").count)
        let width = min(420, max(240, size.width + 90))
        let d = XPDialog(title: title, size: NSSize(width: width, height: max(100, lines * 15 + 70)))
        let icon = info ? XPDialog.infoIcon() : XPDialog.warningIcon()
        icon.frame = NSRect(x: 14, y: 14, width: 32, height: 32)
        d.body.addSubview(icon)
        d.label(text, NSRect(x: 60, y: 16, width: width - 70, height: lines * 15 + 10))
        let b = PhosButton(title: "OK")
        b.isDefault = true
        b.frame = NSRect(x: (width - 75) / 2, y: d.body.bounds.height - 33, width: 75, height: 23)
        d.body.addSubview(b)
        b.action = { NSApp.stopModal() }
        d.window.onReturn = { NSApp.stopModal() }
        _ = d.run(over: w)
    }

    static func attributes(width: Int, height: Int, over w: NSWindow?) -> (Int, Int)? {
        let d = XPDialog(title: "Attributes", size: NSSize(width: 300, height: 150))
        d.label("File last saved:\tNot Available", NSRect(x: 12, y: 12, width: 190, height: 16))
        d.label("Size on disk:\tNot Available", NSRect(x: 12, y: 30, width: 190, height: 16))
        d.label("Width:", NSRect(x: 12, y: 64, width: 40, height: 16))
        let wf = d.field(String(width), NSRect(x: 52, y: 61, width: 50, height: 20))
        d.label("Height:", NSRect(x: 112, y: 64, width: 42, height: 16))
        let hf = d.field(String(height), NSRect(x: 156, y: 61, width: 50, height: 20))
        let g = d.group("Units", NSRect(x: 12, y: 90, width: 194, height: 48))
        _ = d.radio("Pixels", NSRect(x: 10, y: 20, width: 80, height: 18), in: g, on: true)
        let ok = d.addButtons([("OK", 1), ("Cancel", 0), ("Default", 2)], defaultCode: 1, vertical: true)
        _ = ok
        d.validate = {
            guard let a = Int(wf.stringValue), let b = Int(hf.stringValue), a > 0, b > 0, a <= 8192, b <= 8192 else {
                NSSound.beep(); return false
            }
            return true
        }
        let r = d.run(over: w)
        if r == 2 { return (640, 480) }
        guard r == 1, let a = Int(wf.stringValue), let b = Int(hf.stringValue) else { return nil }
        return (a, b)
    }

    enum FlipRotate { case flipH, flipV, rot90, rot180, rot270 }

    static func flipRotate(over w: NSWindow?) -> FlipRotate? {
        let d = XPDialog(title: "Flip and Rotate", size: NSSize(width: 300, height: 150))
        let g = d.group("Flip or rotate", NSRect(x: 10, y: 8, width: 190, height: 132))
        let fh = d.radio("Flip horizontal", NSRect(x: 12, y: 22, width: 160, height: 18), in: g, on: true)
        let fv = d.radio("Flip vertical", NSRect(x: 12, y: 44, width: 160, height: 18), in: g)
        let ro = d.radio("Rotate by angle", NSRect(x: 12, y: 66, width: 160, height: 18), in: g)
        let box = XPView(frame: NSRect(x: 30, y: 86, width: 150, height: 44))
        box.background = nil
        g.addSubview(box)
        let r90 = d.radio("90°", NSRect(x: 0, y: 0, width: 60, height: 14), in: box, on: true)
        let r180 = d.radio("180°", NSRect(x: 0, y: 14, width: 60, height: 14), in: box)
        let r270 = d.radio("270°", NSRect(x: 0, y: 28, width: 60, height: 14), in: box)
        d.addButtons([("OK", 1), ("Cancel", 0)], defaultCode: 1, vertical: true)
        guard d.run(over: w) == 1 else { return nil }
        if fh.state == .on { return .flipH }
        if fv.state == .on { return .flipV }
        if ro.state == .on {
            if r180.state == .on { return .rot180 }
            if r270.state == .on { return .rot270 }
            _ = r90
            return .rot90
        }
        return nil
    }

    static func stretchSkew(over w: NSWindow?) -> (h: Int, v: Int, sh: Int, sv: Int)? {
        let d = XPDialog(title: "Stretch and Skew", size: NSSize(width: 330, height: 200))
        let g1 = d.group("Stretch", NSRect(x: 10, y: 8, width: 220, height: 82))
        d.label("Horizontal:", NSRect(x: 14, y: 26, width: 80, height: 16), in: g1)
        let h = d.field("100", NSRect(x: 100, y: 23, width: 50, height: 20), in: g1)
        d.label("%", NSRect(x: 156, y: 26, width: 20, height: 16), in: g1)
        d.label("Vertical:", NSRect(x: 14, y: 52, width: 80, height: 16), in: g1)
        let v = d.field("100", NSRect(x: 100, y: 49, width: 50, height: 20), in: g1)
        d.label("%", NSRect(x: 156, y: 52, width: 20, height: 16), in: g1)
        let g2 = d.group("Skew", NSRect(x: 10, y: 100, width: 220, height: 82))
        d.label("Horizontal:", NSRect(x: 14, y: 26, width: 80, height: 16), in: g2)
        let sh = d.field("0", NSRect(x: 100, y: 23, width: 50, height: 20), in: g2)
        d.label("Degrees", NSRect(x: 156, y: 26, width: 60, height: 16), in: g2)
        d.label("Vertical:", NSRect(x: 14, y: 52, width: 80, height: 16), in: g2)
        let sv = d.field("0", NSRect(x: 100, y: 49, width: 50, height: 20), in: g2)
        d.label("Degrees", NSRect(x: 156, y: 52, width: 60, height: 16), in: g2)
        d.addButtons([("OK", 1), ("Cancel", 0)], defaultCode: 1, vertical: true)
        d.validate = {
            guard let a = Int(h.stringValue), let b = Int(v.stringValue), (1...500).contains(a), (1...500).contains(b),
                  let c = Int(sh.stringValue), let e = Int(sv.stringValue), (-89...89).contains(c), (-89...89).contains(e) else {
                NSSound.beep(); return false
            }
            return true
        }
        guard d.run(over: w) == 1 else { return nil }
        return (Int(h.stringValue)!, Int(v.stringValue)!, Int(sh.stringValue)!, Int(sv.stringValue)!)
    }

    static func customZoom(current: Int, over w: NSWindow?) -> Int? {
        let d = XPDialog(title: "Custom Zoom", size: NSSize(width: 290, height: 130))
        d.label("Current zoom:   \(current * 100)%", NSRect(x: 12, y: 12, width: 180, height: 16))
        let g = d.group("Zoom to", NSRect(x: 10, y: 36, width: 184, height: 84))
        let levels = [1, 2, 4, 6, 8]
        var radios: [NSButton] = []
        for (i, z) in levels.enumerated() {
            let x: CGFloat = i < 3 ? 12 : 100
            let y: CGFloat = 20 + CGFloat(i % 3) * 20
            radios.append(d.radio("\(z * 100)%", NSRect(x: x, y: y, width: 70, height: 18), in: g, on: z == current))
        }
        d.addButtons([("OK", 1), ("Cancel", 0)], defaultCode: 1, vertical: true)
        guard d.run(over: w) == 1 else { return nil }
        return radios.firstIndex { $0.state == .on }.map { levels[$0] }
    }

    static func about(over w: NSWindow?) {
        let d = XPDialog(title: "About Paint", size: NSSize(width: 380, height: 190))
        let banner = PhosView(frame: NSRect(x: 0, y: 0, width: 380, height: 56))
        banner.background = Phos.void
        d.body.addSubview(banner)
        let iconView = NSImageView(image: PhosIcons.image(Icons.appArt, scale: 2))
        iconView.frame = NSRect(x: 14, y: 12, width: 32, height: 32)
        banner.addSubview(iconView)
        let t = NSTextField(labelWithString: "PHOSPHOR PAINT")
        t.font = Phos.bold(18)
        t.textColor = Phos.amber
        t.frame = NSRect(x: 56, y: 17, width: 300, height: 26)
        banner.addSubview(t)
        let rule = PhosView(frame: NSRect(x: 0, y: 55, width: 380, height: 1))
        rule.background = Phos.line
        d.body.addSubview(rule)
        d.label("The same pixel-exact paint engine as Paint, behind an amber phosphor display.\nVersion 5.1 (sort of)\n\nBuilt with Swift and AppKit.  16 tools, free-form selections,\ncurves, polygons and text.",
                NSRect(x: 56, y: 68, width: 310, height: 80))
        let b = PhosButton(title: "OK")
        b.isDefault = true
        b.frame = NSRect(x: 380 - 85, y: 190 - 33, width: 75, height: 23)
        b.action = { NSApp.stopModal() }
        d.body.addSubview(b)
        d.window.onReturn = { NSApp.stopModal() }
        _ = d.run(over: w)
    }
}
