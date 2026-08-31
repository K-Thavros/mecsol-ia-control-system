#!/usr/bin/env bash
# Compila y ejecuta la app en modo depuración.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
CONFIG=debug "$ROOT/Scripts/build_app.sh"
open "$ROOT/build/MECSOL PDF.app"
