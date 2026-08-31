import AppKit
import PDFKit
import SwiftUI

struct InspectorPanel: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let layer = workspace.selectedLayer {
                    objectSection(layer)
                } else {
                    defaultStyleSection
                }
                Divider()
                pageSection
                Divider()
                documentSection
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Objeto seleccionado

    @ViewBuilder
    private func objectSection(_ layer: Layer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: layer.kind.symbol)
                Text(layer.kind.displayName).font(.headline)
                Spacer()
                Toggle(isOn: boolBinding(get: { $0.locked }, set: { $0.locked = $1 })) {
                    Image(systemName: layer.locked ? "lock" : "lock.open")
                }
                .toggleStyle(.button)
                .help("Bloquear posición")
            }

            geometryGrid(layer)

            sliderRow("Opacidad", value: doubleBinding(get: { $0.opacity }, set: { $0.opacity = $1 }), range: 0.05...1)
            sliderRow("Rotación", value: doubleBinding(get: { $0.rotation }, set: { $0.rotation = $1 }), range: -180...180, format: "%.0f°")

            if layer.kind.isTextual { textControls(layer) }
            if layer.kind == .image { imageControls(layer) }
            if [.rectangle, .ellipse, .line, .arrow, .ink, .highlight, .redaction].contains(layer.kind) {
                shapeControls(layer)
            }

            HStack(spacing: 6) {
                Button("Duplicar") { workspace.duplicateSelection() }
                Button("Al frente") { workspace.bringToFront() }
                Button("Al fondo") { workspace.sendToBack() }
                Spacer()
                Button(role: .destructive) { workspace.deleteSelection() } label: {
                    Image(systemName: "trash")
                }
            }
            .controlSize(.small)
        }
    }

    private func geometryGrid(_ layer: Layer) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                numberField("X", doubleBinding(get: { Double($0.bounds.minX) },
                                               set: { $0.bounds.origin.x = CGFloat($1) }))
                numberField("Y", doubleBinding(get: { Double($0.bounds.minY) },
                                               set: { $0.bounds.origin.y = CGFloat($1) }))
            }
            HStack(spacing: 8) {
                numberField("Ancho", doubleBinding(get: { Double($0.bounds.width) },
                                                   set: { $0.bounds.size.width = max(CGFloat($1), 2) }))
                numberField("Alto", doubleBinding(get: { Double($0.bounds.height) },
                                                  set: { $0.bounds.size.height = max(CGFloat($1), 2) }))
            }
        }
    }

    @ViewBuilder
    private func textControls(_ layer: Layer) -> some View {
        Divider()
        Text("Texto").font(.subheadline.weight(.semibold))

        TextEditor(text: textBinding())
            .font(.system(size: 12))
            .frame(height: 78)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.3)))

        Picker("Fuente", selection: stringBinding(get: { $0.fontName }, set: { $0.fontName = $1 })) {
            ForEach(fontNames, id: \.self) { name in
                Text(name).tag(name)
            }
        }
        .labelsHidden()

        HStack(spacing: 8) {
            numberField("Tamaño", doubleBinding(get: { $0.fontSize }, set: { $0.fontSize = max($1, 1) }))
            ColorPicker("", selection: colorBinding(get: { $0.textColor }, set: { $0.textColor = $1 }))
                .labelsHidden()
                .help("Color del texto")
            Button { toggleTrait(.boldFontMask) } label: { Image(systemName: "bold") }
            Button { toggleTrait(.italicFontMask) } label: { Image(systemName: "italic") }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        Picker("", selection: Binding<Int>(
            get: { workspace.selectedLayer?.alignmentRaw ?? 0 },
            set: { value in apply("Alineación") { $0.alignmentRaw = value } }
        )) {
            Image(systemName: "text.alignleft").tag(NSTextAlignment.left.rawValue)
            Image(systemName: "text.aligncenter").tag(NSTextAlignment.center.rawValue)
            Image(systemName: "text.alignright").tag(NSTextAlignment.right.rawValue)
            Image(systemName: "text.justify").tag(NSTextAlignment.justified.rawValue)
        }
        .pickerStyle(.segmented)
        .labelsHidden()

        sliderRow("Interlineado", value: doubleBinding(get: { $0.lineSpacing }, set: { $0.lineSpacing = $1 }), range: 0...20, format: "%.1f")
    }

    @ViewBuilder
    private func shapeControls(_ layer: Layer) -> some View {
        Divider()
        Text("Trazo y relleno").font(.subheadline.weight(.semibold))
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Relleno").font(.caption).foregroundStyle(.secondary)
                ColorPicker("", selection: colorBinding(get: { $0.fill ?? RGBA.clear }, set: { $0.fill = $1 }))
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Trazo").font(.caption).foregroundStyle(.secondary)
                ColorPicker("", selection: colorBinding(get: { $0.stroke ?? RGBA.clear }, set: { $0.stroke = $1 }))
                    .labelsHidden()
            }
            Spacer()
        }
        sliderRow("Grosor", value: doubleBinding(get: { $0.lineWidth }, set: { $0.lineWidth = $1 }), range: 0...20, format: "%.1f")
        if layer.kind == .rectangle {
            sliderRow("Esquinas", value: doubleBinding(get: { $0.cornerRadius }, set: { $0.cornerRadius = $1 }), range: 0...40, format: "%.0f")
        }
        Toggle("Línea discontinua", isOn: boolBinding(get: { $0.dashed }, set: { $0.dashed = $1 }))
            .controlSize(.small)
    }

    @ViewBuilder
    private func imageControls(_ layer: Layer) -> some View {
        Divider()
        Text("Imagen").font(.subheadline.weight(.semibold))
        HStack {
            Button("Reemplazar…") { replaceImage() }
            Button("Proporción original") { restoreAspectRatio() }
        }
        .controlSize(.small)
    }

    // MARK: - Estilo predeterminado

    private var defaultStyleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Estilo de las herramientas").font(.headline)
            Text("Se aplica a los objetos nuevos.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trazo").font(.caption).foregroundStyle(.secondary)
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: workspace.style.stroke.nsColor) },
                        set: { workspace.style.stroke = RGBA(NSColor($0)) })).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Relleno").font(.caption).foregroundStyle(.secondary)
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: workspace.style.fill.nsColor) },
                        set: { workspace.style.fill = RGBA(NSColor($0)) })).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Resaltado").font(.caption).foregroundStyle(.secondary)
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: workspace.style.highlightColor.nsColor) },
                        set: { workspace.style.highlightColor = RGBA(NSColor($0)) })).labelsHidden()
                }
                Spacer()
            }
            HStack {
                Text("Tamaño de texto").font(.caption).foregroundStyle(.secondary)
                Spacer()
                TextField("", value: $workspace.style.fontSize, format: .number)
                    .frame(width: 56)
            }
            Picker("Fuente", selection: $workspace.style.fontName) {
                ForEach(fontNames, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        }
    }

    // MARK: - Página y documento

    private var pageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Página \(workspace.currentPage + 1)").font(.headline)
            HStack(spacing: 6) {
                Button { workspace.rotateCurrentPage(-90) } label: { Image(systemName: "rotate.left") }
                Button { workspace.rotateCurrentPage(90) } label: { Image(systemName: "rotate.right") }
                Button { workspace.insertBlankPage() } label: { Image(systemName: "plus.rectangle") }
                Button { workspace.duplicateCurrentPage() } label: { Image(systemName: "plus.square.on.square") }
                Button(role: .destructive) { workspace.deleteCurrentPage() } label: { Image(systemName: "trash") }
            }
            .controlSize(.small)
            Button {
                workspace.runOCROnCurrentPage()
            } label: {
                Label("Reconocer texto (OCR)", systemImage: "text.viewfinder")
            }
            .controlSize(.small)
            .disabled(workspace.isBusy)
            if let document = workspace.document {
                Text("\(document.layers(onPage: workspace.currentPage).count) objeto(s) en esta página")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var documentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Documento").font(.headline)
            if let document = workspace.document {
                Text(document.displayName).font(.caption).lineLimit(2)
                Text("\(document.pageCount) páginas · \(document.layers.count) objetos")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("Insertar PDF…") { workspace.appendPDF() }
                Button("Imágenes…") { workspace.insertImagesAsPages() }
            }
            .controlSize(.small)
            HStack(spacing: 6) {
                Button("Exportar PNG") { workspace.exportImages() }
                Button("Exportar texto") { workspace.exportText() }
            }
            .controlSize(.small)
        }
    }

    // MARK: - Utilidades

    private var fontNames: [String] {
        var names = NSFontManager.shared.availableFontFamilies.sorted()
        if let current = workspace.selectedLayer?.fontName, !names.contains(current) {
            names.insert(current, at: 0)
        }
        return names
    }

    private func apply(_ actionName: String, _ body: @escaping (Layer) -> Void) {
        guard let document = workspace.document, let layer = workspace.selectedLayer else { return }
        document.mutate(layer, actionName: actionName, body)
        workspace.layerDidChange(layer)
        workspace.thumbnails.invalidate(page: layer.pageIndex)
    }

    private func doubleBinding(get: @escaping (Layer) -> Double,
                               set: @escaping (Layer, Double) -> Void) -> Binding<Double> {
        Binding(
            get: { workspace.selectedLayer.map(get) ?? 0 },
            set: { value in apply("Modificar objeto") { set($0, value) } }
        )
    }

    private func boolBinding(get: @escaping (Layer) -> Bool,
                             set: @escaping (Layer, Bool) -> Void) -> Binding<Bool> {
        Binding(
            get: { workspace.selectedLayer.map(get) ?? false },
            set: { value in apply("Modificar objeto") { set($0, value) } }
        )
    }

    private func stringBinding(get: @escaping (Layer) -> String,
                               set: @escaping (Layer, String) -> Void) -> Binding<String> {
        Binding(
            get: { workspace.selectedLayer.map(get) ?? "" },
            set: { value in apply("Modificar objeto") { set($0, value) } }
        )
    }

    private func textBinding() -> Binding<String> {
        Binding(
            get: { workspace.selectedLayer?.text ?? "" },
            set: { value in apply("Editar texto") { $0.text = value } }
        )
    }

    private func colorBinding(get: @escaping (Layer) -> RGBA,
                              set: @escaping (Layer, RGBA) -> Void) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: (workspace.selectedLayer.map(get) ?? .black).nsColor) },
            set: { value in apply("Cambiar color") { set($0, RGBA(NSColor(value))) } }
        )
    }

    private func numberField(_ title: String, _ binding: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
            TextField("", value: binding, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 52)
        }
    }

    private func sliderRow(_ title: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
                           format: String = "%.2f") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func toggleTrait(_ trait: NSFontTraitMask) {
        guard let layer = workspace.selectedLayer else { return }
        let manager = NSFontManager.shared
        let current = layer.font
        let updated = manager.traits(of: current).contains(trait)
            ? manager.convert(current, toNotHaveTrait: trait)
            : manager.convert(current, toHaveTrait: trait)
        apply("Cambiar tipografía") { $0.fontName = updated.fontName }
    }

    private func replaceImage() {
        guard workspace.selectedLayer != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        apply("Reemplazar imagen") { layer in
            layer.imageData = data
            layer.cachedImage = nil
        }
    }

    private func restoreAspectRatio() {
        guard let layer = workspace.selectedLayer, let image = layer.image, image.size.height > 0 else { return }
        let ratio = image.size.width / image.size.height
        apply("Ajustar proporción") { target in
            let height = target.bounds.width / max(ratio, 0.01)
            target.bounds = CGRect(x: target.bounds.minX,
                                   y: target.bounds.maxY - height,
                                   width: target.bounds.width,
                                   height: height)
        }
    }
}
