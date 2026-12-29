#!/bin/bash
# Builds the Swift package and packages it as a double-clickable Nebula.app.
# Usage: Scripts/build-app.sh [debug|release]
set -euo pipefail

CONFIG="${1:-release}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Building ($CONFIG)…"
swift build -c "$CONFIG"

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/Nebula"
APP_DIR="$ROOT_DIR/dist/Nebula.app"

echo "==> Packaging $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Nebula"
cp "$ROOT_DIR/Scripts/Info.plist" "$APP_DIR/Contents/Info.plist"
# The permission questions macOS asks, in each language. The folders also tell
# macOS which languages the app has.
cp -R "$ROOT_DIR/Scripts/pt-BR.lproj" "$ROOT_DIR/Scripts/en.lproj" "$APP_DIR/Contents/Resources/"
if [ -f "$ROOT_DIR/Assets/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

echo "==> Building widget extension"
# WidgetKit extensions are their own sandboxed binary inside the app's
# PlugIns folder. SwiftPM can't produce an .appex, so it's compiled directly
# with swiftc, sharing the few app files the widgets need.
APPEX_DIR="$APP_DIR/Contents/PlugIns/NebulaWidgets.appex"
mkdir -p "$APPEX_DIR/Contents/MacOS"
if [ "$CONFIG" = "release" ]; then OPT="-O"; else OPT="-Onone"; fi
# -e _NSExtensionMain: extensions must start in Foundation's extension
# entry point (what Xcode sets for every extension target), not the
# Swift-generated main — otherwise ExtensionFoundation's ExtensionMain is
# never set up and the widget traps at launch.
# The buttons in the widgets are App Intents, and macOS only finds those
# through a description that Xcode makes from what the compiler extracts here.
INTENTS_DIR="$(mktemp -d)"
echo '["AppIntent"]' > "$INTENTS_DIR/protocols.json"
WIDGET_TARGET="$(uname -m)-apple-macos26.0"
xcrun swiftc -parse-as-library -application-extension -swift-version 5 $OPT -wmo -module-name NebulaWidgets \
    -emit-const-values-path "$INTENTS_DIR/widgets.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$INTENTS_DIR/protocols.json" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -target "$WIDGET_TARGET" -sdk "$(xcrun --show-sdk-path)" \
    "$ROOT_DIR/Widgets/NebulaWidgets.swift" \
    "$ROOT_DIR"/Sources/Nebula/Language/*.swift \
    "$ROOT_DIR/Sources/Nebula/Support/SharedStore.swift" \
    "$ROOT_DIR/Sources/Nebula/Support/DiskSpace.swift" \
    "$ROOT_DIR/Sources/Nebula/Models/PowerSchedule.swift" \
    "$ROOT_DIR/Sources/Nebula/Models/LockMode.swift" \
    "$ROOT_DIR/Sources/Nebula/Models/AudioPin.swift" \
    "$ROOT_DIR/Sources/Nebula/Models/AudioBoard.swift" \
    -o "$APPEX_DIR/Contents/MacOS/NebulaWidgets"
cp "$ROOT_DIR/Widgets/Info.plist" "$APPEX_DIR/Contents/Info.plist"
echo "$ROOT_DIR/Widgets/NebulaWidgets.swift" > "$INTENTS_DIR/sources.txt"
echo "$INTENTS_DIR/widgets.swiftconstvalues" > "$INTENTS_DIR/values.txt"
mkdir -p "$APPEX_DIR/Contents/Resources"
xcrun appintentsmetadataprocessor --output "$APPEX_DIR/Contents/Resources" --module-name NebulaWidgets \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" --platform-family macOS \
    --deployment-target 26.0 --target-triple "$WIDGET_TARGET" --force --quiet-warnings \
    --source-file-list "$INTENTS_DIR/sources.txt" --swift-const-vals-list "$INTENTS_DIR/values.txt" 2> "$INTENTS_DIR/log" \
    || { cat "$INTENTS_DIR/log"; exit 1; }
rm -rf "$INTENTS_DIR"
# A number of its own for every build: macOS remembers widgets by version.
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
for plist in "$APP_DIR/Contents/Info.plist" "$APPEX_DIR/Contents/Info.plist"; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$plist"
done

echo "==> Code signing"
# Ad-hoc signing ("-") hashes the binary itself into the signature, so every
# rebuild produces a different identity — macOS ties TCC grants (Accessibility,
# Input Monitoring) to that identity, so a permission that looks granted in
# Settings silently stops applying to the *new* binary after each rebuild.
# Signing with a real Apple Development certificate (free, from Xcode) keeps
# the identity, and so every permission, across rebuilds.
#
# Which one: NEBULA_SIGN_IDENTITY, else the one in Scripts/signing.local (not
# in git), else the first Apple Development certificate, else ad-hoc. A name
# or the SHA-1 from `security find-identity -v -p codesigning`; "-" is ad-hoc.
SIGN="${NEBULA_SIGN_IDENTITY:-}"
if [ -z "$SIGN" ] && [ -f "$ROOT_DIR/Scripts/signing.local" ]; then
    SIGN="$(head -n 1 "$ROOT_DIR/Scripts/signing.local")"
fi
if [ -z "$SIGN" ]; then
    SIGN="$(security find-identity -v -p codesigning | awk '/"Apple Development/ && !found { print $2; found = 1 }')"
fi
if [ -z "$SIGN" ]; then
    echo "    (nenhum certificado Apple Development: assinatura ad-hoc. Os widgets podem não funcionar,"
    echo "     e as permissões precisam ser dadas de novo a cada build)"
    SIGN="-"
fi
# The App Group has to start with the team that signs; a throwaway signature
# on a copy of the binary says which one it is.
SIGNING_DIR="$(mktemp -d)"
trap 'rm -rf "$SIGNING_DIR"' EXIT
cp "$BIN_PATH" "$SIGNING_DIR/probe"
codesign --force --sign "$SIGN" "$SIGNING_DIR/probe"
TEAM="$(codesign -dv "$SIGNING_DIR/probe" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ -z "$TEAM" ] || [ "$TEAM" = "not set" ]; then
    APP_GROUP="local.nebula.shared"
else
    APP_GROUP="$TEAM.local.nebula"
fi
for plist in "$APP_DIR/Contents/Info.plist" "$APPEX_DIR/Contents/Info.plist"; do
    /usr/libexec/PlistBuddy -c "Add :NebulaAppGroup string $APP_GROUP" "$plist"
done
sed "s/__APP_GROUP__/$APP_GROUP/" "$ROOT_DIR/Scripts/Nebula.entitlements" > "$SIGNING_DIR/app.entitlements"
sed "s/__APP_GROUP__/$APP_GROUP/" "$ROOT_DIR/Widgets/NebulaWidgets.entitlements" > "$SIGNING_DIR/widgets.entitlements"
# Inside-out, never --deep: --deep would re-sign the extension without its
# own entitlements (sandbox + App Group), and WidgetKit refuses to load an
# unsandboxed widget. The app gets only the App Group, so it can write the
# data the widgets read.
codesign --force --entitlements "$SIGNING_DIR/widgets.entitlements" --sign "$SIGN" "$APPEX_DIR"
codesign --force --entitlements "$SIGNING_DIR/app.entitlements" --sign "$SIGN" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

# Deliberately NOT registering dist/Nebula.app with Launch Services: the
# installed /Applications copy carries the same bundle IDs, and two
# registered copies of the widget extension (local.nebula.widgets) make
# WidgetKit fail to launch it. Only the installed copy gets registered
# (see the install step in the instructions below).
touch "$APP_DIR"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP_DIR" >/dev/null 2>&1 || true

echo "==> Done: $APP_DIR"
echo "    Para instalar: rm -rf /Applications/Nebula.app && cp -R '$APP_DIR' /Applications/"
