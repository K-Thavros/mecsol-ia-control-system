import AppKit
import PDFKit
import SwiftUI

/// Caché de miniaturas por página, invalidada cuando cambia el documento.
final class ThumbnailCache: ObservableObject {
    private var images: [Int: NSImage] = [:]
    private var revision: Int = -1
    private var documentID: ObjectIdentifier?

    func image(for index: Int, document: EditorDocument, size: CGSize) -> NSImage? {
        let id = ObjectIdentifier(document)
        if revision != document.revision || documentID != id {
            images.removeAll()
            revision = document.revision
            documentID = id
        }
        if let cached = images[index] { return cached }
        guard let page = document.pdf.page(at: index) else { return nil }
        let image = page.thumbnail(of: size, for: .mediaBox)
        images[index] = image
        return image
    }

    func invalidate(page index: Int) {
        images[index] = nil
    }

    func invalidateAll() {
        images.removeAll()
    }
}

struct PageSidebar: View {
    @ObservedObject var workspace: Workspace

    private let thumbnailSize = CGSize(width: 120, height: 156)

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(pageIndices, id: \.self) { index in
                            thumbnail(index)
                                .id(index)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: workspace.currentPage) { page in
                    withAnimation { proxy.scrollTo(page, anchor: .center) }
                }
            }
            Divider()
            pageActions
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.25))
    }

    private var pageIndices: [Int] {
        guard let document = workspace.document else { return [] }
        return Array(0..<document.pageCount)
    }

    @ViewBuilder
    private func thumbnail(_ index: Int) -> some View {
        let isCurrent = index == workspace.currentPage
        Button {
            workspace.goToPage(index)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let document = workspace.document,
                       let image = workspace.thumbnails.image(for: index, document: document, size: thumbnailSize) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle().fill(Color.gray.opacity(0.2))
                    }
                }
                .frame(width: thumbnailSize.width, height: thumbnailSize.height)
                .background(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(isCurrent ? Color.accentColor : Color.black.opacity(0.15),
                                lineWidth: isCurrent ? 2.5 : 1)
                )
                Text("\(index + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rotar 90° a la izquierda") { workspace.goToPage(index); workspace.rotateCurrentPage(-90) }
            Button("Rotar 90° a la derecha") { workspace.goToPage(index); workspace.rotateCurrentPage(90) }
            Button("Duplicar página") { workspace.goToPage(index); workspace.duplicateCurrentPage() }
            Divider()
            Button("Eliminar página", role: .destructive) {
                workspace.goToPage(index)
                workspace.deleteCurrentPage()
            }
        }
    }

    private var pageActions: some View {
        HStack(spacing: 4) {
            Button { workspace.rotateCurrentPage(-90) } label: { Image(systemName: "rotate.left") }
                .help("Rotar a la izquierda")
            Button { workspace.rotateCurrentPage(90) } label: { Image(systemName: "rotate.right") }
                .help("Rotar a la derecha")
            Button { workspace.insertBlankPage() } label: { Image(systemName: "plus.rectangle") }
                .help("Insertar página en blanco")
            Button { workspace.duplicateCurrentPage() } label: { Image(systemName: "plus.square.on.square") }
                .help("Duplicar página")
            Spacer()
            Button { workspace.moveCurrentPage(by: -1) } label: { Image(systemName: "arrow.up") }
                .help("Mover página arriba")
            Button { workspace.moveCurrentPage(by: 1) } label: { Image(systemName: "arrow.down") }
                .help("Mover página abajo")
            Button { workspace.deleteCurrentPage() } label: { Image(systemName: "trash") }
                .help("Eliminar página")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .disabled(!workspace.hasDocument)
    }
}
