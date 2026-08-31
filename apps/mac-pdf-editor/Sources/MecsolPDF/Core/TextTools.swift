import AppKit
import PDFKit
import Vision

/// Utilidades para leer el texto existente del PDF y convertirlo en capas editables.
enum TextTools {

    struct ExtractedLine {
        var text: String
        var bounds: CGRect
        var font: NSFont
        var color: NSColor
    }

    /// Devuelve la línea de texto del PDF situada bajo el punto indicado (coordenadas de página).
    static func line(at point: CGPoint, on page: PDFPage) -> ExtractedLine? {
        guard let selection = page.selectionForLine(at: point) else { return nil }
        let text = selection.string ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let bounds = selection.bounds(for: page)
        guard bounds.width > 0.5, bounds.height > 0.5 else { return nil }

        var font = NSFont(name: "Helvetica", size: max(bounds.height * 0.78, 6))
            ?? NSFont.systemFont(ofSize: max(bounds.height * 0.78, 6))
        var color = NSColor.black

        if let attributed = selection.attributedString, attributed.length > 0 {
            let attributes = attributed.attributes(at: 0, effectiveRange: nil)
            if let extracted = attributes[.font] as? NSFont { font = extracted }
            if let extracted = attributes[.foregroundColor] as? NSColor { color = extracted }
        }
        return ExtractedLine(text: text, bounds: bounds, font: font, color: color)
    }

    /// Bloque completo (párrafo) alrededor de un punto: une líneas contiguas.
    static func block(at point: CGPoint, on page: PDFPage) -> [ExtractedLine] {
        guard let first = line(at: point, on: page) else { return [] }
        var result = [first]
        var probe = CGPoint(x: point.x, y: first.bounds.minY - first.bounds.height * 0.6)
        var guardCounter = 0
        while guardCounter < 60, let next = line(at: probe, on: page) {
            guardCounter += 1
            guard abs(next.bounds.height - first.bounds.height) < first.bounds.height * 0.4,
                  next.bounds.minY < result[result.count - 1].bounds.minY else { break }
            result.append(next)
            probe = CGPoint(x: point.x, y: next.bounds.minY - next.bounds.height * 0.6)
        }
        return result
    }

    /// Construye las capas que sustituyen una línea del PDF: un bloque que la tapa
    /// más un cuadro de texto editable con el mismo contenido y tipografía.
    static func replacementLayers(for line: ExtractedLine,
                                  pageIndex: Int,
                                  page: PDFPage) -> (cover: Layer, text: Layer) {
        let padded = line.bounds.insetBy(dx: -1.5, dy: -1.5)

        let cover = Layer(kind: .redaction, pageIndex: pageIndex, bounds: padded)
        cover.name = "Fondo de texto"
        cover.fill = RGBA(sampleBackground(around: line.bounds, on: page))

        let text = Layer(kind: .text, pageIndex: pageIndex, bounds: padded)
        text.text = line.text
        text.fontName = line.font.fontName
        text.fontSize = Double(line.font.pointSize)
        text.textColor = RGBA(line.color)
        text.name = "Texto editado"
        // El marco del texto se ajusta al alto real de la fuente para que la línea
        // base coincida aproximadamente con la original.
        let height = TextMetrics.fittingHeight(for: text, width: padded.width)
        text.bounds = CGRect(x: padded.minX,
                             y: padded.maxY - height,
                             width: padded.width,
                             height: height)
        return (cover, text)
    }

    /// Color medio del papel junto al texto, para que el bloque que lo tapa no cante.
    static func sampleBackground(around rect: CGRect, on page: PDFPage) -> NSColor {
        guard page.rotation % 360 == 0 else { return .white }
        let side = 4
        let origin = CGPoint(x: rect.minX - 6, y: rect.midY - 2)
        guard let context = CGContext(data: nil,
                                      width: side,
                                      height: side,
                                      bitsPerComponent: 8,
                                      bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return .white }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.translateBy(x: -origin.x, y: -origin.y)
        page.draw(with: .mediaBox, to: context)

        guard let raw = context.data else { return .white }
        let pointer = raw.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var r = 0, g = 0, b = 0
        for index in 0..<(side * side) {
            r += Int(pointer[index * 4])
            g += Int(pointer[index * 4 + 1])
            b += Int(pointer[index * 4 + 2])
        }
        let count = Double(side * side) * 255.0
        return NSColor(srgbRed: CGFloat(Double(r) / count),
                       green: CGFloat(Double(g) / count),
                       blue: CGFloat(Double(b) / count),
                       alpha: 1)
    }

    // MARK: - OCR (páginas escaneadas)

    /// Reconoce el texto de una página escaneada y devuelve capas de texto colocadas
    /// sobre cada línea detectada.
    static func recognizeText(on page: PDFPage,
                              pageIndex: Int,
                              languages: [String] = ["es-ES", "en-US"]) -> [Layer] {
        guard let image = PDFExporter.renderImage(page: page, scale: 300.0 / 72.0) else { return [] }
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("OCR falló: \(error.localizedDescription)")
            return []
        }

        let media = page.bounds(for: .mediaBox)
        var layers: [Layer] = []
        let observations = (request.results ?? []).compactMap { $0 as? VNRecognizedTextObservation }
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let box = observation.boundingBox // normalizado, origen abajo-izquierda
            let rect = CGRect(x: media.minX + box.minX * media.width,
                              y: media.minY + box.minY * media.height,
                              width: box.width * media.width,
                              height: box.height * media.height)
            guard rect.width > 2, rect.height > 2 else { continue }
            let layer = Layer(kind: .text, pageIndex: pageIndex, bounds: rect)
            layer.text = candidate.string
            layer.fontSize = Double(max(rect.height * 0.82, 5))
            layer.fontName = "Helvetica"
            layer.name = "OCR"
            layers.append(layer)
        }
        return layers
    }
}
