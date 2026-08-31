import AppKit
import PDFKit

protocol EditorPDFViewDelegate: AnyObject {
    func editorView(_ view: EditorPDFView, didSelectLayer layer: Layer?)
    func editorView(_ view: EditorPDFView, didChangePage index: Int)
    func editorViewDidEdit(_ view: EditorPDFView)
    func editorViewRequestsImageInsert(_ view: EditorPDFView)
}

/// `PDFView` con edición directa sobre la página: selección, arrastre,
/// redimensionado, creación de objetos y edición de texto en línea.
final class EditorPDFView: PDFView, NSTextViewDelegate {

    weak var editorDelegate: EditorPDFViewDelegate?
    var editorDocument: EditorDocument? {
        didSet { drag = .none }
    }
    var tool: EditorTool = .select {
        didSet { commitTextEditing() }
    }
    var style = DrawStyle()

    private enum Drag {
        case none
        case move(layer: Layer, start: CGPoint, origin: CGRect, snapshot: Layer)
        case resize(layer: Layer, handle: ResizeHandle, start: CGPoint, origin: CGRect, snapshot: Layer)
        case create(layer: Layer, anchor: CGPoint)
        case ink(layer: Layer)
    }

    private var drag: Drag = .none
    private var textEditor: NSTextView?
    private var editingLayer: Layer?
    private var editingSnapshot: Layer?
    private var isCommittingText = false

    // MARK: - Configuración

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonSetup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonSetup()
    }

    private func commonSetup() {
        displayMode = .singlePageContinuous
        displayDirection = .vertical
        autoScales = true
        backgroundColor = NSColor.windowBackgroundColor
        pageShadowsEnabled = true
        NotificationCenter.default.addObserver(self,
                                              selector: #selector(scaleChanged),
                                              name: Notification.Name.PDFViewScaleChanged,
                                              object: self)
        NotificationCenter.default.addObserver(self,
                                              selector: #selector(pageChanged),
                                              name: Notification.Name.PDFViewPageChanged,
                                              object: self)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var acceptsFirstResponder: Bool { true }

    @objc private func scaleChanged() {
        commitTextEditing()
        editorDocument?.uiScale = scaleFactor
        reloadOverlay()
    }

    @objc private func pageChanged() {
        guard let editorDocument, let page = currentPage else { return }
        editorDelegate?.editorView(self, didChangePage: editorDocument.pdf.index(for: page))
    }

    // MARK: - API para SwiftUI

    func reloadDocument() {
        commitTextEditing()
        guard let editorDocument else {
            document = nil
            return
        }
        editorDocument.rebuildAnnotations()
        document = editorDocument.pdf
        editorDocument.uiScale = scaleFactor
        reloadOverlay()
    }

    func reloadOverlay() {
        editorDocument?.uiScale = scaleFactor
        needsDisplay = true
        documentView?.needsDisplay = true
    }

    func syncSelection(_ layer: Layer?) {
        editorDocument?.setSelected(layer)
        reloadOverlay()
    }

    func goToPage(_ index: Int) {
        guard let page = editorDocument?.pdf.page(at: index) else { return }
        go(to: page)
    }

    func applyZoom(_ value: CGFloat) {
        autoScales = false
        scaleFactor = value
    }

    func fitPage() {
        autoScales = true
    }

    func fitWidth() {
        autoScales = false
        guard let page = self.currentPage ?? editorDocument?.pdf.page(at: 0) else { return }
        let width = page.bounds(for: displayBox).width
        guard width > 1 else { return }
        scaleFactor = max((bounds.width - 32) / width, 0.1)
    }

    // MARK: - Ratón

    private func pageLocation(of event: NSEvent) -> (PDFPage, Int, CGPoint)? {
        guard let editorDocument else { return nil }
        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let page = self.page(for: viewPoint, nearest: true) else { return nil }
        let index = editorDocument.pdf.index(for: page)
        return (page, index, convert(viewPoint, to: page))
    }

    override func mouseDown(with event: NSEvent) {
        commitTextEditing()
        guard let editorDocument, let (page, pageIndex, point) = pageLocation(of: event) else {
            super.mouseDown(with: event)
            return
        }
        editorDelegate?.editorView(self, didChangePage: pageIndex)

        switch tool {
        case .select:
            selectMouseDown(point: point, pageIndex: pageIndex, event: event)

        case .editText:
            replaceExistingText(at: point, page: page, pageIndex: pageIndex)

        case .text:
            let bounds = CGRect(x: point.x, y: point.y - 20, width: 240, height: 24)
            let layer = makeLayer(kind: .text, pageIndex: pageIndex, bounds: bounds)
            editorDocument.add(layer, actionName: "Añadir texto")
            select(layer)
            beginTextEditing(layer)

        case .image:
            editorDelegate?.editorViewRequestsImageInsert(self)

        case .ink:
            let layer = makeLayer(kind: .ink, pageIndex: pageIndex,
                                  bounds: CGRect(origin: point, size: .zero))
            layer.strokes = [[point]]
            editorDocument.add(layer, actionName: "Dibujar")
            select(layer)
            drag = .ink(layer: layer)

        default:
            guard let kind = tool.layerKind else { break }
            let layer = makeLayer(kind: kind, pageIndex: pageIndex,
                                  bounds: CGRect(origin: point, size: .zero))
            if kind.usesEndpoints { layer.setEndpoints(point, point) }
            editorDocument.add(layer, actionName: "Añadir \(kind.displayName)")
            select(layer)
            drag = .create(layer: layer, anchor: point)
        }
    }

    private func selectMouseDown(point: CGPoint, pageIndex: Int, event: NSEvent) {
        guard let editorDocument else { return }

        if let current = selectedLayer, current.pageIndex == pageIndex, !current.locked {
            if let handle = handle(at: point, for: current) {
                drag = .resize(layer: current, handle: handle, start: point,
                               origin: current.bounds.standardized, snapshot: current.copyLayer())
                return
            }
            if current.bounds.standardized.contains(point), event.clickCount >= 2, current.kind.isTextual {
                beginTextEditing(current)
                return
            }
        }

        if let hit = editorDocument.topmostLayer(at: point, page: pageIndex) {
            select(hit)
            if event.clickCount >= 2 && hit.kind.isTextual {
                beginTextEditing(hit)
            } else {
                drag = .move(layer: hit, start: point,
                             origin: hit.bounds.standardized, snapshot: hit.copyLayer())
            }
            return
        }

        select(nil)
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (_, _, point) = pageLocation(of: event) else {
            super.mouseDragged(with: event)
            return
        }
        switch drag {
        case .none:
            super.mouseDragged(with: event)

        case let .move(layer, start, origin, snapshot):
            let dx = point.x - start.x
            let dy = point.y - start.y
            if layer.kind.usesEndpoints {
                let (a, b) = snapshot.endpoints
                layer.setEndpoints(CGPoint(x: a.x + dx, y: a.y + dy),
                                   CGPoint(x: b.x + dx, y: b.y + dy))
            } else if layer.kind == .ink {
                layer.strokes = snapshot.strokes.map { stroke in
                    stroke.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
                }
                layer.recomputeInkBounds()
            } else {
                layer.bounds = origin.offsetBy(dx: dx, dy: dy)
            }
            refresh(layer)

        case let .resize(layer, handle, start, origin, snapshot):
            let dx = point.x - start.x
            let dy = point.y - start.y
            var rect = handle.resized(origin, dx: dx, dy: dy)
            rect.size.width = max(rect.size.width, 4)
            rect.size.height = max(rect.size.height, 4)
            layer.bounds = rect
            if layer.kind.usesEndpoints {
                layer.strokes = [[CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)]]
            } else if layer.kind == .ink {
                layer.strokes = Geometry.rescale(snapshot.strokes, from: origin, to: rect)
            }
            refresh(layer)

        case let .create(layer, anchor):
            if layer.kind.usesEndpoints {
                layer.setEndpoints(anchor, point)
            } else {
                layer.bounds = CGRect(x: min(anchor.x, point.x),
                                      y: min(anchor.y, point.y),
                                      width: abs(point.x - anchor.x),
                                      height: abs(point.y - anchor.y))
            }
            refresh(layer)

        case let .ink(layer):
            if layer.strokes.isEmpty { layer.strokes = [[point]] } else { layer.strokes[0].append(point) }
            layer.recomputeInkBounds()
            refresh(layer)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let editorDocument else {
            super.mouseUp(with: event)
            return
        }
        switch drag {
        case .none:
            super.mouseUp(with: event)

        case let .move(layer, _, _, snapshot):
            editorDocument.finishInteractiveEdit(layer, snapshot: snapshot, actionName: "Mover objeto")

        case let .resize(layer, _, _, _, snapshot):
            editorDocument.finishInteractiveEdit(layer, snapshot: snapshot, actionName: "Redimensionar objeto")

        case let .create(layer, _):
            let rect = layer.bounds.standardized
            if rect.width < 3 && rect.height < 3 {
                editorDocument.remove(layer)
                select(nil)
            } else {
                refresh(layer)
            }

        case let .ink(layer):
            if (layer.strokes.first?.count ?? 0) < 2 {
                editorDocument.remove(layer)
                select(nil)
            }
        }
        drag = .none
        editorDelegate?.editorViewDidEdit(self)
        reloadOverlay()
    }

    // MARK: - Teclado

    override func keyDown(with event: NSEvent) {
        guard let editorDocument, let layer = selectedLayer else {
            super.keyDown(with: event)
            return
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: // Retroceso / Suprimir
            editorDocument.remove(layer)
            select(nil)
            reloadOverlay()
        case 123: nudge(layer, dx: -step, dy: 0)
        case 124: nudge(layer, dx: step, dy: 0)
        case 125: nudge(layer, dx: 0, dy: -step)
        case 126: nudge(layer, dx: 0, dy: step)
        case 36, 76: // Intro
            if layer.kind.isTextual { beginTextEditing(layer) }
        case 53: // Esc
            select(nil)
            reloadOverlay()
        default:
            super.keyDown(with: event)
        }
    }

    private func nudge(_ layer: Layer, dx: CGFloat, dy: CGFloat) {
        guard let editorDocument else { return }
        editorDocument.mutate(layer, actionName: "Mover objeto") { target in
            target.bounds = target.bounds.offsetBy(dx: dx, dy: dy)
            if target.kind.usesEndpoints {
                let (a, b) = target.endpoints
                target.strokes = [[CGPoint(x: a.x + dx, y: a.y + dy), CGPoint(x: b.x + dx, y: b.y + dy)]]
            }
            if target.kind == .ink {
                target.strokes = target.strokes.map { $0.map { CGPoint(x: $0.x + dx, y: $0.y + dy) } }
            }
        }
        reloadOverlay()
        editorDelegate?.editorViewDidEdit(self)
    }

    // MARK: - Menú contextual

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let editorDocument, let (_, pageIndex, point) = pageLocation(of: event) else {
            return super.menu(for: event)
        }
        if let hit = editorDocument.topmostLayer(at: point, page: pageIndex) {
            select(hit)
            let menu = NSMenu()
            if hit.kind.isTextual {
                menu.addItem(withTitle: "Editar texto", action: #selector(contextEditText), keyEquivalent: "")
            }
            menu.addItem(withTitle: "Duplicar", action: #selector(contextDuplicate), keyEquivalent: "")
            menu.addItem(withTitle: "Traer al frente", action: #selector(contextBringFront), keyEquivalent: "")
            menu.addItem(withTitle: "Enviar al fondo", action: #selector(contextSendBack), keyEquivalent: "")
            menu.addItem(NSMenuItem.separator())
            menu.addItem(withTitle: "Eliminar", action: #selector(contextDelete), keyEquivalent: "")
            menu.items.forEach { $0.target = self }
            return menu
        }
        return super.menu(for: event)
    }

    @objc private func contextEditText() {
        if let layer = selectedLayer { beginTextEditing(layer) }
    }

    @objc private func contextDuplicate() {
        guard let editorDocument, let layer = selectedLayer else { return }
        select(editorDocument.duplicate(layer))
        reloadOverlay()
    }

    @objc private func contextBringFront() {
        guard let editorDocument, let layer = selectedLayer else { return }
        editorDocument.bringToFront(layer)
        reloadOverlay()
    }

    @objc private func contextSendBack() {
        guard let editorDocument, let layer = selectedLayer else { return }
        editorDocument.sendToBack(layer)
        reloadOverlay()
    }

    @objc private func contextDelete() {
        guard let editorDocument, let layer = selectedLayer else { return }
        editorDocument.remove(layer)
        select(nil)
        reloadOverlay()
    }

    // MARK: - Texto existente del PDF

    private func replaceExistingText(at point: CGPoint, page: PDFPage, pageIndex: Int) {
        guard let editorDocument else { return }
        guard let line = TextTools.line(at: point, on: page) else {
            NSSound.beep()
            return
        }
        let replacement = TextTools.replacementLayers(for: line, pageIndex: pageIndex, page: page)
        editorDocument.add(replacement.cover, actionName: "Editar texto del PDF")
        editorDocument.add(replacement.text, actionName: "Editar texto del PDF")
        select(replacement.text)
        beginTextEditing(replacement.text)
    }

    // MARK: - Edición de texto en línea

    func beginTextEditing(_ layer: Layer) {
        guard let editorDocument,
              let page = editorDocument.pdf.page(at: layer.pageIndex),
              let container = documentView else { return }
        commitTextEditing()

        let viewRect = convert(layer.bounds.standardized, from: page)
        let frame = convert(viewRect, to: container).insetBy(dx: -3, dy: -3)

        let textView = NSTextView(frame: frame)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = true
        textView.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.96)
        textView.textColor = layer.textColor.nsColor
        textView.font = NSFont(name: layer.fontName, size: max(CGFloat(layer.fontSize) * scaleFactor, 2))
            ?? NSFont.systemFont(ofSize: max(CGFloat(layer.fontSize) * scaleFactor, 2))
        textView.alignment = layer.alignment
        textView.string = layer.text
        textView.textContainerInset = NSSize(width: 1, height: 1)
        textView.delegate = self
        textView.wantsLayer = true
        textView.layer?.borderColor = NSColor.systemBlue.cgColor
        textView.layer?.borderWidth = 1

        editorDocument.annotation(for: layer)?.shouldDisplay = false
        editingLayer = layer
        editingSnapshot = layer.copyLayer()
        textEditor = textView
        container.addSubview(textView)
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
        reloadOverlay()
    }

    @discardableResult
    func commitTextEditing() -> Bool {
        guard !isCommittingText,
              let textView = textEditor,
              let layer = editingLayer,
              let editorDocument else { return false }
        isCommittingText = true
        defer { isCommittingText = false }

        let newText = textView.string
        textEditor = nil
        editingLayer = nil
        textView.removeFromSuperview()
        editorDocument.annotation(for: layer)?.shouldDisplay = true

        if newText != layer.text {
            let snapshot = editingSnapshot ?? layer.copyLayer()
            layer.text = newText
            let width = max(layer.bounds.width, 12)
            let height = max(TextMetrics.fittingHeight(for: layer, width: width), 10)
            layer.bounds = CGRect(x: layer.bounds.minX,
                                  y: layer.bounds.maxY - height,
                                  width: width,
                                  height: height)
            editorDocument.finishInteractiveEdit(layer, snapshot: snapshot, actionName: "Editar texto")
            editorDocument.refreshPage(layer.pageIndex)
        }
        editingSnapshot = nil

        if layer.kind == .text && layer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            editorDocument.remove(layer)
            select(nil)
        }
        reloadOverlay()
        editorDelegate?.editorViewDidEdit(self)
        window?.makeFirstResponder(self)
        return true
    }

    func textDidEndEditing(_ notification: Notification) {
        commitTextEditing()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitTextEditing()
            return true
        }
        return false
    }

    // MARK: - Auxiliares

    var selectedLayer: Layer? {
        guard let editorDocument else { return nil }
        return editorDocument.layers.first { editorDocument.annotation(for: $0)?.isSelected == true }
    }

    private func select(_ layer: Layer?) {
        editorDocument?.setSelected(layer)
        editorDelegate?.editorView(self, didSelectLayer: layer)
        reloadOverlay()
    }

    private func handle(at point: CGPoint, for layer: Layer) -> ResizeHandle? {
        let rect = layer.bounds.standardized
        let tolerance = max(6.0 / max(scaleFactor, 0.05), 2)
        for handle in ResizeHandle.allCases {
            let p = handle.point(in: rect)
            if abs(p.x - point.x) <= tolerance && abs(p.y - point.y) <= tolerance { return handle }
        }
        return nil
    }

    private func refresh(_ layer: Layer) {
        editorDocument?.annotation(for: layer)?.syncBounds()
        reloadOverlay()
    }

    private func makeLayer(kind: LayerKind, pageIndex: Int, bounds: CGRect) -> Layer {
        let layer = Layer(kind: kind, pageIndex: pageIndex, bounds: bounds)
        layer.lineWidth = style.lineWidth
        switch kind {
        case .rectangle, .ellipse:
            layer.fill = style.fill
            layer.stroke = style.stroke
        case .line, .arrow:
            layer.stroke = style.stroke
            layer.lineWidth = max(style.lineWidth, 1)
        case .ink:
            layer.stroke = style.stroke
            layer.lineWidth = max(style.lineWidth, 1.5)
        case .highlight:
            layer.fill = style.highlightColor
        case .redaction:
            layer.fill = style.redactionColor
        case .text:
            layer.fontName = style.fontName
            layer.fontSize = style.fontSize
            layer.textColor = style.textColor
        case .image:
            break
        }
        return layer
    }
}

extension EditorTool {
    /// Tipo de capa que genera la herramienta (nil si no crea objetos).
    var layerKind: LayerKind? {
        switch self {
        case .text:      return .text
        case .image:     return .image
        case .rectangle: return .rectangle
        case .ellipse:   return .ellipse
        case .line:      return .line
        case .arrow:     return .arrow
        case .highlight: return .highlight
        case .ink:       return .ink
        case .redaction: return .redaction
        case .select, .editText: return nil
        }
    }
}
