import AppKit
import CoreText
import PDFKit

/// Tiradores de redimensionado alrededor de un objeto seleccionado.
enum ResizeHandle: Int, CaseIterable {
    case bottomLeft, bottom, bottomRight, left, right, topLeft, top, topRight

    func point(in r: CGRect) -> CGPoint {
        switch self {
        case .bottomLeft:  return CGPoint(x: r.minX, y: r.minY)
        case .bottom:      return CGPoint(x: r.midX, y: r.minY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.minY)
        case .left:        return CGPoint(x: r.minX, y: r.midY)
        case .right:       return CGPoint(x: r.maxX, y: r.midY)
        case .topLeft:     return CGPoint(x: r.minX, y: r.maxY)
        case .top:         return CGPoint(x: r.midX, y: r.maxY)
        case .topRight:    return CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    /// Aplica el arrastre del tirador sobre el rectángulo original.
    func resized(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        var r = rect
        switch self {
        case .bottomLeft:  r.origin.x += dx; r.size.width -= dx; r.origin.y += dy; r.size.height -= dy
        case .bottom:      r.origin.y += dy; r.size.height -= dy
        case .bottomRight: r.size.width += dx; r.origin.y += dy; r.size.height -= dy
        case .left:        r.origin.x += dx; r.size.width -= dx
        case .right:       r.size.width += dx
        case .topLeft:     r.origin.x += dx; r.size.width -= dx; r.size.height += dy
        case .top:         r.size.height += dy
        case .topRight:    r.size.width += dx; r.size.height += dy
        }
        return r.standardized
    }
}

/// Anotación PDFKit responsable de dibujar una `Layer`.
///
/// Al ser una anotación real, PDFKit la pinta con el zoom/rotación correctos
/// tanto en pantalla como al imprimir o al aplanar el documento.
final class LayerAnnotation: PDFAnnotation {
    let layer: Layer
    var isSelected: Bool = false
    /// Escala de pantalla, para que los tiradores conserven tamaño constante.
    var uiScale: CGFloat = 1
    /// Durante la exportación no se dibuja el cromo de selección.
    var isExporting: Bool = false

    init(layer: Layer) {
        self.layer = layer
        let inset = layer.drawingInset
        super.init(bounds: layer.bounds.standardized.insetBy(dx: -inset, dy: -inset),
                   forType: .stamp,
                   withProperties: nil)
        shouldDisplay = true
        shouldPrint = true
    }

    required init?(coder: NSCoder) {
        fatalError("LayerAnnotation no soporta init(coder:)")
    }

    func syncBounds() {
        let inset = layer.drawingInset
        bounds = layer.bounds.standardized.insetBy(dx: -inset, dy: -inset)
    }

    /// Fuerza a PDFKit a repintar la anotación.
    func refresh() {
        let current = bounds
        bounds = current
    }

    // MARK: - Dibujo

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        context.setAlpha(CGFloat(layer.opacity))
        if layer.rotation != 0 {
            let c = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
            context.translateBy(x: c.x, y: c.y)
            context.rotate(by: CGFloat(layer.rotation) * .pi / 180)
            context.translateBy(x: -c.x, y: -c.y)
        }
        drawContent(in: context)

        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()

        if isSelected && !isExporting {
            drawSelectionChrome(in: context)
        }
    }

    private func drawContent(in context: CGContext) {
        let rect = layer.bounds.standardized
        switch layer.kind {
        case .rectangle:
            let path = NSBezierPath(roundedRect: rect,
                                    xRadius: CGFloat(layer.cornerRadius),
                                    yRadius: CGFloat(layer.cornerRadius))
            paint(path, in: context)
        case .ellipse:
            paint(NSBezierPath(ovalIn: rect), in: context)
        case .highlight:
            context.setBlendMode(.multiply)
            (layer.fill ?? RGBA.yellow.withAlpha(0.45)).nsColor.setFill()
            NSBezierPath(rect: rect).fill()
            context.setBlendMode(.normal)
        case .redaction:
            (layer.fill ?? .white).nsColor.setFill()
            NSBezierPath(rect: rect).fill()
        case .line, .arrow:
            drawLine(in: context)
        case .ink:
            drawInk()
        case .image:
            drawImage(in: context)
        case .text:
            drawText(in: context)
        }
    }

    private func paint(_ path: NSBezierPath, in context: CGContext) {
        if let fill = layer.fill, fill.a > 0 {
            fill.nsColor.setFill()
            path.fill()
        }
        if let stroke = layer.stroke, stroke.a > 0, layer.lineWidth > 0 {
            stroke.nsColor.setStroke()
            path.lineWidth = CGFloat(layer.lineWidth)
            if layer.dashed {
                let pattern: [CGFloat] = [CGFloat(layer.lineWidth) * 3, CGFloat(layer.lineWidth) * 2]
                path.setLineDash(pattern, count: 2, phase: 0)
            }
            path.stroke()
        }
    }

    private func drawLine(in context: CGContext) {
        let (a, b) = layer.endpoints
        let color = (layer.stroke ?? .black).nsColor
        color.setStroke()
        color.setFill()
        let path = NSBezierPath()
        path.lineWidth = CGFloat(layer.lineWidth)
        path.lineCapStyle = .round
        if layer.dashed {
            let pattern: [CGFloat] = [CGFloat(layer.lineWidth) * 3, CGFloat(layer.lineWidth) * 2]
            path.setLineDash(pattern, count: 2, phase: 0)
        }
        path.move(to: a)
        path.line(to: b)
        path.stroke()

        guard layer.kind == .arrow else { return }
        let angle = atan2(b.y - a.y, b.x - a.x)
        let size = max(6, CGFloat(layer.lineWidth) * 4)
        let head = NSBezierPath()
        head.move(to: b)
        head.line(to: CGPoint(x: b.x - size * cos(angle - .pi / 7),
                              y: b.y - size * sin(angle - .pi / 7)))
        head.line(to: CGPoint(x: b.x - size * cos(angle + .pi / 7),
                              y: b.y - size * sin(angle + .pi / 7)))
        head.close()
        head.fill()
    }

    private func drawInk() {
        guard !layer.strokes.isEmpty else { return }
        (layer.stroke ?? .black).nsColor.setStroke()
        for stroke in layer.strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = CGFloat(layer.lineWidth)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: stroke[0])
            for point in stroke.dropFirst() { path.line(to: point) }
            path.stroke()
        }
    }

    private func drawImage(in context: CGContext) {
        guard let image = layer.image else {
            NSColor.systemGray.withAlphaComponent(0.2).setFill()
            NSBezierPath(rect: layer.bounds).fill()
            return
        }
        var proposed = layer.bounds.standardized
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return }
        context.draw(cgImage, in: aspectFit(imageSize: CGSize(width: cgImage.width, height: cgImage.height),
                                            in: layer.bounds.standardized))
    }

    private func aspectFit(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: rect.midX - size.width / 2,
                      y: rect.midY - size.height / 2,
                      width: size.width,
                      height: size.height)
    }

    private func drawText(in context: CGContext) {
        guard !layer.text.isEmpty else { return }
        if let fill = layer.fill, fill.a > 0 {
            fill.nsColor.setFill()
            NSBezierPath(rect: layer.bounds).fill()
        }
        context.textMatrix = .identity
        let attributed = layer.attributedText
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let path = CGPath(rect: layer.bounds.standardized, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)
        CTFrameDraw(frame, context)
    }

    private func drawSelectionChrome(in context: CGContext) {
        let rect = layer.bounds.standardized
        let s = max(uiScale, 0.05)
        context.saveGState()
        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(1.0 / s)
        context.setLineDash(phase: 0, lengths: [4.0 / s, 3.0 / s])
        context.stroke(rect)
        context.setLineDash(phase: 0, lengths: [])

        let side = 7.0 / s
        for handle in ResizeHandle.allCases {
            let p = handle.point(in: rect)
            let r = CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(r)
            context.setStrokeColor(NSColor.systemBlue.cgColor)
            context.setLineWidth(1.0 / s)
            context.stroke(r)
        }
        context.restoreGState()
    }
}

/// Tamaño ideal de un texto para un ancho dado (ajuste automático de alto).
enum TextMetrics {
    static func fittingHeight(for layer: Layer, width: CGFloat) -> CGFloat {
        let text = layer.text.isEmpty ? " " : layer.text
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = layer.alignment
        paragraph.lineSpacing = CGFloat(layer.lineSpacing)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: layer.font,
            .paragraphStyle: paragraph
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRangeMake(0, 0),
            nil,
            CGSize(width: width, height: .greatestFiniteMagnitude),
            nil
        )
        return ceil(size.height) + 4
    }
}
