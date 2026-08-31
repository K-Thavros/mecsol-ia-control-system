# MECSOL PDF — editor de PDF para macOS

App nativa de macOS (SwiftUI + PDFKit) para **visualizar y editar PDF**: texto, imágenes,
formas y páginas, con un flujo de trabajo parecido al de Acrobat.

![arquitectura](https://img.shields.io/badge/macOS-13%2B-blue) ![swift](https://img.shields.io/badge/Swift-5.9-orange)

## Qué hace

**Visor**
- Vista continua con zoom (ampliar/reducir, tamaño real, ajustar a página o al ancho).
- Barra lateral de miniaturas con navegación y menú contextual por página.
- Búsqueda en todo el documento con resaltado y salto entre coincidencias.
- Impresión y exportación.

**Edición de texto**
- Herramienta *Editar texto* (⌥⌘E): haz clic sobre una línea del PDF y se sustituye por un
  cuadro de texto editable. La app extrae el contenido, la tipografía y el tamaño originales,
  y tapa la línea previa con un bloque del color del papel (se muestrea del propio PDF).
- Cuadros de texto nuevos (⌥⌘T) con edición **en línea** sobre la página (doble clic para editar).
- Fuente, tamaño, negrita/cursiva, color, alineación e interlineado desde el inspector.
- OCR con Vision para páginas escaneadas: convierte el texto reconocido en capas editables.

**Edición de imagen y objetos**
- Insertar imágenes (⌥⌘I), moverlas, redimensionarlas con tiradores, rotarlas, cambiar opacidad,
  reemplazar el archivo o restaurar su proporción original.
- Rectángulos, elipses, líneas, flechas, resaltado, dibujo a mano alzada y bloques de redacción.
- Orden de capas (traer al frente / enviar al fondo), duplicar, bloquear, borrar.
- Deshacer/rehacer en todas las operaciones.

**Páginas**
- Rotar, insertar en blanco, duplicar, mover, eliminar.
- Insertar otro PDF o añadir imágenes como páginas nuevas.

**Formatos de salida**
- `Guardar como PDF…`: PDF **aplanado** (los objetos se fusionan con el contenido de la página).
- `Guardar proyecto editable…`: paquete `.mecsolproj` con el PDF original + las capas en JSON,
  para seguir editando más adelante sin perder nada.
- Exportar páginas a PNG (200 ppp) y exportar el texto del documento a `.txt`.

## Requisitos

- macOS 13 (Ventura) o posterior.
- Xcode 15 o las *Command Line Tools* (`xcode-select --install`).

## Compilar y ejecutar

```bash
cd apps/mac-pdf-editor
./Scripts/build_app.sh          # compila y arma "build/MECSOL PDF.app"
open "build/MECSOL PDF.app"
```

Durante el desarrollo:

```bash
swift build          # compilación rápida
./Scripts/run.sh     # compila en debug, arma el bundle y lo abre
```

Si prefieres trabajar en Xcode (requiere `brew install xcodegen`):

```bash
xcodegen generate && open MecsolPDF.xcodeproj
```

> La app se firma **ad hoc**. La primera vez, si macOS la bloquea, ábrela con clic derecho → *Abrir*.

## Atajos

| Acción | Atajo |
|---|---|
| Abrir / Nuevo | ⌘O / ⌘N |
| Guardar (aplanar) / Guardar como PDF | ⌘S / ⇧⌘S |
| Guardar proyecto editable | ⌥⌘S |
| Deshacer / Rehacer | ⌘Z / ⇧⌘Z |
| Herramientas (Seleccionar, Editar texto, Texto, Imagen…) | ⌥⌘ V / E / T / I / R / O / L / A / H / P / B |
| Duplicar objeto / Eliminar objeto | ⌘D / ⌘⌫ |
| Al frente / Al fondo | ⇧⌘] / ⇧⌘[ |
| Zoom + / − / real / ajustar página / ajustar ancho | ⌘+ / ⌘− / ⌘0 / ⌘9 / ⌘8 |
| Rotar página izquierda / derecha | ⇧⌘L / ⇧⌘R |
| Mover objeto seleccionado | Flechas (⇧ = 10 pt) |
| Editar el objeto de texto seleccionado | Intro o doble clic |

## Arquitectura

```
Sources/MecsolPDF
├── App
│   ├── MecsolPDFApp.swift    Punto de entrada (SwiftUI App + NSApplicationDelegate)
│   ├── AppCommands.swift     Menús y atajos
│   └── Workspace.swift       Estado global y comandos (abrir, guardar, exportar, páginas…)
├── Core
│   ├── Model.swift           Layer (objeto editable), RGBA, EditorTool, DrawStyle
│   ├── LayerAnnotation.swift Dibujo de cada capa como PDFAnnotation (pantalla, impresión, exportación)
│   ├── EditorDocument.swift  PDF + capas + deshacer/rehacer + operaciones de página
│   ├── PDFExporter.swift     Aplanado a PDF, PNG, texto y paquete .mecsolproj
│   ├── TextTools.swift       Extracción de líneas del PDF, muestreo de fondo y OCR (Vision)
│   └── Geometry.swift        Utilidades geométricas
└── UI
    ├── ContentView.swift     Layout principal, bienvenida y barra de estado
    ├── ToolPalette.swift     Barra de herramientas, estilo, búsqueda y zoom
    ├── PageSidebar.swift     Miniaturas y acciones de página
    ├── InspectorPanel.swift  Propiedades del objeto, página y documento
    ├── EditorCanvas.swift    Puente NSViewRepresentable
    └── EditorPDFView.swift   PDFView con selección, arrastre, tiradores y edición en línea
```

**Modelo de edición.** Los cambios no se escriben en el PDF mientras editas: cada objeto es una
`Layer` en coordenadas de página (origen abajo-izquierda, unidades de 1/72") que se dibuja mediante
una `PDFAnnotation` propia. Así el zoom, la rotación de página, la impresión y el aplanado usan el
mismo código de dibujo, y el PDF original permanece intacto hasta que exportas.

## Limitaciones conocidas

- La edición de texto existente funciona por **sustitución** (se tapa la línea original y se dibuja
  una nueva encima), que es como operan la mayoría de editores de PDF: el PDF no guarda párrafos,
  sino posiciones de glifos. No hay reflujo automático del párrafo al alargar el texto.
- El muestreo del color de fondo asume papel de color uniforme junto a la línea; sobre fotografías
  o degradados conviene ajustar a mano el color del bloque en el inspector.
- El OCR necesita los modelos de Vision del sistema; sin conexión a los idiomas instalados puede
  devolver menos resultados.
- Los formularios AcroForm y las firmas digitales se conservan al abrir, pero al aplanar se
  convierten en contenido estático.
