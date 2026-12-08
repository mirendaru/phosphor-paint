import AppKit
import UniformTypeIdentifiers

/// The picture plus undo history and file bookkeeping.
final class PaintDocument {
    let canvas: PixelCanvas
    private var undoStack: [PixelCanvas.Snapshot] = []
    private var redoStack: [PixelCanvas.Snapshot] = []
    private let undoLimit = 50

    var fileURL: URL? { didSet { onChange?() } }
    var isDirty = false { didSet { if isDirty != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    init(width: Int, height: Int) {
        canvas = PixelCanvas(width: width, height: height)
    }

    var displayName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? "untitled"
    }

    func pushUndo() {
        undoStack.append(canvas.snapshot())
        if undoStack.count > undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        isDirty = true
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(canvas.snapshot())
        canvas.restore(s)
        isDirty = true
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(canvas.snapshot())
        canvas.restore(s)
        isDirty = true
    }

    func reset(width: Int, height: Int) {
        canvas.resize(width: width, height: height, fill: Pixel(r: 255, g: 255, b: 255))
        canvas.fillAll(Pixel(r: 255, g: 255, b: 255))
        undoStack.removeAll(); redoStack.removeAll()
        fileURL = nil
        isDirty = false
    }

    // MARK: Image I/O

    /// Converts any image into an opaque pixel block, compositing transparency over `background`.
    static func block(from cg: CGImage, background: Pixel = Pixel(r: 255, g: 255, b: 255)) -> PixelBlock {
        let tmp = PixelCanvas(width: cg.width, height: cg.height, fill: background)
        tmp.ctx.saveGState()
        // The canvas context is flipped; undo that for CGImage drawing.
        tmp.ctx.translateBy(x: 0, y: CGFloat(cg.height))
        tmp.ctx.scaleBy(x: 1, y: -1)
        tmp.ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        tmp.ctx.restoreGState()
        return tmp.copyBlock(tmp.bounds)
    }

    func load(url: URL) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "Paint", code: 1, userInfo: [NSLocalizedDescriptionKey: "Paint cannot read this file.\nThis is not a valid bitmap file, or its format is not currently supported."])
        }
        canvas.replace(with: PaintDocument.block(from: cg))
        undoStack.removeAll(); redoStack.removeAll()
        fileURL = url
        isDirty = false
    }

    static let saveTypes: [(name: String, type: UTType, ext: String)] = [
        ("24-bit Bitmap (*.bmp;*.dib)", .bmp, "bmp"),
        ("JPEG (*.JPG;*.JPEG;*.JPE;*.JFIF)", .jpeg, "jpg"),
        ("GIF (*.GIF)", .gif, "gif"),
        ("TIFF (*.TIF;*.TIFF)", .tiff, "tif"),
        ("PNG (*.PNG)", .png, "png"),
    ]

    func save(to url: URL) throws {
        guard let rep = canvas.toBitmapRep() else { return }
        let ext = url.pathExtension.lowercased()
        let type: NSBitmapImageRep.FileType
        switch ext {
        case "bmp", "dib": type = .bmp
        case "jpg", "jpeg", "jpe", "jfif": type = .jpeg
        case "gif": type = .gif
        case "tif", "tiff": type = .tiff
        default: type = .png
        }
        var props: [NSBitmapImageRep.PropertyKey: Any] = [:]
        if type == .jpeg { props[.compressionFactor] = 0.9 }
        // Drop alpha so BMP/JPEG are written as plain 24-bit images.
        let opaque = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: canvas.width, pixelsHigh: canvas.height,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: opaque)
        rep.draw(in: NSRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = opaque.representation(using: type, properties: props) else {
            throw NSError(domain: "Paint", code: 2, userInfo: [NSLocalizedDescriptionKey: "Paint could not save this file."])
        }
        try data.write(to: url)
        fileURL = url
        isDirty = false
    }
}
