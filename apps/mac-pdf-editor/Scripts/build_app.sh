#!/usr/bin/env bash
# Compila MecsolPDF y arma el bundle .app listo para usar en macOS.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP_NAME="MECSOL PDF"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

if ! command -v swift >/dev/null 2>&1; then
  echo "error: no se encontró 'swift'. Instala Xcode o las Command Line Tools." >&2
  exit 1
fi

echo "==> Compilando ($CONFIG)…"
cd "$ROOT"
swift build -c "$CONFIG"

BIN="$(swift build -c "$CONFIG" --show-bin-path)/MecsolPDF"
if [[ ! -x "$BIN" ]]; then
  echo "error: no se generó el binario en $BIN" >&2
  exit 1
fi

echo "==> Armando $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MecsolPDF"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

# Firma ad-hoc: suficiente para ejecutarla localmente.
codesign --force --sign - "$APP" >/dev/null 2>&1 || \
  echo "aviso: no se pudo firmar la app (se puede abrir igual con clic derecho > Abrir)."

echo "==> Listo: $APP"
echo "    Ábrela con:  open \"$APP\""
