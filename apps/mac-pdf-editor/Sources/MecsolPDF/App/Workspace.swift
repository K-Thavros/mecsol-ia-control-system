import AppKit
import Combine
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Estado global de la aplicación: documento abierto, herramienta activa,
/// selección, zoom y todos los comandos de menú.
final class Workspace: ObservableObject {
    static let shared = Workspace()

    @Published var document: EditorDocument?
    @Published var tool: EditorTool = .select
    @Published var selectedLayerID: UUID?
    @Published var currentPage: Int = 0
    @Published var zoom: CGFloat = 1
    @Published var style = DrawStyle()
    @Published var showSidebar = true
    @Published var showInspector = true
    @Published var status: String = "Abre un PDF para empezar"
    @Published var searchText: String = ""
    @Published var searchMatches: [PDFSelection] = []
    @Published var searchIndex: Int = 0
    @Published var isBusy = false

    /// Vista de edición activa (la crea `EditorCanvas`).
    weak var canvas: EditorPDFView?

    /// Miniaturas de las páginas (compartidas con la barra lateral).
    let thumbnails = ThumbnailCache()

    private var documentObserver: AnyCancellable?

    private init() {}

    // MARK: - Derivados

    var selectedLayer: Layer? {
        guard let id = selectedLayerID else { return nil }
        return document?.layers.first { $0.id == id }
    }

    var hasDocument: Bool { document != nil }

    var windowTitle: String {
        guard let document else { return "MECSOL PDF" }
        return document.displayName + (document.isDirty ? " — editado" : "")
    }

    // MARK: - Ciclo de vida del documento

    func setDocument(_ new: EditorDocument?) {
        document = new
        selectedLayerID = nil
        currentPage = 0
        searchMatches = []
        searchIndex = 0
        thumbnails.invalidateAll()
        documentObserver = new?.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        if let new {
            status = "\(new.pageCount) página(s) · \(new.displayName)"
        } else {
            status = "Abre un PDF para empezar"
        }
    }

    func newDocument() {
        guard confirmDiscardChanges() else { return }
        setDocument(EditorDocument.blank())
        status = "Documento nuevo"
    }

    func openDocument() {
        guard confirmDiscardChanges() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "Selecciona un PDF, una imagen o un proyecto .mecsolproj"
        var types: [UTType] = [.pdf, .png, .jpeg, .tiff, .heic]
        if let project = UTType(filenameExtension: ProjectFile.fileExtension) {
            types.append(project)
        }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func open(url: URL) {
        if url.pathExtension.lowercased() == ProjectFile.fileExtension {
            do {
                let document = try ProjectFile.open(url)
                setDocument(document)
                status = "Proyecto abierto: \(url.lastPathComponent)"
            } catch {
                present(error: error)
            }
            return
        }

        if url.pathExtension.lowercased() == "pdf" {
            guard let document = EditorDocument(contentsOf: url) else {
                present(message: "No se pudo abrir el PDF.", info: url.lastPathComponent)
                return
            }
            setDocument(document)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            status = "\(document.pageCount) página(s) · \(url.lastPathComponent)"
            return
        }

        // Imagen suelta: se convierte en un PDF de una página.
        if let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
            let pdf = PDFDocument()
            pdf.insert(page, at: 0)
            setDocument(EditorDocument(pdf: pdf))
            status = "Imagen importada: \(url.lastPathComponent)"
            return
        }
        present(message: "Formato no compatible.", info: url.lastPathComponent)
    }

    // MARK: - Guardar / exportar

    func save() {
        guard let document else { return }
        if let projectURL = document.projectURL {
            do {
                try ProjectFile.save(document, to: projectURL)
                status = "Proyecto guardado"
                objectWillChange.send()
            } catch {
                present(error: error)
            }
            return
        }
        guard let url = document.fileURL else {
            saveAsPDF()
            return
        }
        if !document.layers.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Guardar cambios en el PDF"
            alert.informativeText = """
            Los objetos añadidos se fusionarán con el contenido de \(url.lastPathComponent) \
            y dejarán de ser editables por separado. Puedes guardar un proyecto editable en su lugar.
            """
            alert.addButton(withTitle: "Fusionar y guardar")
            alert.addButton(withTitle: "Guardar proyecto…")
            alert.addButton(withTitle: "Cancelar")
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: saveProjectAs(); return
            default: return
            }
        }
        writeFlattened(to: url)
    }

    func saveAsPDF() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (document.fileURL?.deletingPathExtension().lastPathComponent ?? "Documento") + " editado.pdf"
        panel.message = "Exportar PDF con los cambios aplicados"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeFlattened(to: url)
        document.fileURL = url
    }

    private func writeFlattened(to url: URL) {
        guard let document else { return }
        do {
            try PDFExporter.writeFlattened(document, to: url)
            document.isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            status = "Guardado en \(url.lastPathComponent)"
            objectWillChange.send()
        } catch {
            present(error: error)
        }
    }

    func saveProject() {
        guard let document else { return }
        guard let url = document.projectURL else {
            saveProjectAs()
            return
        }
        do {
            try ProjectFile.save(document, to: url)
            status = "Proyecto guardado"
            objectWillChange.send()
        } catch {
            present(error: error)
        }
    }

    func saveProjectAs() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (document.fileURL?.deletingPathExtension().lastPathComponent ?? "Proyecto")
            + "." + ProjectFile.fileExtension
        panel.message = "Guardar proyecto editable (PDF original + capas)"
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != ProjectFile.fileExtension {
            url = url.appendingPathExtension(ProjectFile.fileExtension)
        }
        do {
            try ProjectFile.save(document, to: url)
            status = "Proyecto guardado en \(url.lastPathComponent)"
            objectWillChange.send()
        } catch {
            present(error: error)
        }
    }

    func exportImages() {
        guard let document else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Exportar aquí"
        panel.message = "Carpeta de destino para las imágenes (PNG a 200 ppp)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PDFExporter.exportImages(document, to: url)
            status = "Imágenes exportadas"
        } catch {
            present(error: error)
        }
    }

    func exportText() {
        guard let document else { return }
        let panel = NSSavePanel()
        allowPlainText(on: panel)
        panel.nameFieldStringValue = "texto.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PDFExporter.plainText(of: document).write(to: url, atomically: true, encoding: .utf8)
            status = "Texto exportado"
        } catch {
            present(error: error)
        }
    }

    private func allowPlainText(on panel: NSSavePanel) {
        panel.allowedContentTypes = [.plainText]
    }

    func printDocument() {
        guard let canvas else { return }
        let info = NSPrintInfo.shared
        guard let operation = canvas.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return }
        operation.run()
    }

    // MARK: - Edición

    func deleteSelection() {
        guard let document, let layer = selectedLayer else { return }
        document.remove(layer)
        selectedLayerID = nil
        canvas?.reloadOverlay()
    }

    func duplicateSelection() {
        guard let document, let layer = selectedLayer else { return }
        let copy = document.duplicate(layer)
        selectedLayerID = copy.id
        canvas?.reloadOverlay()
    }

    func bringToFront() {
        guard let document, let layer = selectedLayer else { return }
        document.bringToFront(layer)
        canvas?.reloadOverlay()
    }

    func sendToBack() {
        guard let document, let layer = selectedLayer else { return }
        document.sendToBack(layer)
        canvas?.reloadOverlay()
    }

    func layerDidChange(_ layer: Layer) {
        document?.refresh(layer)
        document?.refreshPage(layer.pageIndex)
        thumbnails.invalidate(page: layer.pageIndex)
        canvas?.reloadOverlay()
        objectWillChange.send()
    }

    func undo() {
        guard let document, document.undoManager.canUndo else { return }
        document.undoManager.undo()
        selectedLayerID = nil
        document.rebuildAnnotations()
        canvas?.reloadOverlay()
        objectWillChange.send()
    }

    func redo() {
        guard let document, document.undoManager.canRedo else { return }
        document.undoManager.redo()
        selectedLayerID = nil
        document.rebuildAnnotations()
        canvas?.reloadOverlay()
        objectWillChange.send()
    }

    func insertImageFromDisk() {
        guard let document else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .gif, .bmp]
        panel.message = "Elige la imagen a insertar"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let image = NSImage(contentsOf: url),
              let data = try? Data(contentsOf: url),
              let page = document.pdf.page(at: currentPage) else { return }

        let media = page.bounds(for: .mediaBox)
        let maxWidth = media.width * 0.5
        let scale = min(1, maxWidth / max(image.size.width, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let bounds = CGRect(x: media.midX - size.width / 2,
                            y: media.midY - size.height / 2,
                            width: size.width,
                            height: size.height)
        let layer = Layer(kind: .image, pageIndex: currentPage, bounds: bounds)
        layer.imageData = data
        layer.name = url.lastPathComponent
        document.add(layer, actionName: "Insertar imagen")
        selectedLayerID = layer.id
        tool = .select
        canvas?.reloadOverlay()
        status = "Imagen insertada"
    }

    func runOCROnCurrentPage() {
        guard let document, let page = document.pdf.page(at: currentPage) else { return }
        isBusy = true
        status = "Reconociendo texto…"
        let index = currentPage
        DispatchQueue.global(qos: .userInitiated).async {
            let layers = TextTools.recognizeText(on: page, pageIndex: index)
            DispatchQueue.main.async {
                for layer in layers { document.add(layer, actionName: "Reconocer texto (OCR)") }
                self.isBusy = false
                self.canvas?.reloadOverlay()
                self.status = layers.isEmpty ? "No se detectó texto" : "\(layers.count) líneas reconocidas"
            }
        }
    }

    // MARK: - Páginas

    func rotateCurrentPage(_ degrees: Int) {
        document?.rotatePage(at: currentPage, by: degrees)
        canvas?.reloadOverlay()
    }

    func deleteCurrentPage() {
        guard let document, document.pageCount > 1 else { return }
        document.deletePage(at: currentPage)
        currentPage = min(currentPage, document.pageCount - 1)
        canvas?.reloadDocument()
    }

    func insertBlankPage() {
        guard let document else { return }
        document.insertBlankPage(at: currentPage + 1)
        canvas?.reloadDocument()
        goToPage(currentPage + 1)
    }

    func duplicateCurrentPage() {
        guard let document else { return }
        document.duplicatePage(at: currentPage)
        canvas?.reloadDocument()
    }

    func moveCurrentPage(by offset: Int) {
        guard let document else { return }
        let destination = currentPage + offset
        guard destination >= 0, destination < document.pageCount else { return }
        document.movePage(from: currentPage, to: destination)
        canvas?.reloadDocument()
        goToPage(destination)
    }

    func appendPDF() {
        guard let document else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "PDF a insertar después de la página actual"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        document.insertPages(from: url, at: currentPage + 1)
        canvas?.reloadDocument()
        status = "Páginas insertadas"
    }

    func insertImagesAsPages() {
        guard let document else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.message = "Imágenes que se añadirán como páginas nuevas"
        guard panel.runModal() == .OK else { return }
        var cursor = currentPage + 1
        for url in panel.urls {
            guard let image = NSImage(contentsOf: url) else { continue }
            document.insertImageAsPage(image, at: cursor)
            cursor += 1
        }
        canvas?.reloadDocument()
    }

    func goToPage(_ index: Int) {
        guard let document, index >= 0, index < document.pageCount else { return }
        currentPage = index
        canvas?.goToPage(index)
    }

    // MARK: - Zoom

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, 0.1), 8)
        canvas?.applyZoom(zoom)
    }

    func zoomIn()  { setZoom(zoom * 1.25) }
    func zoomOut() { setZoom(zoom / 1.25) }
    func zoomActualSize() { setZoom(1) }
    func zoomFitPage() { canvas?.fitPage(); zoom = canvas?.scaleFactor ?? zoom }
    func zoomFitWidth() { canvas?.fitWidth(); zoom = canvas?.scaleFactor ?? zoom }

    // MARK: - Búsqueda

    func runSearch() {
        guard let document, !searchText.isEmpty else {
            searchMatches = []
            canvas?.highlightedSelections = nil
            return
        }
        let matches = document.pdf.findString(searchText, withOptions: [.caseInsensitive, .diacriticInsensitive])
        searchMatches = matches
        searchIndex = 0
        for match in matches { match.color = NSColor.systemYellow.withAlphaComponent(0.5) }
        canvas?.highlightedSelections = matches.isEmpty ? nil : matches
        status = matches.isEmpty ? "Sin coincidencias" : "\(matches.count) coincidencias"
        showMatch(at: 0)
    }

    func nextMatch() {
        guard !searchMatches.isEmpty else { return }
        showMatch(at: (searchIndex + 1) % searchMatches.count)
    }

    func previousMatch() {
        guard !searchMatches.isEmpty else { return }
        showMatch(at: (searchIndex - 1 + searchMatches.count) % searchMatches.count)
    }

    private func showMatch(at index: Int) {
        guard !searchMatches.isEmpty, let canvas else { return }
        searchIndex = index
        let match = searchMatches[index]
        canvas.setCurrentSelection(match, animate: true)
        canvas.go(to: match)
        if let page = match.pages.first, let document {
            currentPage = document.pdf.index(for: page)
        }
    }

    // MARK: - Utilidades

    func confirmDiscardChanges() -> Bool {
        guard let document, document.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Hay cambios sin guardar"
        alert.informativeText = "Si continúas se perderán los cambios de \(document.displayName)."
        alert.addButton(withTitle: "Descartar")
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func present(error: Error) {
        present(message: "Se produjo un error", info: error.localizedDescription)
    }

    func present(message: String, info: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: "Aceptar")
        alert.runModal()
    }
}
