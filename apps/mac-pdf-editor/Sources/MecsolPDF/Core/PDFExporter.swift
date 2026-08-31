import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Exportación y guardado del documento.
enum PDFExporter {

    // MARK: - Aplanado

    /// Genera un PDF nuevo con las capas fusionadas dentro del contenido de cada página.
    static func flattenedData(for document: EditorDocument) -> Data? {
        let pdf = document.pdf
        guard pdf.pageCount > 0 else { return nil }

        document.setExporting(true)
        defer { document.setExporting(false) }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else { return nil }

        for index in 0..<pdf.pageCount {
            guard let page = pdf.page(at: index) else { continue }
            let media = page.bounds(for: .mediaBox)
            let rotated = abs(page.rotation) % 180 == 90
            var box = CGRect(origin: .zero,
                             size: rotated ? CGSize(width: media.height, height: media.width) : media.size)
            let boxData = NSData(bytes: &box, length: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            context.saveGState()
            page.transform(context, for: .mediaBox)
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Escribe el PDF aplanado en disco.
    @discardableResult
    static func writeFlattened(_ document: EditorDocument, to url: URL) throws -> URL {
        guard let data = flattenedData(for: document) else {
            throw ExportError.renderFailed
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    /// PDF base (sin las capas del editor), para guardar el proyecto.
    static func baseDocumentData(for document: EditorDocument) -> Data? {
        let pdf = document.pdf
        for index in 0..<pdf.pageCount {
            guard let page = pdf.page(at: index) else { continue }
            for annotation in page.annotations where annotation is LayerAnnotation {
                page.removeAnnotation(annotation)
            }
        }
        let data = pdf.dataRepresentation()
        document.rebuildAnnotations()
        return data
    }

    // MARK: - Imágenes

    static func renderImage(page: PDFPage, scale: CGFloat) -> NSImage? {
        let media = page.bounds(for: .mediaBox)
        let rotated = abs(page.rotation) % 180 == 90
        let logical = rotated ? CGSize(width: media.height, height: media.width) : media.size
        let pixelWidth = Int((logical.width * scale).rounded())
        let pixelHeight = Int((logical.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0,
              let context = CGContext(data: nil,
                                      width: pixelWidth,
                                      height: pixelHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.scaleBy(x: scale, y: scale)
        context.saveGState()
        page.transform(context, for: .mediaBox)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()

        guard let cgImage = context.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: logical)
    }

    static func exportImages(_ document: EditorDocument,
                             to directory: URL,
                             dpi: CGFloat = 200,
                             type: UTType = .png) throws {
        document.setExporting(true)
        defer { document.setExporting(false) }
        let scale = dpi / 72.0
        let base = document.fileURL?.deletingPathExtension().lastPathComponent ?? "pagina"
        for index in 0..<document.pdf.pageCount {
            guard let page = document.pdf.page(at: index),
                  let image = renderImage(page: page, scale: scale),
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { continue }
            let format: NSBitmapImageRep.FileType = (type == .jpeg) ? .jpeg : .png
            let properties: [NSBitmapImageRep.PropertyKey: Any] = (format == .jpeg)
                ? [.compressionFactor: 0.9]
                : [:]
            guard let data = rep.representation(using: format, properties: properties) else { continue }
            let name = String(format: "%@-%03d.%@", base, index + 1, format == .jpeg ? "jpg" : "png")
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    // MARK: - Texto

    static func plainText(of document: EditorDocument) -> String {
        var chunks: [String] = []
        for index in 0..<document.pdf.pageCount {
            let pageText = document.pdf.page(at: index)?.string ?? ""
            let overlays = document.layers(onPage: index)
                .filter { $0.kind == .text && !$0.text.isEmpty }
                .map { $0.text }
            chunks.append("--- Página \(index + 1) ---\n" + pageText + (overlays.isEmpty ? "" : "\n" + overlays.joined(separator: "\n")))
        }
        return chunks.joined(separator: "\n\n")
    }

    enum ExportError: LocalizedError {
        case renderFailed
        case invalidProject

        var errorDescription: String? {
            switch self {
            case .renderFailed:  return "No se pudo generar el PDF de salida."
            case .invalidProject: return "El proyecto está dañado o es de una versión incompatible."
            }
        }
    }
}

// MARK: - Proyecto editable (.mecsolproj)

/// Paquete de carpeta que conserva el PDF original y las capas por separado,
/// de modo que la edición sigue siendo reversible.
enum ProjectFile {
    static let fileExtension = "mecsolproj"
    private static let pdfName = "base.pdf"
    private static let layersName = "layers.json"
    private static let currentVersion = 1

    private struct Payload: Codable {
        var version: Int
        var layers: [Layer]
    }

    static func save(_ document: EditorDocument, to url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)

        guard let pdfData = PDFExporter.baseDocumentData(for: document) else {
            throw PDFExporter.ExportError.renderFailed
        }
        try pdfData.write(to: url.appendingPathComponent(pdfName), options: .atomic)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload = Payload(version: currentVersion, layers: document.layers)
        try encoder.encode(payload).write(to: url.appendingPathComponent(layersName), options: .atomic)

        document.projectURL = url
        document.isDirty = false
    }

    static func open(_ url: URL) throws -> EditorDocument {
        let pdfURL = url.appendingPathComponent(pdfName)
        let layersURL = url.appendingPathComponent(layersName)
        guard let pdf = PDFDocument(url: pdfURL) else {
            throw PDFExporter.ExportError.invalidProject
        }
        let payload = try JSONDecoder().decode(Payload.self, from: Data(contentsOf: layersURL))
        let document = EditorDocument(pdf: pdf, fileURL: nil, layers: payload.layers)
        document.projectURL = url
        document.isDirty = false
        return document
    }
}
