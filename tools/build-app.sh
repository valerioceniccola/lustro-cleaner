#!/bin/bash
# =============================================================================
#  build-app.sh — crea build/Lustro.app, firmata con Developer ID
#
#  Uso:   tools/build-app.sh             (crea build/Lustro.app)
#         tools/build-app.sh --install   (e la copia in /Applications, chiudendo quella aperta)
#
#  La firma resta la stessa a ogni build: così l'Accesso completo al disco
#  concesso una volta non va ridato dopo ogni aggiornamento.
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="it.valerioceniccola.lustro"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
IDENTITY="${LUSTRO_SIGN_IDENTITY:-Developer ID Application}"
APP="build/Lustro.app"
REPO="valerioceniccola/lustro-cleaner"
# Chiave pubblica degli aggiornamenti: la passa GitHub al rilascio. Senza, l'app funziona ma non si aggiorna da sola.
SPARKLE_PUBLIC_KEY="${LUSTRO_SPARKLE_PUBLIC_KEY:-}"

echo "→ Compilo (release)…"
swift build -c release --product Lustro
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "→ Creo $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/Lustro" "$APP/Contents/MacOS/Lustro"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>          <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>                <string>Lustro</string>
  <key>CFBundleDisplayName</key>         <string>Lustro</string>
  <key>CFBundleExecutable</key>          <string>Lustro</string>
  <key>CFBundleIconFile</key>            <string>AppIcon</string>
  <key>CFBundlePackageType</key>         <string>APPL</string>
  <key>CFBundleShortVersionString</key>  <string>$VERSION</string>
  <key>CFBundleVersion</key>             <string>$BUILD_NUMBER</string>
  <key>CFBundleDevelopmentRegion</key>   <string>it</string>
  <key>LSMinimumSystemVersion</key>      <string>26.0</string>
  <key>LSApplicationCategoryType</key>   <string>public.app-category.utilities</string>
  <key>NSPrincipalClass</key>            <string>NSApplication</string>
  <key>NSHighResolutionCapable</key>     <true/>
  <key>NSHumanReadableCopyright</key>    <string>Uso personale</string>
  <key>NSAppleEventsUsageDescription</key> <string>Lustro chiede al Finder di svuotare il Cestino quando macOS protegge alcuni elementi, come i dati di altre app.</string>
  <key>SUFeedURL</key>                   <string>https://github.com/$REPO/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key>               <string>$SPARKLE_PUBLIC_KEY</string>
  <key>SUEnableAutomaticChecks</key>     <true/>
  <key>SUScheduledCheckInterval</key>    <integer>14400</integer>
  <key>SUAllowsAutomaticUpdates</key>    <false/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>         <string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key>      <array><string>lustro</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

echo "→ Firmo con \"$IDENTITY\""
sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }
# Prima i componenti di Sparkle, dall'interno verso l'esterno, poi l'app con i suoi permessi.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign --entitlements Packaging/Lustro.entitlements "$APP"
codesign --verify --deep --strict "$APP"

if [ "${1:-}" = "--install" ]; then
  echo "→ Installo in /Applications"
  osascript -e 'tell application id "'"$BUNDLE_ID"'" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/Lustro.app
  ditto "$APP" /Applications/Lustro.app
  echo "Fatto: /Applications/Lustro.app"
else
  echo "Fatto: $APP"
fi
