import SwiftUI

/// Menús de la barra superior.
struct AppCommands: Commands {
    let workspace: Workspace

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nuevo documento") { workspace.newDocument() }
                .keyboardShortcut("n", modifiers: .command)
            Button("Abrir…") { workspace.openDocument() }
                .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Guardar") { workspace.save() }
                .keyboardShortcut("s", modifiers: .command)
            Button("Guardar como PDF…") { workspace.saveAsPDF() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Guardar proyecto editable…") { workspace.saveProjectAs() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Divider()
            Button("Exportar páginas como PNG…") { workspace.exportImages() }
            Button("Exportar texto…") { workspace.exportText() }
            Divider()
            Button("Imprimir…") { workspace.printDocument() }
                .keyboardShortcut("p", modifiers: .command)
        }

        CommandGroup(replacing: .undoRedo) {
            Button("Deshacer") { workspace.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button("Rehacer") { workspace.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Duplicar objeto") { workspace.duplicateSelection() }
                .keyboardShortcut("d", modifiers: .command)
            Button("Eliminar objeto") { workspace.deleteSelection() }
                .keyboardShortcut(.delete, modifiers: .command)
            Button("Traer al frente") { workspace.bringToFront() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Enviar al fondo") { workspace.sendToBack() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }

        CommandMenu("Herramientas") {
            ForEach(EditorTool.allCases) { tool in
                Button(tool.title) {
                    workspace.tool = tool
                    if tool == .image { workspace.insertImageFromDisk() }
                }
                .keyboardShortcut(KeyEquivalent(shortcutKey(for: tool)), modifiers: [.command, .option])
            }
            Divider()
            Button("Reconocer texto de la página (OCR)") { workspace.runOCROnCurrentPage() }
        }

        CommandMenu("Página") {
            Button("Rotar 90° a la izquierda") { workspace.rotateCurrentPage(-90) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Rotar 90° a la derecha") { workspace.rotateCurrentPage(90) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Insertar página en blanco") { workspace.insertBlankPage() }
            Button("Duplicar página") { workspace.duplicateCurrentPage() }
            Button("Insertar PDF…") { workspace.appendPDF() }
            Button("Insertar imágenes como páginas…") { workspace.insertImagesAsPages() }
            Divider()
            Button("Subir página") { workspace.moveCurrentPage(by: -1) }
            Button("Bajar página") { workspace.moveCurrentPage(by: 1) }
            Button("Eliminar página") { workspace.deleteCurrentPage() }
        }

        CommandGroup(after: .sidebar) {
            Button("Ampliar") { workspace.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Reducir") { workspace.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Tamaño real") { workspace.zoomActualSize() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Ajustar a la página") { workspace.zoomFitPage() }
                .keyboardShortcut("9", modifiers: .command)
            Button("Ajustar al ancho") { workspace.zoomFitWidth() }
                .keyboardShortcut("8", modifiers: .command)
            Divider()
            Button("Miniaturas") { workspace.showSidebar.toggle() }
            Button("Inspector") { workspace.showInspector.toggle() }
        }
    }

    private func shortcutKey(for tool: EditorTool) -> Character {
        switch tool {
        case .select:    return "v"
        case .editText:  return "e"
        case .text:      return "t"
        case .image:     return "i"
        case .rectangle: return "r"
        case .ellipse:   return "o"
        case .line:      return "l"
        case .arrow:     return "a"
        case .highlight: return "h"
        case .ink:       return "p"
        case .redaction: return "b"
        }
    }
}
