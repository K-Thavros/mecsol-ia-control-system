import AppKit
import SwiftUI

struct ToolPalette: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(EditorTool.allCases) { tool in
                    ToolButton(tool: tool,
                               isSelected: workspace.tool == tool,
                               isEnabled: workspace.hasDocument) {
                        workspace.tool = tool
                        if tool == .image { workspace.insertImageFromDisk() }
                    }
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .underPageBackgroundColor).opacity(0.35)))

            Divider().frame(height: 22)

            styleControls

            Spacer(minLength: 8)

            searchField

            Divider().frame(height: 22)

            HStack(spacing: 2) {
                Button { workspace.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("Reducir")
                Button { workspace.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("Ampliar")
                Button { workspace.zoomFitWidth() } label: { Image(systemName: "arrow.left.and.right") }
                    .help("Ajustar al ancho")
                Button { workspace.zoomFitPage() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .help("Ajustar a la página")
            }
            .disabled(!workspace.hasDocument)

            Divider().frame(height: 22)

            HStack(spacing: 2) {
                Button { workspace.showSidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                    .help("Mostrar u ocultar miniaturas")
                Button { workspace.showInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                    .help("Mostrar u ocultar el inspector")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var styleControls: some View {
        HStack(spacing: 8) {
            ColorPicker("", selection: Binding(
                get: { Color(nsColor: workspace.style.stroke.nsColor) },
                set: { workspace.style.stroke = RGBA(NSColor($0)) }
            ), supportsOpacity: true)
            .labelsHidden()
            .help("Color de trazo y texto nuevo")

            ColorPicker("", selection: Binding(
                get: { Color(nsColor: workspace.style.fill.nsColor) },
                set: { workspace.style.fill = RGBA(NSColor($0)) }
            ), supportsOpacity: true)
            .labelsHidden()
            .help("Color de relleno")

            HStack(spacing: 4) {
                Image(systemName: "lineweight").foregroundStyle(.secondary)
                Slider(value: $workspace.style.lineWidth, in: 0.5...12)
                    .frame(width: 70)
                    .help("Grosor de línea")
            }
        }
        .disabled(!workspace.hasDocument)
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar en el documento", text: $workspace.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 190)
                .onSubmit { workspace.runSearch() }
            if !workspace.searchMatches.isEmpty {
                Text("\(workspace.searchIndex + 1)/\(workspace.searchMatches.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button { workspace.previousMatch() } label: { Image(systemName: "chevron.up") }
                Button { workspace.nextMatch() } label: { Image(systemName: "chevron.down") }
            }
        }
        .disabled(!workspace.hasDocument)
    }
}

private struct ToolButton: View {
    let tool: EditorTool
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.85) : Color.clear)
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(tool.help)
    }
}
