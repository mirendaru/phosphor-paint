import AppKit

/// A rectangular or free-form selection, optionally "lifted" off the canvas as a floating block.
final class Selection {
    var rect: IRect
    var mask: [Bool]?
    var outline: [IPoint]?       // free-form outline relative to rect origin
    var block: PixelBlock?       // non-nil once floating

    init(rect: IRect, mask: [Bool]? = nil, outline: [IPoint]? = nil) {
        self.rect = rect; self.mask = mask; self.outline = outline
    }

    var isFloating: Bool { block != nil }
}

final class CanvasView: NSView, NSTextViewDelegate {
    let doc: PaintDocument
    let state: PaintState
    var canvas: PixelCanvas { doc.canvas }

    var zoom: Int = 1 { didSet { if zoom != oldValue { updateSize(); textZoomChanged() } } }
    var showGrid = false { didSet { needsDisplay = true } }
    let margin: CGFloat = 3

    var onCursor: ((IPoint?) -> Void)?
    var onSize: ((IPoint?) -> Void)?
    var onCanvasChanged: (() -> Void)?

    // Interaction state
    private var button = 0
    private var startPoint = IPoint(x: 0, y: 0)
    private var lastPoint = IPoint(x: 0, y: 0)
    private var base: PixelCanvas.Snapshot?
    private var active = false

    private(set) var selection: Selection?
    private var selectingFree: [IPoint] = []
    private var selectingRect: IRect?
    private enum SelDrag { case none, move(dx: Int, dy: Int), resize(handle: Int, orig: IRect) }
    private var selDrag: SelDrag = .none

    private var curveStage = 0
    private var curvePts: [IPoint] = []      // p0, p3, c1, c2
    private var polygon: [IPoint] = []
    private var airTimer: Timer?

    private var resizeHandle: Int? = nil     // 0 right, 1 bottom, 2 corner
    private var resizeSize: IPoint?

    private var textView: NSTextView?
    private var textRect: IRect?
    private var textDragRect: IRect?

    init(doc: PaintDocument, state: PaintState) {
        self.doc = doc
        self.state = state
        super.init(frame: .zero)
        updateSize()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var canvasRect: NSRect {
        NSRect(x: margin, y: margin, width: CGFloat(canvas.width * zoom), height: CGFloat(canvas.height * zoom))
    }

    func updateSize() {
        let r = canvasRect
        setFrameSize(NSSize(width: r.maxX + 12, height: r.maxY + 12))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// Drops all transient interaction state without touching the pixels (used around undo/redo/open).
    func resetInteraction() {
        airTimer?.invalidate(); airTimer = nil
        polygon = []; curveStage = 0; curvePts = []; base = nil
        active = false
        selection = nil
        selectingFree = []; selectingRect = nil; textDragRect = nil
        resizeHandle = nil; resizeSize = nil
        textView?.removeFromSuperview(); textView = nil; textRect = nil
        state.textEditing = false
        onSize?(nil)
    }

    func canvasDidChangeExternally() {
        updateSize()
        onCanvasChanged?()
    }

    // MARK: Geometry

    private func toCanvas(_ p: NSPoint) -> IPoint {
        IPoint(x: Int(floor((p.x - margin) / CGFloat(zoom))), y: Int(floor((p.y - margin) / CGFloat(zoom))))
    }

    private func toView(_ r: IRect) -> NSRect {
        NSRect(x: margin + CGFloat(r.x * zoom), y: margin + CGFloat(r.y * zoom), width: CGFloat(r.w * zoom), height: CGFloat(r.h * zoom))
    }

    private func viewPoint(_ p: IPoint) -> NSPoint {
        NSPoint(x: margin + (CGFloat(p.x) + 0.5) * CGFloat(zoom), y: margin + (CGFloat(p.y) + 0.5) * CGFloat(zoom))
    }

    private func handleRects(for r: NSRect, size: CGFloat = 3) -> [NSRect] {
        let xs = [r.minX - size, r.midX - size / 2, r.maxX]
        let ys = [r.minY - size, r.midY - size / 2, r.maxY]
        // Order: TL, T, TR, L, R, BL, B, BR
        return [(0, 0), (1, 0), (2, 0), (0, 1), (2, 1), (0, 2), (1, 2), (2, 2)].map {
            NSRect(x: xs[$0.0], y: ys[$0.1], width: size, height: size)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current else { return }
        g.shouldAntialias = false
        g.imageInterpolation = .none
        XP.workspace.setFill(); bounds.fill()

        let cr = canvasRect
        if let img = canvas.image() {
            let ctx = g.cgContext
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: cr.minX, y: cr.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(origin: .zero, size: cr.size))
            ctx.restoreGState()
        }

        if showGrid && zoom >= 4 {
            NSColor(white: 0.5, alpha: 1).setFill()
            for x in 1..<canvas.width { NSRect(x: cr.minX + CGFloat(x * zoom), y: cr.minY, width: 1, height: cr.height).fill() }
            for y in 1..<canvas.height { NSRect(x: cr.minX, y: cr.minY + CGFloat(y * zoom), width: cr.width, height: 1).fill() }
        }

        // Floating selection
        if let sel = selection, let block = sel.block,
           let img = block.cgImage(transparentColor: state.transparentSelection ? state.secondary : nil) {
            let r = toView(sel.rect)
            let ctx = g.cgContext
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.clip(to: cr)
            ctx.translateBy(x: r.minX, y: r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
            ctx.restoreGState()
        }

        // Selection marquees
        if let r = selectingRect { drawMarquee(toView(r), handles: false) }
        if !selectingFree.isEmpty { drawFreePath(selectingFree.map(viewPoint)) }
        if let sel = selection {
            let vr = toView(sel.rect)
            if let outline = sel.outline, !sel.isFloating {
                drawFreePath(outline.map { viewPoint(IPoint(x: $0.x + sel.rect.x, y: $0.y + sel.rect.y)) } + [viewPoint(IPoint(x: outline[0].x + sel.rect.x, y: outline[0].y + sel.rect.y))])
            }
            drawMarquee(vr, handles: sel.outline == nil)
        }
        if let r = textDragRect { drawMarquee(toView(r), handles: false) }
        if let r = textRect, textView != nil { drawMarquee(toView(r).insetBy(dx: -1, dy: -1), handles: true) }

        // Canvas resize handles: filled ones are active.
        for (i, h) in handleRects(for: cr).enumerated() {
            let activeHandle = i == 4 || i == 6 || i == 7
            if activeHandle {
                XP.selection.setFill(); h.fill()
            } else {
                NSColor.white.setFill(); h.fill()
                XP.selection.setFill(); h.frame(withWidth: 1)
            }
        }
        if let s = resizeSize {
            drawMarquee(NSRect(x: cr.minX, y: cr.minY, width: CGFloat(s.x * zoom), height: CGFloat(s.y * zoom)), handles: false)
        }
    }

    private func drawMarquee(_ r: NSRect, handles: Bool) {
        let path = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
        path.lineWidth = 1
        NSColor.white.setStroke(); path.stroke()
        path.setLineDash([4, 4], count: 2, phase: 0)
        XP.selection.setStroke(); path.stroke()
        if handles {
            XP.selection.setFill()
            for h in handleRects(for: r) { h.fill() }
        }
    }

    private func drawFreePath(_ pts: [NSPoint]) {
        guard pts.count > 1 else { return }
        let p = NSBezierPath()
        p.move(to: pts[0])
        pts.dropFirst().forEach { p.line(to: $0) }
        p.lineWidth = 1
        NSColor.white.setStroke(); p.stroke()
        p.setLineDash([3, 3], count: 2, phase: 0)
        NSColor.black.setStroke(); p.stroke()
    }

    // MARK: Cursors

    override func resetCursorRects() {
        let cr = canvasRect
        addCursorRect(visibleRect.intersection(cr.insetBy(dx: -1, dy: -1)), cursor: toolCursor())
        let hr = handleRects(for: cr, size: 5)
        addCursorRect(hr[4].offsetBy(dx: -1, dy: -1), cursor: NSCursor.frameResize(position: .right, directions: .all))
        addCursorRect(hr[6].offsetBy(dx: -1, dy: -1), cursor: NSCursor.frameResize(position: .bottom, directions: .all))
        addCursorRect(hr[7].offsetBy(dx: -1, dy: -1), cursor: NSCursor.frameResize(position: .bottomRight, directions: .all))
    }

    private func toolCursor() -> NSCursor {
        switch state.tool {
        case .pencil: return Icons.pencilCursor
        case .fill: return Icons.fillCursor
        case .picker: return Icons.pickerCursor
        case .magnifier: return Icons.magnifierCursor
        case .airbrush: return Icons.airbrushCursor
        case .eraser: return Icons.eraserCursor(size: state.eraserSize * zoom)
        case .text: return NSCursor.iBeam
        default: return NSCursor.crosshair
        }
    }

    func toolChanged() {
        commitText()
        commitSelection()
        cancelInProgress()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = toCanvas(convert(event.locationInWindow, from: nil))
        onCursor?(canvas.bounds.contains(p) ? p : nil)
        if state.tool == .polygon && polygon.count > 0 && !active {
            // nothing: XP only updates polygon on drag
        }
    }

    override func mouseExited(with event: NSEvent) { onCursor?(nil) }

    override func mouseDown(with event: NSEvent) { down(event, button: 0) }
    override func rightMouseDown(with event: NSEvent) { down(event, button: 1) }
    override func mouseDragged(with event: NSEvent) { drag(event) }
    override func rightMouseDragged(with event: NSEvent) { drag(event) }
    override func mouseUp(with event: NSEvent) { up(event) }
    override func rightMouseUp(with event: NSEvent) { up(event) }

    private var fg: Pixel { button == 0 ? state.primary : state.secondary }
    private var bg: Pixel { button == 0 ? state.secondary : state.primary }

    private func down(_ event: NSEvent, button b: Int) {
        window?.makeFirstResponder(self)
        let vp = convert(event.locationInWindow, from: nil)
        let p = toCanvas(vp)

        // Canvas resize handles
        let hr = handleRects(for: canvasRect, size: 5)
        for (i, idx) in [4, 6, 7].enumerated() where hr[idx].insetBy(dx: -2, dy: -2).contains(vp) {
            commitText(); commitSelection(); cancelInProgress()
            resizeHandle = i
            resizeSize = IPoint(x: canvas.width, y: canvas.height)
            active = true
            return
        }

        if active && b != button {
            // Pressing the other button while drawing cancels the operation, like XP.
            cancelInProgress()
            needsDisplay = true
            return
        }
        button = b
        startPoint = p
        lastPoint = p
        active = true

        switch state.tool {
        case .select, .freeSelect:
            selectionDown(p, event: event)
        case .eraser:
            doc.pushUndo()
            erase(at: p, from: p)
        case .fill:
            doc.pushUndo()
            canvas.floodFill(p.x, p.y, fg)
        case .picker:
            pick(p)
        case .magnifier:
            if zoom == 1 { setZoom(state.magnifierLevel, centeredOn: p) } else { setZoom(1, centeredOn: p) }
            active = false
        case .pencil:
            doc.pushUndo()
            canvas.set(p.x, p.y, fg)
        case .brush:
            doc.pushUndo()
            brush(from: p, to: p)
        case .airbrush:
            doc.pushUndo()
            spray()
            airTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.spray() }
        case .text:
            if textView != nil { commitText() }
            textDragRect = IRect.spanning(p, p)
        case .line, .rect, .ellipse, .roundRect:
            doc.pushUndo()
            base = canvas.snapshot()
            drawPreview(to: p, shift: event.modifierFlags.contains(.shift))
        case .curve:
            if curveStage == 0 {
                doc.pushUndo()
                base = canvas.snapshot()
                curvePts = [p, p]
            } else if curveStage == 1 {
                curvePts = [curvePts[0], curvePts[1], p, p]
            } else {
                curvePts[3] = p
            }
            drawCurve()
        case .polygon:
            if polygon.isEmpty {
                doc.pushUndo()
                base = canvas.snapshot()
                polygon = [p, p]
            } else if event.clickCount >= 2 {
                finishPolygon()
                active = false
                return
            } else {
                polygon.append(p)
            }
            drawPolygon(closed: false)
        }
        changedDisplay()
    }

    private func drag(_ event: NSEvent) {
        guard active else { return }
        let vp = convert(event.locationInWindow, from: nil)
        var p = toCanvas(vp)

        if let h = resizeHandle {
            let s = IPoint(x: max(1, Int(((vp.x - margin) / CGFloat(zoom)).rounded())), y: max(1, Int(((vp.y - margin) / CGFloat(zoom)).rounded())))
            resizeSize = IPoint(x: h == 1 ? canvas.width : s.x, y: h == 0 ? canvas.height : s.y)
            onSize?(resizeSize)
            needsDisplay = true
            return
        }

        onCursor?(canvas.bounds.contains(p) ? p : nil)
        let shift = event.modifierFlags.contains(.shift)

        switch state.tool {
        case .select, .freeSelect:
            selectionDrag(p)
        case .eraser:
            erase(at: p, from: lastPoint)
        case .pencil:
            if shift { p = constrain(startPoint, p) }
            canvas.line(lastPoint, p, width: 1, fg)
        case .brush:
            brush(from: lastPoint, to: p)
        case .airbrush:
            break
        case .picker:
            pick(p)
        case .text:
            textDragRect = IRect.spanning(startPoint, p)
            onSize?(IPoint(x: textDragRect!.w, y: textDragRect!.h))
        case .line, .rect, .ellipse, .roundRect:
            drawPreview(to: p, shift: shift)
        case .curve:
            if curveStage == 0 { curvePts[1] = shift ? constrain(curvePts[0], p) : p }
            else if curveStage == 1 { curvePts[2] = p; curvePts[3] = p }
            else { curvePts[3] = p }
            drawCurve()
        case .polygon:
            polygon[polygon.count - 1] = shift ? constrain(polygon[polygon.count - 2], p) : p
            drawPolygon(closed: false)
        default:
            break
        }
        lastPoint = p
        changedDisplay()
    }

    private func up(_ event: NSEvent) {
        guard active else { return }
        active = false
        let p = toCanvas(convert(event.locationInWindow, from: nil))

        if let h = resizeHandle, let s = resizeSize {
            _ = h
            resizeHandle = nil
            resizeSize = nil
            if s.x != canvas.width || s.y != canvas.height {
                doc.pushUndo()
                canvas.resize(width: s.x, height: s.y, fill: state.secondary)
                updateSize()
            }
            onSize?(nil)
            changedDisplay()
            return
        }

        switch state.tool {
        case .select, .freeSelect:
            selectionUp(p)
        case .airbrush:
            airTimer?.invalidate(); airTimer = nil
        case .picker:
            state.tool = state.previousTool
        case .text:
            if let r = textDragRect { beginText(in: r) }
            textDragRect = nil
        case .line, .rect, .ellipse, .roundRect:
            base = nil
            onSize?(nil)
        case .curve:
            curveStage += 1
            if curveStage > 2 { finishCurve() }
        case .polygon:
            // Close when the last point lands on the first one.
            if polygon.count > 2, abs(p.x - polygon[0].x) <= 2, abs(p.y - polygon[0].y) <= 2 {
                polygon.removeLast()
                finishPolygon()
            }
        default:
            break
        }
        changedDisplay()
    }

    private func changedDisplay() {
        needsDisplay = true
        onCanvasChanged?()
    }

    private func constrain(_ a: IPoint, _ b: IPoint) -> IPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let adx = abs(dx), ady = abs(dy)
        if adx > 2 * ady { return IPoint(x: b.x, y: a.y) }
        if ady > 2 * adx { return IPoint(x: a.x, y: b.y) }
        let d = max(adx, ady)
        return IPoint(x: a.x + (dx < 0 ? -d : d), y: a.y + (dy < 0 ? -d : d))
    }

    // MARK: Tools

    private func pick(_ p: IPoint) {
        guard let c = canvas.get(p.x, p.y) else { return }
        if button == 0 { state.primary = c } else { state.secondary = c }
    }

    private func erase(at p: IPoint, from a: IPoint) {
        let s = state.eraserSize
        if button == 0 {
            canvas.line(a, p, width: s, state.secondary)
        } else {
            // Colour eraser: only replaces the foreground colour.
            let o = s / 2
            PixelCanvas.bresenham(a, p) { x, y in
                for yy in (y - o)..<(y - o + s) {
                    for xx in (x - o)..<(x - o + s) where canvas.get(xx, yy) == state.primary {
                        canvas.set(xx, yy, state.secondary)
                    }
                }
            }
        }
    }

    private func brush(from a: IPoint, to b: IPoint) {
        let size = state.brushPixelSize
        let c = fg
        PixelCanvas.bresenham(a, b) { x, y in
            switch state.brushShape {
            case .circle: canvas.stampCircle(x, y, diameter: size, c)
            case .square: canvas.stampSquare(x, y, size: size, c)
            case .slash:
                for i in 0..<size { canvas.set(x - size / 2 + i, y + size / 2 - i, c) }
            case .backslash:
                for i in 0..<size { canvas.set(x - size / 2 + i, y - size / 2 + i, c) }
            }
        }
    }

    private func spray() {
        let r = state.airbrushRadius
        let c = fg
        for _ in 0..<(r * 2) {
            let dx = Int.random(in: -r...r), dy = Int.random(in: -r...r)
            if dx * dx + dy * dy <= r * r { canvas.set(lastPoint.x + dx, lastPoint.y + dy, c) }
        }
        needsDisplay = true
    }

    private func drawPreview(to b: IPoint, shift: Bool) {
        guard let base else { return }
        canvas.restore(base)
        let a = startPoint
        var e = b
        if shift {
            if state.tool == .line { e = constrain(a, b) }
            else {
                let d = max(abs(b.x - a.x), abs(b.y - a.y))
                e = IPoint(x: a.x + (b.x < a.x ? -d : d), y: a.y + (b.y < a.y ? -d : d))
            }
        }
        if state.tool == .line {
            canvas.line(a, e, width: state.lineWidth, fg)
        } else {
            drawShape(state.tool, IRect.spanning(a, e))
        }
        let r = IRect.spanning(a, e)
        onSize?(IPoint(x: state.tool == .line ? e.x - a.x : r.w, y: state.tool == .line ? e.y - a.y : r.h))
    }

    private func drawShape(_ tool: Tool, _ r: IRect) {
        let w = state.lineWidth
        let outline: Pixel = fg
        let inner: Pixel = state.fillStyle == .fillOnly ? fg : bg
        let doFill = state.fillStyle != .outline
        let doOutline = state.fillStyle != .fillOnly

        func path(_ r: CGRect) -> CGPath {
            switch tool {
            case .ellipse: return CGPath(ellipseIn: r, transform: nil)
            case .roundRect:
                let rad = min(8, r.width / 2, r.height / 2)
                return CGPath(roundedRect: r, cornerWidth: max(0, rad), cornerHeight: max(0, rad), transform: nil)
            default: return CGPath(rect: r, transform: nil)
            }
        }

        let outer = r.cgRect
        let innerRect = outer.insetBy(dx: CGFloat(doOutline ? w : 0), dy: CGFloat(doOutline ? w : 0))
        if doFill && innerRect.width > 0 && innerRect.height > 0 {
            if tool == .rect { canvas.fillRect(IRect(x: Int(innerRect.minX), y: Int(innerRect.minY), w: Int(innerRect.width), h: Int(innerRect.height)), inner) }
            else { canvas.fillPath(path(innerRect), inner) }
        }
        if doOutline {
            if tool == .rect {
                if r.w <= 2 * w || r.h <= 2 * w { canvas.fillRect(r, outline); return }
                canvas.fillRect(IRect(x: r.x, y: r.y, w: r.w, h: w), outline)
                canvas.fillRect(IRect(x: r.x, y: r.maxY - w, w: r.w, h: w), outline)
                canvas.fillRect(IRect(x: r.x, y: r.y, w: w, h: r.h), outline)
                canvas.fillRect(IRect(x: r.maxX - w, y: r.y, w: w, h: r.h), outline)
            } else {
                let ring = CGMutablePath()
                ring.addPath(path(outer))
                if innerRect.width > 0 && innerRect.height > 0 { ring.addPath(path(innerRect)) }
                canvas.fillPath(ring, outline, evenOdd: true)
                if r.w <= 2 || r.h <= 2 { canvas.fillRect(r, outline) }
            }
        }
    }

    private func bezierPoints() -> [IPoint] {
        let p0 = curvePts[0], p3 = curvePts[1]
        let c1 = curvePts.count > 2 ? curvePts[2] : p0
        let c2 = curvePts.count > 3 ? curvePts[3] : p3
        let n = 64
        return (0...n).map { i in
            let t = Double(i) / Double(n), u = 1 - t
            let x = u * u * u * Double(p0.x) + 3 * u * u * t * Double(c1.x) + 3 * u * t * t * Double(c2.x) + t * t * t * Double(p3.x)
            let y = u * u * u * Double(p0.y) + 3 * u * u * t * Double(c1.y) + 3 * u * t * t * Double(c2.y) + t * t * t * Double(p3.y)
            return IPoint(x: Int(x.rounded()), y: Int(y.rounded()))
        }
    }

    private func drawCurve() {
        guard let base else { return }
        canvas.restore(base)
        let pts = bezierPoints()
        for i in 1..<pts.count { canvas.line(pts[i - 1], pts[i], width: state.lineWidth, fg) }
    }

    private func finishCurve() {
        curveStage = 0
        curvePts = []
        base = nil
    }

    private func drawPolygon(closed: Bool) {
        guard let base else { return }
        canvas.restore(base)
        if closed {
            let doFill = state.fillStyle != .outline
            if doFill {
                let path = CGMutablePath()
                path.addLines(between: polygon.map { CGPoint(x: CGFloat($0.x) + 0.5, y: CGFloat($0.y) + 0.5) })
                path.closeSubpath()
                canvas.fillPath(path, state.fillStyle == .fillOnly ? fg : bg, evenOdd: true)
            }
            if state.fillStyle != .fillOnly {
                for i in 0..<polygon.count { canvas.line(polygon[i], polygon[(i + 1) % polygon.count], width: state.lineWidth, fg) }
            }
        } else {
            for i in 1..<polygon.count { canvas.line(polygon[i - 1], polygon[i], width: state.lineWidth, fg) }
        }
    }

    private func finishPolygon() {
        guard polygon.count >= 2 else { polygon = []; base = nil; return }
        drawPolygon(closed: true)
        polygon = []
        base = nil
        changedDisplay()
    }

    /// Finishes or abandons anything half-drawn (curves, polygons, shapes).
    func cancelInProgress() {
        airTimer?.invalidate(); airTimer = nil
        if !polygon.isEmpty { finishPolygon() }
        if curveStage > 0 { finishCurve() }
        if let base, active { canvas.restore(base) }
        base = nil
        active = false
        selectingFree = []
        selectingRect = nil
        textDragRect = nil
        resizeHandle = nil
        resizeSize = nil
        onSize?(nil)
    }

    func setZoom(_ z: Int, centeredOn p: IPoint? = nil) {
        commitText()
        zoom = z
        guard let clip = enclosingScrollView?.contentView else { return }
        let center = p ?? IPoint(x: canvas.width / 2, y: canvas.height / 2)
        let target = NSPoint(x: margin + CGFloat(center.x * z) - clip.bounds.width / 2,
                             y: margin + CGFloat(center.y * z) - clip.bounds.height / 2)
        let maxX = max(0, frame.width - clip.bounds.width), maxY = max(0, frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: min(max(0, target.x), maxX), y: min(max(0, target.y), maxY)))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // MARK: Selection

    private func selectionHandle(at vp: NSPoint) -> Int? {
        guard let sel = selection, sel.outline == nil else { return nil }
        for (i, h) in handleRects(for: toView(sel.rect)).enumerated() where h.insetBy(dx: -2, dy: -2).contains(vp) { return i }
        return nil
    }

    private func selectionDown(_ p: IPoint, event: NSEvent) {
        let vp = convert(event.locationInWindow, from: nil)
        if let sel = selection, let h = selectionHandle(at: vp) {
            lift(sel)
            selDrag = .resize(handle: h, orig: sel.rect)
            return
        }
        if let sel = selection, sel.rect.contains(p) {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) {
                // Option-drag drops a copy and keeps moving the original.
                if sel.isFloating {
                    canvas.paste(sel.block!, at: IPoint(x: sel.rect.x, y: sel.rect.y), transparentColor: state.transparentSelection ? state.secondary : nil)
                } else {
                    doc.pushUndo()
                    sel.block = canvas.copyBlock(sel.rect, mask: sel.mask)
                }
            } else {
                lift(sel)
            }
            selDrag = .move(dx: p.x - sel.rect.x, dy: p.y - sel.rect.y)
            return
        }
        commitSelection()
        selDrag = .none
        if state.tool == .freeSelect { selectingFree = [p] } else { selectingRect = IRect.spanning(p, p) }
    }

    private func selectionDrag(_ p: IPoint) {
        switch selDrag {
        case let .move(dx, dy):
            guard let sel = selection else { return }
            sel.rect.x = p.x - dx
            sel.rect.y = p.y - dy
            onCursor?(IPoint(x: sel.rect.x, y: sel.rect.y))
        case let .resize(handle, o):
            guard let sel = selection else { return }
            var x0 = o.x, y0 = o.y, x1 = o.maxX, y1 = o.maxY
            if [0, 3, 5].contains(handle) { x0 = min(p.x, x1 - 1) }
            if [2, 4, 7].contains(handle) { x1 = max(p.x + 1, x0 + 1) }
            if [0, 1, 2].contains(handle) { y0 = min(p.y, y1 - 1) }
            if [5, 6, 7].contains(handle) { y1 = max(p.y + 1, y0 + 1) }
            sel.rect = IRect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
            onSize?(IPoint(x: sel.rect.w, y: sel.rect.h))
        case .none:
            let c = IPoint(x: min(max(p.x, 0), canvas.width - 1), y: min(max(p.y, 0), canvas.height - 1))
            if state.tool == .freeSelect {
                if selectingFree.last != c { selectingFree.append(c) }
            } else {
                selectingRect = IRect.spanning(IPoint(x: min(max(startPoint.x, 0), canvas.width - 1), y: min(max(startPoint.y, 0), canvas.height - 1)), c)
                onSize?(IPoint(x: selectingRect!.w, y: selectingRect!.h))
            }
        }
    }

    private func selectionUp(_ p: IPoint) {
        if case let .resize(_, o) = selDrag, let sel = selection, let block = sel.block, sel.rect != o {
            sel.block = block.stretched(toW: sel.rect.w, h: sel.rect.h)
        }
        if case .none = selDrag {
            if let r = selectingRect, r.w > 1 || r.h > 1 {
                selection = Selection(rect: r)
            } else if selectingFree.count > 2 {
                selection = makeFreeSelection(selectingFree)
            }
            selectingRect = nil
            selectingFree = []
        }
        selDrag = .none
        onSize?(selection.map { IPoint(x: $0.rect.w, y: $0.rect.h) })
    }

    private func makeFreeSelection(_ pts: [IPoint]) -> Selection? {
        let minX = pts.map(\.x).min()!, maxX = pts.map(\.x).max()!
        let minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
        let r = IRect(x: minX, y: minY, w: maxX - minX + 1, h: maxY - minY + 1)
        guard r.w > 1, r.h > 1 else { return nil }
        let rel = pts.map { IPoint(x: $0.x - minX, y: $0.y - minY) }
        // Rasterise the outline into a mask.
        let m = PixelCanvas(width: r.w, height: r.h, fill: 0)
        let path = CGMutablePath()
        path.addLines(between: rel.map { CGPoint(x: CGFloat($0.x) + 0.5, y: CGFloat($0.y) + 0.5) })
        path.closeSubpath()
        m.fillPath(path, Pixel(r: 255, g: 255, b: 255))
        for q in rel { m.set(q.x, q.y, Pixel(r: 255, g: 255, b: 255)) }
        var mask = [Bool](repeating: false, count: r.w * r.h)
        for i in 0..<mask.count { mask[i] = m.pixels[i] != 0 }
        return Selection(rect: r, mask: mask, outline: rel)
    }

    /// Lifts the selected pixels off the canvas, leaving the background colour behind.
    private func lift(_ sel: Selection) {
        guard !sel.isFloating else { return }
        doc.pushUndo()
        sel.block = canvas.copyBlock(sel.rect, mask: sel.mask)
        canvas.fillMasked(sel.rect, mask: sel.mask, state.secondary)
    }

    func commitSelection() {
        guard let sel = selection else { return }
        if let block = sel.block {
            canvas.paste(block, at: IPoint(x: sel.rect.x, y: sel.rect.y), transparentColor: state.transparentSelection ? state.secondary : nil)
        }
        selection = nil
        onSize?(nil)
        changedDisplay()
    }

    var hasSelection: Bool { selection != nil }

    /// The pixels the Edit / Image commands act on.
    func selectedBlock() -> PixelBlock? {
        guard let sel = selection else { return nil }
        return sel.block ?? canvas.copyBlock(sel.rect, mask: sel.mask)
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        if !sel.isFloating {
            doc.pushUndo()
            canvas.fillMasked(sel.rect, mask: sel.mask, state.secondary)
        }
        selection = nil
        onSize?(nil)
        changedDisplay()
    }

    func selectAll() {
        commitText()
        commitSelection()
        state.tool = .select
        selection = Selection(rect: canvas.bounds)
        changedDisplay()
    }

    /// Places a block as a floating selection at the top-left of the visible area.
    func pasteBlock(_ block: PixelBlock) {
        commitText()
        commitSelection()
        if state.tool != .select && state.tool != .freeSelect { state.tool = .select }
        doc.pushUndo()
        if block.w > canvas.width || block.h > canvas.height {
            canvas.resize(width: max(block.w, canvas.width), height: max(block.h, canvas.height), fill: state.secondary)
            updateSize()
        }
        let vis = visibleRect
        let origin = toCanvas(NSPoint(x: max(vis.minX, margin), y: max(vis.minY, margin)))
        let sel = Selection(rect: IRect(x: max(0, origin.x), y: max(0, origin.y), w: block.w, h: block.h))
        sel.block = block
        selection = sel
        changedDisplay()
    }

    /// Applies a transform to the selection if there is one, otherwise to the whole picture.
    func transform(_ f: (PixelBlock) -> PixelBlock) {
        commitText()
        if let sel = selection {
            lift(sel)
            let nb = f(sel.block!)
            sel.block = nb
            sel.mask = nil
            sel.outline = nil
            sel.rect.w = nb.w
            sel.rect.h = nb.h
        } else {
            doc.pushUndo()
            canvas.replace(with: f(canvas.copyBlock(canvas.bounds)))
            updateSize()
        }
        changedDisplay()
    }

    // MARK: Text

    var textFont: NSFont {
        var f = NSFont(name: state.fontName, size: CGFloat(state.fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(state.fontSize))
        let fm = NSFontManager.shared
        if state.bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if state.italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    private func textAttributes(scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let f = textFont
        var a: [NSAttributedString.Key: Any] = [
            .font: NSFont(descriptor: f.fontDescriptor, size: f.pointSize * scale) ?? f,
            .foregroundColor: state.primary.nsColor,
        ]
        if state.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    private func beginText(in r: IRect) {
        var r = r
        if r.w < 30 || r.h < 12 { r = IRect(x: r.x, y: r.y, w: max(r.w, 120), h: max(r.h, Int(textFont.pointSize * 1.6))) }
        r = r.intersection(canvas.bounds)
        guard !r.isEmpty else { return }
        textRect = r
        let tv = NSTextView(frame: toView(r))
        tv.delegate = self
        tv.isRichText = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isVerticallyResizable = false
        tv.focusRingType = .none
        tv.allowsUndo = true
        addSubview(tv)
        textView = tv
        refreshTextStyle()
        window?.makeFirstResponder(tv)
        state.textEditing = true
    }

    func refreshTextStyle() {
        guard let tv = textView else { return }
        let a = textAttributes(scale: CGFloat(zoom))
        tv.typingAttributes = a
        tv.textStorage?.setAttributes(a, range: NSRange(location: 0, length: tv.string.utf16.count))
        tv.insertionPointColor = state.primary.nsColor
        tv.drawsBackground = !state.transparentSelection
        tv.backgroundColor = state.secondary.nsColor
        tv.needsDisplay = true
    }

    private func textZoomChanged() {
        if let tv = textView, let r = textRect {
            tv.frame = toView(r)
            refreshTextStyle()
        }
    }

    func commitText() {
        guard let tv = textView, let r = textRect else { return }
        let s = tv.string
        tv.removeFromSuperview()
        textView = nil
        textRect = nil
        state.textEditing = false
        if !s.isEmpty || !state.transparentSelection {
            doc.pushUndo()
            if !state.transparentSelection { canvas.fillRect(r, state.secondary) }
            let attr = NSAttributedString(string: s, attributes: textAttributes(scale: 1))
            canvas.withGraphics { ctx in
                ctx.clip(to: r.cgRect)
                NSGraphicsContext.current?.shouldAntialias = false
                ctx.setShouldSmoothFonts(false)
                attr.draw(with: r.cgRect, options: [.usesLineFragmentOrigin])
            }
        }
        window?.makeFirstResponder(self)
        changedDisplay()
    }

    var isEditingText: Bool { textView != nil }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: // delete, forward delete
            deleteSelection()
        case 53: // escape
            if active || !polygon.isEmpty || curveStage > 0 {
                if let base { canvas.restore(base) }
                polygon = []; curveStage = 0; curvePts = []; self.base = nil
                cancelInProgress()
            } else {
                commitSelection()
            }
            changedDisplay()
        case 36, 76: // return finishes a polygon
            if !polygon.isEmpty { finishPolygon() }
        default:
            super.keyDown(with: event)
        }
    }
}
