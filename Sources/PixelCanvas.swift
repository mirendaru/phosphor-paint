import AppKit

/// 32-bit pixel, memory order R,G,B,A (little-endian value = A<<24 | B<<16 | G<<8 | R).
typealias Pixel = UInt32

extension Pixel {
    init(r: Int, g: Int, b: Int) {
        self = UInt32(r & 255) | UInt32(g & 255) << 8 | UInt32(b & 255) << 16 | 0xFF00_0000
    }
    var r: Int { Int(self & 255) }
    var g: Int { Int((self >> 8) & 255) }
    var b: Int { Int((self >> 16) & 255) }

    var nsColor: NSColor { XP.rgb(r, g, b) }
    var cgColor: CGColor { CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        self.init(r: Int((c.redComponent * 255).rounded()), g: Int((c.greenComponent * 255).rounded()), b: Int((c.blueComponent * 255).rounded()))
    }

    var inverted: Pixel { Pixel(r: 255 - r, g: 255 - g, b: 255 - b) }
}

struct IPoint: Equatable {
    var x: Int, y: Int
}

struct IRect: Equatable {
    var x: Int, y: Int, w: Int, h: Int
    var maxX: Int { x + w }
    var maxY: Int { y + h }
    var isEmpty: Bool { w <= 0 || h <= 0 }

    /// Rectangle spanning two inclusive corner pixels.
    static func spanning(_ a: IPoint, _ b: IPoint) -> IRect {
        IRect(x: min(a.x, b.x), y: min(a.y, b.y), w: abs(a.x - b.x) + 1, h: abs(a.y - b.y) + 1)
    }

    func intersection(_ o: IRect) -> IRect {
        let x0 = max(x, o.x), y0 = max(y, o.y)
        let x1 = min(maxX, o.maxX), y1 = min(maxY, o.maxY)
        return IRect(x: x0, y: y0, w: max(0, x1 - x0), h: max(0, y1 - y0))
    }

    func contains(_ p: IPoint) -> Bool { p.x >= x && p.y >= y && p.x < maxX && p.y < maxY }
    var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// A plain block of pixels with an optional per-pixel mask (used for selections and the clipboard).
struct PixelBlock {
    var w: Int, h: Int
    var data: [Pixel]
    var mask: [Bool]?

    func isOpaqueAt(_ i: Int) -> Bool { mask?[i] ?? true }

    func cgImage(transparentColor: Pixel? = nil) -> CGImage? {
        var buf = data
        for i in 0..<buf.count where !isOpaqueAt(i) || (transparentColor != nil && buf[i] == transparentColor!) {
            buf[i] = 0
        }
        return PixelBlock.makeImage(w: w, h: h, pixels: buf)
    }

    static func makeImage(w: Int, h: Int, pixels: [Pixel]) -> CGImage? {
        guard w > 0, h > 0 else { return nil }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func flippedHorizontally() -> PixelBlock { remap(w: w, h: h) { x, y in (w - 1 - x, y) } }
    func flippedVertically() -> PixelBlock { remap(w: w, h: h) { x, y in (x, h - 1 - y) } }
    func rotated90() -> PixelBlock { remap(w: h, h: w) { x, y in (y, h - 1 - x) } }
    func rotated180() -> PixelBlock { remap(w: w, h: h) { x, y in (w - 1 - x, h - 1 - y) } }
    func rotated270() -> PixelBlock { remap(w: h, h: w) { x, y in (w - 1 - y, x) } }

    func stretched(toW nw: Int, h nh: Int) -> PixelBlock {
        remap(w: nw, h: nh) { x, y in (min(w - 1, x * w / nw), min(h - 1, y * h / nh)) }
    }

    /// Skew by angles in degrees (horizontal pass, then vertical); uncovered area is filled with `fill`.
    func skewed(hDeg: Double, vDeg: Double, fill: Pixel) -> PixelBlock {
        var out = self
        if hDeg != 0 { out = out.skewH(tan(hDeg * .pi / 180), fill) }
        if vDeg != 0 { out = out.rotated90().skewH(-tan(vDeg * .pi / 180), fill).rotated270() }
        return out
    }

    private func skewH(_ t: Double, _ fill: Pixel) -> PixelBlock {
        let extra = Int((abs(t) * Double(h)).rounded())
        let nw = w + extra
        var out = PixelBlock(w: nw, h: h, data: Array(repeating: fill, count: nw * h), mask: nil)
        for y in 0..<h {
            let shift = Int((t >= 0 ? t * Double(h - 1 - y) : -t * Double(y)).rounded())
            for x in 0..<w {
                let si = y * w + x
                if isOpaqueAt(si) { out.data[y * nw + x + shift] = data[si] }
            }
        }
        return out
    }

    private func remap(w nw: Int, h nh: Int, _ src: (Int, Int) -> (Int, Int)) -> PixelBlock {
        var d = [Pixel](repeating: 0, count: nw * nh)
        var m: [Bool]? = mask == nil ? nil : [Bool](repeating: false, count: nw * nh)
        for y in 0..<nh {
            for x in 0..<nw {
                let (sx, sy) = src(x, y)
                let si = sy * w + sx
                d[y * nw + x] = data[si]
                if let mask { m![y * nw + x] = mask[si] }
            }
        }
        return PixelBlock(w: nw, h: nh, data: d, mask: m)
    }
}

/// The picture: an opaque RGBA bitmap with pixel-exact drawing primitives.
final class PixelCanvas {
    private(set) var width: Int
    private(set) var height: Int
    private(set) var ctx: CGContext
    private(set) var pixels: UnsafeMutablePointer<Pixel>

    init(width: Int, height: Int, fill: Pixel = Pixel(r: 255, g: 255, b: 255)) {
        self.width = max(1, width)
        self.height = max(1, height)
        (ctx, pixels) = PixelCanvas.makeContext(self.width, self.height)
        fillAll(fill)
    }

    private static func makeContext(_ w: Int, _ h: Int) -> (CGContext, UnsafeMutablePointer<Pixel>) {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Flip so that (0,0) is the top-left pixel, matching memory row order.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(false)
        ctx.setAllowsAntialiasing(false)
        ctx.interpolationQuality = .none
        let p = ctx.data!.bindMemory(to: Pixel.self, capacity: w * h)
        return (ctx, p)
    }

    var bounds: IRect { IRect(x: 0, y: 0, w: width, h: height) }

    func fillAll(_ c: Pixel) {
        pixels.update(repeating: c, count: width * height)
    }

    @inline(__always) func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }

    @inline(__always) func get(_ x: Int, _ y: Int) -> Pixel? {
        inside(x, y) ? pixels[y * width + x] : nil
    }

    @inline(__always) func set(_ x: Int, _ y: Int, _ c: Pixel) {
        if inside(x, y) { pixels[y * width + x] = c }
    }

    func fillRect(_ r: IRect, _ c: Pixel) {
        let r = r.intersection(bounds)
        guard !r.isEmpty else { return }
        for y in r.y..<r.maxY {
            (pixels + y * width + r.x).update(repeating: c, count: r.w)
        }
    }

    func image() -> CGImage? { ctx.makeImage() }

    // MARK: Snapshots

    struct Snapshot {
        let w: Int, h: Int
        let data: [Pixel]
    }

    func snapshot() -> Snapshot {
        Snapshot(w: width, h: height, data: Array(UnsafeBufferPointer(start: pixels, count: width * height)))
    }

    func restore(_ s: Snapshot) {
        if s.w != width || s.h != height {
            width = s.w; height = s.h
            (ctx, pixels) = PixelCanvas.makeContext(width, height)
        }
        s.data.withUnsafeBufferPointer { pixels.update(from: $0.baseAddress!, count: width * height) }
    }

    /// Resizes the picture, keeping the top-left content and filling new area with `fill`.
    func resize(width nw: Int, height nh: Int, fill: Pixel) {
        let old = snapshot()
        width = max(1, nw); height = max(1, nh)
        (ctx, pixels) = PixelCanvas.makeContext(width, height)
        fillAll(fill)
        for y in 0..<min(old.h, height) {
            for x in 0..<min(old.w, width) { pixels[y * width + x] = old.data[y * old.w + x] }
        }
    }

    func replace(with block: PixelBlock) {
        width = block.w; height = block.h
        (ctx, pixels) = PixelCanvas.makeContext(width, height)
        block.data.withUnsafeBufferPointer { pixels.update(from: $0.baseAddress!, count: width * height) }
    }

    // MARK: Blocks

    func copyBlock(_ r: IRect, mask: [Bool]? = nil) -> PixelBlock {
        var d = [Pixel](repeating: 0, count: max(0, r.w * r.h))
        for y in 0..<r.h {
            for x in 0..<r.w {
                d[y * r.w + x] = get(r.x + x, r.y + y) ?? 0
            }
        }
        return PixelBlock(w: r.w, h: r.h, data: d, mask: mask)
    }

    func paste(_ b: PixelBlock, at p: IPoint, transparentColor: Pixel? = nil) {
        for y in 0..<b.h {
            for x in 0..<b.w {
                let i = y * b.w + x
                guard b.isOpaqueAt(i) else { continue }
                let c = b.data[i]
                if let t = transparentColor, c == t { continue }
                set(p.x + x, p.y + y, c)
            }
        }
    }

    func fillMasked(_ r: IRect, mask: [Bool]?, _ c: Pixel) {
        guard let mask else { fillRect(r, c); return }
        for y in 0..<r.h {
            for x in 0..<r.w where mask[y * r.w + x] { set(r.x + x, r.y + y, c) }
        }
    }

    func invertColors() {
        for i in 0..<(width * height) { pixels[i] = pixels[i].inverted }
    }

    // MARK: Primitives

    /// Bresenham line, calling `plot` for every pixel (endpoints inclusive).
    static func bresenham(_ a: IPoint, _ b: IPoint, _ plot: (Int, Int) -> Void) {
        var x0 = a.x, y0 = a.y
        let dx = abs(b.x - x0), sx = x0 < b.x ? 1 : -1
        let dy = -abs(b.y - y0), sy = y0 < b.y ? 1 : -1
        var err = dx + dy
        while true {
            plot(x0, y0)
            if x0 == b.x && y0 == b.y { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x0 += sx }
            if e2 <= dx { err += dx; y0 += sy }
        }
    }

    /// Square pen of `size` pixels centred on (x,y).
    func stampSquare(_ x: Int, _ y: Int, size: Int, _ c: Pixel) {
        if size <= 1 { set(x, y, c); return }
        let o = size / 2
        fillRect(IRect(x: x - o, y: y - o, w: size, h: size), c)
    }

    func stampCircle(_ cx: Int, _ cy: Int, diameter d: Int, _ c: Pixel) {
        if d <= 1 { set(cx, cy, c); return }
        let r = Double(d) / 2
        let o = d / 2
        for y in 0..<d {
            for x in 0..<d {
                let dx = Double(x) + 0.5 - r, dy = Double(y) + 0.5 - r
                if dx * dx + dy * dy <= r * r + 0.25 { set(cx - o + x, cy - o + y, c) }
            }
        }
    }

    func line(_ a: IPoint, _ b: IPoint, width w: Int, _ c: Pixel) {
        PixelCanvas.bresenham(a, b) { x, y in stampSquare(x, y, size: w, c) }
    }

    func floodFill(_ x: Int, _ y: Int, _ c: Pixel) {
        guard let target = get(x, y), target != c else { return }
        var stack = [(x, y)]
        let w = width
        while let (px, py) = stack.popLast() {
            var lx = px
            while lx > 0 && pixels[py * w + lx - 1] == target { lx -= 1 }
            var rx = px
            while rx < w - 1 && pixels[py * w + rx + 1] == target { rx += 1 }
            guard pixels[py * w + px] == target else { continue }
            var upOpen = false, downOpen = false
            for ix in lx...rx {
                pixels[py * w + ix] = c
                if py > 0 {
                    let t = pixels[(py - 1) * w + ix] == target
                    if t && !upOpen { stack.append((ix, py - 1)) }
                    upOpen = t
                }
                if py < height - 1 {
                    let t = pixels[(py + 1) * w + ix] == target
                    if t && !downOpen { stack.append((ix, py + 1)) }
                    downOpen = t
                }
            }
        }
    }

    /// Fill a path (in pixel coordinates) without antialiasing.
    func fillPath(_ path: CGPath, _ c: Pixel, evenOdd: Bool = false) {
        ctx.saveGState()
        ctx.setFillColor(c.cgColor)
        ctx.addPath(path)
        ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
        ctx.restoreGState()
    }

    /// Run arbitrary CoreGraphics / AppKit drawing in a flipped, top-left-origin context.
    func withGraphics(_ body: (CGContext) -> Void) {
        ctx.saveGState()
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        body(ctx)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    func toBitmapRep() -> NSBitmapImageRep? {
        guard let img = image() else { return nil }
        return NSBitmapImageRep(cgImage: img)
    }
}
