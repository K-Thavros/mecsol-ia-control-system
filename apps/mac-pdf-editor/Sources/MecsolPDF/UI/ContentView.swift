import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            ToolPalette(workspace: workspace)
            Divider()
            content
            Divider()
            StatusBar(workspace: workspace)
        }
        .frame(minWidth: 1080, minHeight: 680)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { workspace.open(url: url) }
            }
            return true
        }
    }

    @ViewBuilder
    private var content: some View {
        if workspace.hasDocument {
            HSplitView {
                if workspace.showSidebar {
                    PageSidebar(workspace: workspace)
                        .frame(minWidth: 150, idealWidth: 190, maxWidth: 320)
                }
                EditorCanvas(workspace: workspace)
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                if workspace.showInspector {
                    InspectorPanel(workspace: workspace)
                        .frame(minWidth: 250, idealWidth: 285, maxWidth: 400)
                }
            }
        } else {
            WelcomeView(workspace: workspace)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 64, weight: .thin))
                .foregroundStyle(.secondary)
            Text("MECSOL PDF")
                .font(.largeTitle.weight(.semibold))
            Text("Visualiza y edita PDF: texto, imágenes, formas y páginas.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Abrir PDF…") { workspace.openDocument() }
                    .keyboardShortcut("o")
                Button("Documento nuevo") { workspace.newDocument() }
            }
            .controlSize(.large)
            Text("También puedes arrastrar aquí un PDF, una imagen o un proyecto .mecsolproj")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct StatusBar: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        HStack(spacing: 12) {
            if workspace.isBusy {
                ProgressView().controlSize(.small)
            }
            Text(workspace.status)
                .font(.caption)
                .lineLimit(1)
            Spacer()
            if let document = workspace.document {
                Text("Página \(workspace.currentPage + 1) de \(document.pageCount)")
                    .font(.caption.monospacedDigit())
                Text("·").foregroundStyle(.tertiary)
                Text("\(Int((workspace.canvas?.scaleFactor ?? workspace.zoom) * 100)) %")
                    .font(.caption.monospacedDigit())
                if document.isDirty {
                    Text("· sin guardar")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.4))
    }
}
