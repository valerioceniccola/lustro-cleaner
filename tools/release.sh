#!/bin/bash
# =============================================================================
#  release.sh — costruisce, firma, notarizza e pubblica la versione scritta in VERSION
#
#  Lo lancia GitHub (.github/workflows/release.yml) dopo un push su main che alza la versione.
#  Con --no-publish si ferma prima della Release: i file restano in build/release.
#
#  Variabili: LUSTRO_SPARKLE_PUBLIC_KEY, SPARKLE_PRIVATE_KEY, APPLE_ID,
#  APPLE_APP_SPECIFIC_PASSWORD, APPLE_TEAM_ID e, per pubblicare, GH_TOKEN.
#  Configurazione una tantum: docs/RELEASING.md
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="valerioceniccola/lustro-cleaner"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD)"   # Sparkle confronta questo: cresce a ogni commit
TAG="v$VERSION"
OUT="build/release"
APP="build/Lustro.app"
DMG="$OUT/Lustro-$VERSION.dmg"
ZIP="$OUT/Lustro-$VERSION.zip"

fail() { echo "✗ $*" >&2; exit 1; }
for v in LUSTRO_SPARKLE_PUBLIC_KEY SPARKLE_PRIVATE_KEY APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
  [ -n "${!v:-}" ] || fail "Manca $v (vedi docs/RELEASING.md)."
done
[ "$(git rev-parse --is-shallow-repository)" = "false" ] || fail "Serve tutta la storia di git per il numero di build."

# Novità dal CHANGELOG: testo per la Release, elenco HTML per la finestra di aggiornamento.
rm -rf "$OUT"; mkdir -p "$OUT/dmg"
awk -v v="## $VERSION" '$0 == v {on=1; next} /^## / {on=0} on' CHANGELOG.md | sed '/^$/d' > "$OUT/notes.md"
[ -s "$OUT/notes.md" ] || fail "Manca la sezione \"## $VERSION\" in CHANGELOG.md."
NOTES_HTML="<ul>$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/^- \(.*\)$/<li>\1<\/li>/' "$OUT/notes.md" | tr -d '\n')</ul>"

notarize() {
  local result="$OUT/notary.json" id
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" --wait --timeout 30m --output-format json > "$result" || { cat "$result"; fail "Notarizzazione non riuscita."; }
  if [ "$(plutil -extract status raw -o - "$result")" != "Accepted" ]; then
    id="$(plutil -extract id raw -o - "$result")"
    xcrun notarytool log "$id" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" || true
    fail "Apple non ha accettato $1."
  fi
}

echo "→ Lustro $VERSION (build $BUILD_NUMBER)"
tools/build-app.sh

echo "→ Notarizzo l'app"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
notarize "$OUT/notarize.zip"
rm "$OUT/notarize.zip"
xcrun stapler staple "$APP"

echo "→ Immagine disco per la prima installazione"
ditto "$APP" "$OUT/dmg/Lustro.app"
ln -s /Applications "$OUT/dmg/Applicazioni"
hdiutil create -volname "Lustro $VERSION" -srcfolder "$OUT/dmg" -ov -format UDZO "$DMG" -quiet
codesign --sign "${LUSTRO_SIGN_IDENTITY:-Developer ID Application}" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "→ Pacchetto per gli aggiornamenti"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
SIGN_UPDATE=".build/artifacts/sparkle/Sparkle/bin/sign_update"
SIGNATURE="$(printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - "$ZIP")"   # sparkle:edSignature="…" length="…"
ED="$(printf '%s' "$SIGNATURE" | sed -E 's/.*edSignature="([^"]+)".*/\1/')"
# La chiave privata e quella pubblica dentro l'app devono corrispondere, altrimenti le app installate rifiuterebbero l'aggiornamento.
swift tools/verify-update.swift "$LUSTRO_SPARKLE_PUBLIC_KEY" "$ED" "$ZIP" \
  || fail "La firma dell'aggiornamento non corrisponde alla chiave pubblica: rilancia tools/setup-release.sh."

cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Lustro</title>
    <item>
      <title>Lustro $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description><![CDATA[$NOTES_HTML]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/Lustro-$VERSION.zip" type="application/octet-stream" $SIGNATURE/>
    </item>
  </channel>
</rss>
XML
plutil -lint "$APP/Contents/Info.plist"
xmllint --noout "$OUT/appcast.xml"

if [ "${1:-}" = "--no-publish" ]; then echo "Pronta in $OUT, non pubblicata."; exit 0; fi

echo "→ Pubblico la Release $TAG"
# gh la rende visibile solo a caricamento finito: le app installate non vedono mai una Release a metà.
gh release create "$TAG" "$DMG" "$ZIP" "$OUT/appcast.xml" --repo "$REPO" --target "$(git rev-parse HEAD)" \
  --title "Lustro $VERSION" --notes-file "$OUT/notes.md" --latest
echo "✓ https://github.com/$REPO/releases/tag/$TAG"
