import AppKit
import CoreGraphics
import Foundation

// MARK: - Color serializable

/// Color RGBA serializable en JSON (NSColor no es `Codable`).
struct RGBA: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? NSColor.black
        self.init(r: Double(c.redComponent),
                  g: Double(c.greenComponent),
                  b: Double(c.blueComponent),
                  a: Double(c.alphaComponent))
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    var cgColor: CGColor { nsColor.cgColor }

    func withAlpha(_ alpha: Double) -> RGBA { RGBA(r: r, g: g, b: b, a: alpha) }

    static let black = RGBA(r: 0, g: 0, b: 0)
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let red = RGBA(r: 0.85, g: 0.16, b: 0.16)
    static let blue = RGBA(r: 0.11, g: 0.42, b: 0.85)
    static let yellow = RGBA(r: 1, g: 0.90, b: 0.20)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
}

// MARK: - Herramientas del editor

enum EditorTool: String, CaseIterable, Identifiable {
    case select
    case editText
    case text
    case image
    case rectangle
    case ellipse
    case line
    case arrow
    case highlight
    case ink
    case redaction

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select:    return "Seleccionar"
        case .editText:  return "Editar texto"
        case .text:      return "Cuadro de texto"
        case .image:     return "Imagen"
        case .rectangle: return "Rectángulo"
        case .ellipse:   return "Elipse"
        case .line:      return "Línea"
        case .arrow:     return "Flecha"
        case .highlight: return "Resaltar"
        case .ink:       return "Lápiz"
        case .redaction: return "Tapar / Redactar"
        }
    }

    var symbol: String {
        switch self {
        case .select:    return "cursorarrow"
        case .editText:  return "character.cursor.ibeam"
        case .text:      return "textbox"
        case .image:     return "photo"
        case .rectangle: return "rectangle"
        case .ellipse:   return "circle"
        case .line:      return "line.diagonal"
        case .arrow:     return "arrow.up.right"
        case .highlight: return "highlighter"
        case .ink:       return "pencil.tip"
        case .redaction: return "square.fill"
        }
    }

    var help: String {
        switch self {
        case .select:    return "Mover, redimensionar y editar objetos (V)"
        case .editText:  return "Haz clic sobre una línea del PDF para reemplazar su texto (E)"
        case .text:      return "Añade un cuadro de texto nuevo (T)"
        case .image:     return "Inserta una imagen desde disco (I)"
        case .rectangle: return "Dibuja un rectángulo (R)"
        case .ellipse:   return "Dibuja una elipse (O)"
        case .line:      return "Dibuja una línea (L)"
        case .arrow:     return "Dibuja una flecha (A)"
        case .highlight: return "Resalta una zona de la página (H)"
        case .ink:       return "Dibujo libre a mano alzada (P)"
        case .redaction: return "Cubre contenido con un bloque sólido (B)"
        }
    }

    /// Herramientas que se crean arrastrando sobre la página.
    var isDragCreation: Bool {
        switch self {
        case .rectangle, .ellipse, .line, .arrow, .highlight, .redaction: return true
        default: return false
        }
    }
}

// MARK: - Capas

enum LayerKind: String, Codable, CaseIterable {
    case text
    case image
    case rectangle
    case ellipse
    case line
    case arrow
    case highlight
    case ink
    case redaction

    var displayName: String {
        switch self {
        case .text:      return "Texto"
        case .image:     return "Imagen"
        case .rectangle: return "Rectángulo"
        case .ellipse:   return "Elipse"
        case .line:      return "Línea"
        case .arrow:     return "Flecha"
        case .highlight: return "Resaltado"
        case .ink:       return "Trazo"
        case .redaction: return "Bloque"
        }
    }

    var symbol: String {
        switch self {
        case .text:      return "textformat"
        case .image:     return "photo"
        case .rectangle: return "rectangle"
        case .ellipse:   return "circle"
        case .line:      return "line.diagonal"
        case .arrow:     return "arrow.up.right"
        case .highlight: return "highlighter"
        case .ink:       return "scribble"
        case .redaction: return "square.fill"
        }
    }

    var isTextual: Bool { self == .text }
    var usesEndpoints: Bool { self == .line || self == .arrow }
}

/// Objeto editable superpuesto a una página del PDF.
///
/// Todas las coordenadas se expresan en el espacio de la página (origen abajo-izquierda,
/// unidades PDF de 1/72"), de modo que son independientes del zoom de pantalla.
final class Layer: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: LayerKind
    var pageIndex: Int
    var bounds: CGRect
    var rotation: Double = 0
    var opacity: Double = 1
    var locked: Bool = false
    var name: String = ""

    // Trazo y relleno
    var fill: RGBA?
    var stroke: RGBA?
    var lineWidth: Double = 1.5
    var dashed: Bool = false
    var cornerRadius: Double = 0

    // Texto
    var text: String = ""
    var fontName: String = "Helvetica"
    var fontSize: Double = 12
    var textColor: RGBA = .black
    var alignmentRaw: Int = NSTextAlignment.left.rawValue
    var lineSpacing: Double = 0

    // Imagen (PNG/JPEG embebido)
    var imageData: Data?

    // Trazos a mano alzada y extremos de línea/flecha
    var strokes: [[CGPoint]] = []

    // No persistente
    var cachedImage: NSImage? = nil

    enum CodingKeys: String, CodingKey {
        case id, kind, pageIndex, bounds, rotation, opacity, locked, name
        case fill, stroke, lineWidth, dashed, cornerRadius
        case text, fontName, fontSize, textColor, alignmentRaw, lineSpacing
        case imageData, strokes
    }

    init(kind: LayerKind, pageIndex: Int, bounds: CGRect) {
        self.kind = kind
        self.pageIndex = pageIndex
        self.bounds = bounds
        self.name = kind.displayName
    }

    static func == (lhs: Layer, rhs: Layer) -> Bool { lhs.id == rhs.id }

    // MARK: Derivados

    var alignment: NSTextAlignment {
        get { NSTextAlignment(rawValue: alignmentRaw) ?? .left }
        set { alignmentRaw = newValue.rawValue }
    }

    var font: NSFont {
        NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
    }

    var image: NSImage? {
        if let cachedImage { return cachedImage }
        guard let imageData, let img = NSImage(data: imageData) else { return nil }
        cachedImage = img
        return img
    }

    var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineSpacing = CGFloat(lineSpacing)
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: textColor.nsColor,
            .paragraphStyle: paragraph
        ])
    }

    /// Margen extra que necesita el `PDFAnnotation` para no recortar trazos ni tiradores.
    var drawingInset: CGFloat {
        max(30, CGFloat(lineWidth) * 2 + 10)
    }

    var endpoints: (CGPoint, CGPoint) {
        if let first = strokes.first, first.count >= 2 { return (first[0], first[1]) }
        return (CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.maxY))
    }

    func setEndpoints(_ a: CGPoint, _ b: CGPoint) {
        strokes = [[a, b]]
        bounds = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                        width: abs(a.x - b.x), height: abs(a.y - b.y)).insetBy(dx: -2, dy: -2)
    }

    /// Recalcula `bounds` a partir de los trazos (dibujo libre).
    func recomputeInkBounds() {
        let points = strokes.flatMap { $0 }
        guard let first = points.first else { return }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let pad = CGFloat(lineWidth) + 2
        bounds = CGRect(x: minX - pad, y: minY - pad,
                        width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
    }

    func copyLayer() -> Layer {
        let copy = Layer(kind: kind, pageIndex: pageIndex, bounds: bounds)
        copy.rotation = rotation
        copy.opacity = opacity
        copy.locked = locked
        copy.name = name
        copy.fill = fill
        copy.stroke = stroke
        copy.lineWidth = lineWidth
        copy.dashed = dashed
        copy.cornerRadius = cornerRadius
        copy.text = text
        copy.fontName = fontName
        copy.fontSize = fontSize
        copy.textColor = textColor
        copy.alignmentRaw = alignmentRaw
        copy.lineSpacing = lineSpacing
        copy.imageData = imageData
        copy.strokes = strokes
        return copy
    }
}

// MARK: - Estilo por defecto de las herramientas

struct DrawStyle: Codable {
    var fill: RGBA = RGBA(r: 0.11, g: 0.42, b: 0.85, a: 0.18)
    var stroke: RGBA = .blue
    var lineWidth: Double = 1.5
    var fontName: String = "Helvetica"
    var fontSize: Double = 12
    var textColor: RGBA = .black
    var highlightColor: RGBA = RGBA(r: 1, g: 0.90, b: 0.20, a: 0.45)
    var redactionColor: RGBA = .white
}
