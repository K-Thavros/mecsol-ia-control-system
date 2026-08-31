import AppKit
import Combine
import PDFKit

extension Layer {
    /// Copia todas las propiedades editables desde otra capa (usado por deshacer/rehacer).
    func restore(from other: Layer) {
        kind = other.kind
        pageIndex = other.pageIndex
        bounds = other.bounds
        rotation = other.rotation
        opacity = other.opacity
        locked = other.locked
        name = other.name
        fill = other.fill
        stroke = other.stroke
        lineWidth = other.lineWidth
        dashed = other.dashed
        cornerRadius = other.cornerRadius
        text = other.text
        fontName = other.fontName
        fontSize = other.fontSize
        textColor = other.textColor
        alignmentRaw = other.alignmentRaw
        lineSpacing = other.lineSpacing
        if imageData != other.imageData {
            imageData = other.imageData
            cachedImage = nil
        }
        strokes = other.strokes
    }
}

/// Documento en edición: el PDF original + las capas superpuestas.
final class EditorDocument: ObservableObject {
    @Published private(set) var pdf: PDFDocument
    @Published private(set) var layers: [Layer] = []
    @Published var isDirty: Bool = false
    /// Se incrementa cuando cambia la estructura del PDF (páginas) para refrescar la UI.
    @Published private(set) var revision: Int = 0

    var fileURL: URL?
    var projectURL: URL?

    let undoManager = UndoManager()
    private var annotations: [UUID: LayerAnnotation] = [:]

    var uiScale: CGFloat = 1 {
        didSet { annotations.values.forEach { $0.uiScale = uiScale } }
    }

    init(pdf: PDFDocument, fileURL: URL? = nil, layers: [Layer] = []) {
        self.pdf = pdf
        self.fileURL = fileURL
        self.layers = layers
        undoManager.levelsOfUndo = 100
        rebuildAnnotations()
    }

    convenience init?(contentsOf url: URL) {
        guard let doc = PDFDocument(url: url) else { return nil }
        self.init(pdf: doc, fileURL: url)
    }

    static func blank(pageSize: CGSize = CGSize(width: 612, height: 792)) -> EditorDocument {
        let document = PDFDocument()
        if let page = EditorDocument.makeBlankPage(size: pageSize) {
            document.insert(page, at: 0)
        }
        return EditorDocument(pdf: document)
    }

    var pageCount: Int { pdf.pageCount }

    var displayName: String {
        projectURL?.deletingPathExtension().lastPathComponent
            ?? fileURL?.lastPathComponent
            ?? "Documento sin título"
    }

    func bump() {
        revision &+= 1
        objectWillChange.send()
    }

    // MARK: - Capas

    func layers(onPage index: Int) -> [Layer] {
        layers.filter { $0.pageIndex == index }
    }

    func annotation(for layer: Layer) -> LayerAnnotation? {
        annotations[layer.id]
    }

    func topmostLayer(at point: CGPoint, page index: Int) -> Layer? {
        for layer in layers.reversed() where layer.pageIndex == index && !layer.locked {
            if layer.bounds.standardized.insetBy(dx: -2, dy: -2).contains(point) { return layer }
        }
        return nil
    }

    func add(_ layer: Layer, actionName: String = "Añadir objeto") {
        layers.append(layer)
        attach(layer)
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.remove(layer, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        objectWillChange.send()
    }

    func remove(_ layer: Layer, actionName: String = "Eliminar objeto") {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers.remove(at: index)
        detach(layer)
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.insert(layer, at: index, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        objectWillChange.send()
    }

    func insert(_ layer: Layer, at index: Int, actionName: String = "Añadir objeto") {
        let clamped = min(max(index, 0), layers.count)
        layers.insert(layer, at: clamped)
        rebuildAnnotations()
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.remove(layer, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        objectWillChange.send()
    }

    /// Modifica una capa registrando el cambio para deshacer/rehacer.
    func mutate(_ layer: Layer, actionName: String, _ body: (Layer) -> Void) {
        let snapshot = layer.copyLayer()
        body(layer)
        registerRestore(layer, to: snapshot, actionName: actionName)
        refresh(layer)
    }

    /// Variante para arrastres: el snapshot se toma antes de empezar el gesto.
    func finishInteractiveEdit(_ layer: Layer, snapshot: Layer, actionName: String) {
        registerRestore(layer, to: snapshot, actionName: actionName)
        refresh(layer)
    }

    private func registerRestore(_ layer: Layer, to snapshot: Layer, actionName: String) {
        undoManager.registerUndo(withTarget: self) { document in
            let current = layer.copyLayer()
            layer.restore(from: snapshot)
            document.registerRestore(layer, to: current, actionName: actionName)
            document.refresh(layer)
            document.objectWillChange.send()
        }
        undoManager.setActionName(actionName)
        isDirty = true
    }

    /// Vuelve a montar las anotaciones de una página conservando el orden de capas.
    /// Necesario cuando cambia el *contenido* (texto, color, imagen) y no la geometría.
    func refreshPage(_ index: Int) {
        guard let page = pdf.page(at: index) else { return }
        for annotation in page.annotations where annotation is LayerAnnotation {
            page.removeAnnotation(annotation)
        }
        for layer in layers where layer.pageIndex == index {
            guard let annotation = annotations[layer.id] else { continue }
            annotation.syncBounds()
            page.addAnnotation(annotation)
        }
    }

    func refresh(_ layer: Layer) {
        guard let annotation = annotations[layer.id] else { return }
        if annotation.page !== pdf.page(at: layer.pageIndex) {
            rebuildAnnotations()
            return
        }
        annotation.syncBounds()
        isDirty = true
    }

    func duplicate(_ layer: Layer) -> Layer {
        let copy = layer.copyLayer()
        copy.bounds = copy.bounds.offsetBy(dx: 12, dy: -12)
        add(copy, actionName: "Duplicar objeto")
        return copy
    }

    func bringToFront(_ layer: Layer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }), index != layers.count - 1 else { return }
        layers.remove(at: index)
        layers.append(layer)
        reorderFinished(layer, previousIndex: index)
    }

    func sendToBack(_ layer: Layer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }), index != 0 else { return }
        layers.remove(at: index)
        layers.insert(layer, at: 0)
        reorderFinished(layer, previousIndex: index)
    }

    private func reorderFinished(_ layer: Layer, previousIndex: Int) {
        rebuildAnnotations()
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            guard let current = document.layers.firstIndex(where: { $0.id == layer.id }) else { return }
            document.layers.remove(at: current)
            document.layers.insert(layer, at: min(previousIndex, document.layers.count))
            document.rebuildAnnotations()
            document.objectWillChange.send()
        }
        undoManager.setActionName("Reordenar objeto")
        objectWillChange.send()
    }

    // MARK: - Sincronización con PDFKit

    func rebuildAnnotations() {
        for index in 0..<pdf.pageCount {
            guard let page = pdf.page(at: index) else { continue }
            for annotation in page.annotations where annotation is LayerAnnotation {
                page.removeAnnotation(annotation)
            }
        }
        annotations.removeAll()
        for layer in layers { attach(layer) }
    }

    private func attach(_ layer: Layer) {
        guard let page = pdf.page(at: layer.pageIndex) else { return }
        let annotation = LayerAnnotation(layer: layer)
        annotation.uiScale = uiScale
        page.addAnnotation(annotation)
        annotations[layer.id] = annotation
    }

    private func detach(_ layer: Layer) {
        guard let annotation = annotations[layer.id] else { return }
        annotation.page?.removeAnnotation(annotation)
        annotations[layer.id] = nil
    }

    func setSelected(_ layer: Layer?) {
        for (id, annotation) in annotations {
            let selected = (id == layer?.id)
            if annotation.isSelected != selected {
                annotation.isSelected = selected
                annotation.refresh()
            }
        }
    }

    func setExporting(_ exporting: Bool) {
        for annotation in annotations.values {
            annotation.isExporting = exporting
            annotation.shouldDisplay = true
        }
    }

    // MARK: - Operaciones de página

    static func makeBlankPage(size: CGSize) -> PDFPage? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: size)
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)
    }

    /// Reasigna los índices de página de las capas tras una operación estructural.
    private func remapLayers(_ transform: (Int) -> Int?) {
        var survivors: [Layer] = []
        for layer in layers {
            if let newIndex = transform(layer.pageIndex) {
                layer.pageIndex = newIndex
                survivors.append(layer)
            }
        }
        layers = survivors
        rebuildAnnotations()
    }

    func rotatePage(at index: Int, by degrees: Int) {
        guard let page = pdf.page(at: index) else { return }
        page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.rotatePage(at: index, by: -degrees)
        }
        undoManager.setActionName("Rotar página")
        bump()
    }

    func deletePage(at index: Int) {
        guard pdf.pageCount > 1, let page = pdf.page(at: index) else { return }
        let removedLayers = layers.filter { $0.pageIndex == index }.map { $0.copyLayer() }
        pdf.removePage(at: index)
        remapLayers { current in
            if current == index { return nil }
            return current > index ? current - 1 : current
        }
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.insertPage(page, at: index, restoring: removedLayers)
        }
        undoManager.setActionName("Eliminar página")
        bump()
    }

    func insertPage(_ page: PDFPage, at index: Int, restoring restored: [Layer] = []) {
        let clamped = min(max(index, 0), pdf.pageCount)
        pdf.insert(page, at: clamped)
        remapLayers { current in current >= clamped ? current + 1 : current }
        for layer in restored {
            layer.pageIndex = clamped
            layers.append(layer)
        }
        rebuildAnnotations()
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.deletePage(at: clamped)
        }
        undoManager.setActionName("Insertar página")
        bump()
    }

    func insertBlankPage(at index: Int) {
        let size = pdf.page(at: min(index, pdf.pageCount - 1))?.bounds(for: .mediaBox).size
            ?? CGSize(width: 612, height: 792)
        guard let page = EditorDocument.makeBlankPage(size: size) else { return }
        insertPage(page, at: index)
    }

    func duplicatePage(at index: Int) {
        guard let page = pdf.page(at: index)?.copy() as? PDFPage else { return }
        let copies = layers.filter { $0.pageIndex == index }.map { $0.copyLayer() }
        insertPage(page, at: index + 1, restoring: copies)
    }

    func movePage(from source: Int, to destination: Int) {
        guard source != destination,
              source >= 0, source < pdf.pageCount,
              destination >= 0, destination < pdf.pageCount,
              let page = pdf.page(at: source) else { return }
        pdf.removePage(at: source)
        pdf.insert(page, at: destination)
        remapLayers { current in
            if current == source { return destination }
            if source < destination {
                return (current > source && current <= destination) ? current - 1 : current
            } else {
                return (current >= destination && current < source) ? current + 1 : current
            }
        }
        isDirty = true
        undoManager.registerUndo(withTarget: self) { document in
            document.movePage(from: destination, to: source)
        }
        undoManager.setActionName("Mover página")
        bump()
    }

    /// Añade todas las páginas de otro PDF a partir de `index`.
    func insertPages(from url: URL, at index: Int) {
        guard let other = PDFDocument(url: url) else { return }
        var cursor = index
        for i in 0..<other.pageCount {
            guard let page = other.page(at: i)?.copy() as? PDFPage else { continue }
            insertPage(page, at: cursor)
            cursor += 1
        }
    }

    /// Crea una página nueva a partir de una imagen.
    func insertImageAsPage(_ image: NSImage, at index: Int) {
        guard let page = PDFPage(image: image) else { return }
        insertPage(page, at: index)
    }
}
