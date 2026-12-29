#!/bin/bash
# Puts the app made by build-app.sh in /Applications, replacing the old one,
# and opens it. Usage: Scripts/install.sh
#
# The order matters. macOS asks the widgets' process which widgets exist only
# once per version, as soon as the new app shows up, and that process outlives
# the app. If the old one is still there it answers with the old list, and new
# widgets never reach the gallery. So it ends after the old app is gone, when
# macOS can't start it again, and before the new one arrives.
set -euo pipefail

SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/dist/Nebula.app"
APP="${NEBULA_INSTALL_DIR:-/Applications}/Nebula.app"

[ -d "$SOURCE" ] || { echo "Falta gerar o app: ./Scripts/build-app.sh"; exit 1; }
codesign --verify --deep --strict "$SOURCE"

MAIN="^$APP/Contents/MacOS/Nebula"
WIDGETS="^$APP/Contents/PlugIns/NebulaWidgets.appex/"
pkill -f "$MAIN" || true
for _ in $(seq 50); do pgrep -f "$MAIN" >/dev/null || break; sleep 0.1; done
if pgrep -f "$MAIN" >/dev/null; then echo "O Nebula não fechou. Feche com ⌘Q e tente de novo."; exit 1; fi

rm -rf "$APP"
# -9: macOS keeps it suspended, and a suspended process ignores a polite request.
pkill -9 -f "$WIDGETS" || true
for _ in $(seq 20); do pgrep -f "$WIDGETS" >/dev/null || break; sleep 0.1; done
cp -R "$SOURCE" "$APP"
open "$APP"
echo "==> Instalado: $APP"
