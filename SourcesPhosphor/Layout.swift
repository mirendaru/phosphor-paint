import AppKit

/// Pixel ruler along one side of the workspace. It follows the canvas as it scrolls and zooms.
final class RulerView: PhosView {
    static let thickness: CGFloat = 16
    let horizontal: Bool
    weak var canvas: CanvasView?
    weak var clip: NSClipView?

    init(horizontal: Bool) {
        self.horizontal = horizontal
        super.init(frame: .zero)
        background = Phos.void
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let canvas, let clip else { return }
        let zoom = CGFloat(canvas.zoom)
        let cr = canvas.canvasRect
        let length = horizontal ? bounds.width : bounds.height
        let t = RulerView.thickness
        // Ruler position of canvas pixel 0, and how many pixels the canvas has along this axis.
        let origin = (horizontal ? cr.minX - clip.bounds.minX : cr.minY - clip.bounds.minY)
        let count = horizontal ? canvas.canvas.width : canvas.canvas.height

        // Smallest tick spacing that stays at least 5 pt apart on screen.
        let minor = [1, 2, 5, 10, 20, 50, 100].first { CGFloat($0) * zoom >= 5 } ?? 100
        let first = max(0, Int(floor(-origin / zoom)) / minor * minor)
        let font = Phos.mono(8)
        var px = first
        while px <= count {
            let pos = (origin + CGFloat(px) * zoom).rounded()
            if pos > length { break }
            let major = px % (minor * 10) == 0, mid = px % (minor * 5) == 0
            let len: CGFloat = major ? t - 1 : (mid ? 6 : 3)
            let c = major ? Phos.amberDim : Phos.line
            if horizontal {
                Phos.fill(NSRect(x: pos, y: t - len, width: 1, height: len), c)
                if major { Phos.drawText(String(px), at: NSPoint(x: pos + 3, y: 0), color: Phos.textDim, font: font) }
            } else {
                Phos.fill(NSRect(x: t - len, y: pos, width: len, height: 1), c)
                if major {
                    // Digits stacked downwards so they fit the narrow ruler.
                    for (i, ch) in String(px).enumerated() {
                        Phos.drawText(String(ch), at: NSPoint(x: 2, y: pos + 2 + CGFloat(i) * 8), color: Phos.textDim, font: font)
                    }
                }
            }
            px += minor
        }
        // Baseline: lit along the extent of the picture.
        let a = max(0, origin), b = min(length, origin + CGFloat(count) * zoom)
        if horizontal {
            Phos.fill(NSRect(x: 0, y: t - 1, width: length, height: 1), Phos.line)
            if b > a { Phos.fill(NSRect(x: a, y: t - 1, width: b - a, height: 1), Phos.amber) }
        } else {
            Phos.fill(NSRect(x: t - 1, y: 0, width: 1, height: length), Phos.line)
            if b > a { Phos.fill(NSRect(x: t - 1, y: a, width: 1, height: b - a), Phos.amber) }
        }
    }
}

/// Lays out menu strip, tool rail, rulers, workspace, colour box and status strip inside the frame.
final class MainContentView: PhosView {
    let menuBar = MenuBarView()
    let textBar: TextToolbarView
    let toolBox: ToolBoxView
    let scroll = NSScrollView()
    let colorBox: ColorBoxView
    let statusBar = StatusBarView()
    private let rulerH = RulerView(horizontal: true)
    private let rulerV = RulerView(horizontal: false)

    var showToolBox = true { didSet { needsLayout = true } }
    var showColorBox = true { didSet { needsLayout = true } }
    var showStatusBar = true { didSet { needsLayout = true } }
    var showTextBar = false { didSet { if showTextBar != oldValue { needsLayout = true } } }

    private let gutter: CGFloat = 6

    init(state: PaintState, canvas: CanvasView) {
        textBar = TextToolbarView(state: state)
        toolBox = ToolBoxView(state: state)
        colorBox = ColorBoxView(state: state)
        super.init(frame: .zero)
        background = Phos.void
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .legacy
        scroll.verticalScroller = PhosScroller()
        scroll.horizontalScroller = PhosScroller()
        scroll.backgroundColor = Phos.workspace
        scroll.drawsBackground = true
        scroll.borderType = .noBorder
        for v in [menuBar, textBar, toolBox, rulerH, rulerV, scroll, colorBox, statusBar] as [NSView] { addSubview(v) }

        // Rulers redraw whenever the picture scrolls, zooms or changes size.
        for r in [rulerH, rulerV] { r.canvas = canvas; r.clip = scroll.contentView }
        scroll.contentView.postsBoundsChangedNotifications = true
        canvas.postsFrameChangedNotifications = true
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(rulersChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        nc.addObserver(self, selector: #selector(rulersChanged), name: NSView.frameDidChangeNotification, object: canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func rulersChanged() {
        rulerH.needsDisplay = true
        rulerV.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let b = bounds
        menuBar.frame = NSRect(x: 0, y: 0, width: b.width, height: MenuBarView.height)
        var top = MenuBarView.height
        textBar.isHidden = !showTextBar
        if showTextBar {
            textBar.frame = NSRect(x: 0, y: top, width: b.width, height: TextToolbarView.height)
            top += TextToolbarView.height
        }
        var bottom = b.height
        statusBar.isHidden = !showStatusBar
        if showStatusBar {
            statusBar.frame = NSRect(x: 0, y: bottom - StatusBarView.height, width: b.width, height: StatusBarView.height)
            bottom -= StatusBarView.height
        }
        colorBox.isHidden = !showColorBox
        if showColorBox {
            colorBox.frame = NSRect(x: 0, y: bottom - ColorBoxView.height, width: b.width, height: ColorBoxView.height)
            bottom -= ColorBoxView.height
        }
        var left: CGFloat = 0
        toolBox.isHidden = !showToolBox
        if showToolBox {
            toolBox.frame = NSRect(x: 0, y: top, width: ToolBoxView.width, height: bottom - top)
            left = ToolBoxView.width
        }
        let t = RulerView.thickness
        let area = NSRect(x: left + gutter, y: top + gutter, width: b.width - left - 2 * gutter, height: bottom - top - 2 * gutter)
        scroll.frame = NSRect(x: area.minX + t, y: area.minY + t, width: area.width - t, height: area.height - t)
        rulerH.frame = NSRect(x: scroll.frame.minX, y: area.minY, width: scroll.frame.width, height: t)
        rulerV.frame = NSRect(x: area.minX, y: scroll.frame.minY, width: t, height: scroll.frame.height)
        rulersChanged()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Origin mark where the two rulers meet.
        let t = RulerView.thickness
        let o = NSRect(x: rulerV.frame.minX, y: rulerH.frame.minY, width: t, height: t)
        Phos.fill(NSRect(x: o.midX - 3, y: o.midY, width: 7, height: 1), Phos.amberDim)
        Phos.fill(NSRect(x: o.midX, y: o.midY - 3, width: 1, height: 7), Phos.amberDim)
    }
}
