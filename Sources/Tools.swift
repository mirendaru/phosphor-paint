import AppKit

enum Tool: Int, CaseIterable {
    case freeSelect, select, eraser, fill, picker, magnifier, pencil, brush,
         airbrush, text, line, curve, rect, polygon, ellipse, roundRect

    var name: String {
        switch self {
        case .freeSelect: return "Free-Form Select"
        case .select: return "Select"
        case .eraser: return "Eraser/Color Eraser"
        case .fill: return "Fill With Color"
        case .picker: return "Pick Color"
        case .magnifier: return "Magnifier"
        case .pencil: return "Pencil"
        case .brush: return "Brush"
        case .airbrush: return "Airbrush"
        case .text: return "Text"
        case .line: return "Line"
        case .curve: return "Curve"
        case .rect: return "Rectangle"
        case .polygon: return "Polygon"
        case .ellipse: return "Ellipse"
        case .roundRect: return "Rounded Rectangle"
        }
    }

    var help: String {
        switch self {
        case .freeSelect: return "Selects a free-form part of the picture to move, copy, or edit."
        case .select: return "Selects a rectangular part of the picture to move, copy, or edit."
        case .eraser: return "Erases a portion of the picture, using the selected eraser shape."
        case .fill: return "Fills an area with the current drawing color."
        case .picker: return "Picks up a color from the picture for drawing."
        case .magnifier: return "Changes the magnification."
        case .pencil: return "Draws a free-form line one pixel wide."
        case .brush: return "Draws using a brush with the selected shape and size."
        case .airbrush: return "Draws using an airbrush of the selected size."
        case .text: return "Inserts text into the picture."
        case .line: return "Draws a straight line with the selected line width."
        case .curve: return "Draws a curved line with the selected line width."
        case .rect: return "Draws a rectangle with the selected fill style."
        case .polygon: return "Draws a polygon with the selected fill style."
        case .ellipse: return "Draws an ellipse with the selected fill style."
        case .roundRect: return "Draws a rounded rectangle with the selected fill style."
        }
    }

    var isShape: Bool { [.rect, .polygon, .ellipse, .roundRect].contains(self) }
    var isSelection: Bool { self == .select || self == .freeSelect }
}

enum FillStyle: Int { case outline, outlineFill, fillOnly }

enum BrushShape: Int { case circle, square, slash, backslash }

/// Shared drawing state (current tool, colours and per-tool options).
final class PaintState {
    static let defaultHelp = "For Help, click Help Topics on the Help Menu."

    static let defaultPalette: [Pixel] = [
        Pixel(r: 0, g: 0, b: 0), Pixel(r: 128, g: 128, b: 128), Pixel(r: 128, g: 0, b: 0), Pixel(r: 128, g: 128, b: 0),
        Pixel(r: 0, g: 128, b: 0), Pixel(r: 0, g: 128, b: 128), Pixel(r: 0, g: 0, b: 128), Pixel(r: 128, g: 0, b: 128),
        Pixel(r: 128, g: 128, b: 64), Pixel(r: 0, g: 64, b: 64), Pixel(r: 0, g: 128, b: 255), Pixel(r: 0, g: 64, b: 128),
        Pixel(r: 128, g: 0, b: 255), Pixel(r: 128, g: 64, b: 0),
        Pixel(r: 255, g: 255, b: 255), Pixel(r: 192, g: 192, b: 192), Pixel(r: 255, g: 0, b: 0), Pixel(r: 255, g: 255, b: 0),
        Pixel(r: 0, g: 255, b: 0), Pixel(r: 0, g: 255, b: 255), Pixel(r: 0, g: 0, b: 255), Pixel(r: 255, g: 0, b: 255),
        Pixel(r: 255, g: 255, b: 128), Pixel(r: 0, g: 255, b: 128), Pixel(r: 128, g: 255, b: 255), Pixel(r: 128, g: 128, b: 255),
        Pixel(r: 255, g: 0, b: 128), Pixel(r: 255, g: 128, b: 64),
    ]

    var tool: Tool = .pencil { didSet { if tool != oldValue { previousTool = oldValue; changed() } } }
    private(set) var previousTool: Tool = .pencil

    var primary = Pixel(r: 0, g: 0, b: 0) { didSet { changed() } }
    var secondary = Pixel(r: 255, g: 255, b: 255) { didSet { changed() } }
    var palette = PaintState.defaultPalette { didSet { changed() } }

    var lineWidth = 1 { didSet { changed() } }
    var fillStyle: FillStyle = .outline { didSet { changed() } }
    var brushShape: BrushShape = .circle { didSet { changed() } }
    var brushSize = 1 { didSet { changed() } }               // 0 = large, 1 = medium, 2 = small
    var eraserSize = 8 { didSet { changed() } }
    var airbrushSize = 1 { didSet { changed() } }            // 0 small, 1 medium, 2 large
    var transparentSelection = false { didSet { changed() } }
    var magnifierLevel = 4

    var fontName = "Arial" { didSet { changed() } }
    var fontSize = 12 { didSet { changed() } }
    var bold = false { didSet { changed() } }
    var italic = false { didSet { changed() } }
    var underline = false { didSet { changed() } }
    var textEditing = false { didSet { if textEditing != oldValue { changed() } } }

    var listeners: [() -> Void] = []
    func changed() { listeners.forEach { $0() } }

    var brushPixelSize: Int {
        switch brushShape {
        case .circle: return [7, 4, 1][brushSize]
        default: return [8, 5, 2][brushSize]
        }
    }

    var airbrushRadius: Int { [4, 8, 12][airbrushSize] }
}
