import PDFKit
import SwiftUI

/// Puente entre SwiftUI y `EditorPDFView`.
struct EditorCanvas: NSViewRepresentable {
    @ObservedObject var workspace: Workspace

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace) }

    func makeNSView(context: Context) -> EditorPDFView {
        let view = EditorPDFView()
        view.editorDelegate = context.coordinator
        workspace.canvas = view
        context.coordinator.apply(to: view, force: true)
        return view
    }

    func updateNSView(_ view: EditorPDFView, context: Context) {
        workspace.canvas = view
        context.coordinator.apply(to: view, force: false)
    }

    final class Coordinator: NSObject, EditorPDFViewDelegate {
        let workspace: Workspace
        private var lastDocumentID: ObjectIdentifier?

        init(workspace: Workspace) {
            self.workspace = workspace
        }

        func apply(to view: EditorPDFView, force: Bool) {
            let document = workspace.document
            let identifier = document.map { ObjectIdentifier($0) }
            if force || identifier != lastDocumentID {
                lastDocumentID = identifier
                view.editorDocument = document
                view.reloadDocument()
            }
            if view.tool != workspace.tool { view.tool = workspace.tool }
            view.style = workspace.style
            if view.selectedLayer?.id != workspace.selectedLayerID {
                view.syncSelection(workspace.selectedLayer)
            }
        }

        // MARK: EditorPDFViewDelegate

        func editorView(_ view: EditorPDFView, didSelectLayer layer: Layer?) {
            DispatchQueue.main.async { [weak self] in
                self?.workspace.selectedLayerID = layer?.id
            }
        }

        func editorView(_ view: EditorPDFView, didChangePage index: Int) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.workspace.currentPage != index else { return }
                self.workspace.currentPage = index
            }
        }

        func editorViewDidEdit(_ view: EditorPDFView) {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workspace.thumbnails.invalidate(page: self.workspace.currentPage)
                self.workspace.objectWillChange.send()
            }
        }

        func editorViewRequestsImageInsert(_ view: EditorPDFView) {
            DispatchQueue.main.async { [weak self] in
                self?.workspace.insertImageFromDisk()
            }
        }
    }
}
