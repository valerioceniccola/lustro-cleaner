#!/bin/bash
# =============================================================================
#  setup-release.sh — una volta sola, sul Mac: dà a GitHub ciò che serve per firmare e pubblicare Lustro
#
#  Uso:   tools/setup-release.sh ~/Desktop/Certificato.p12
#
#  Il file .p12 è il certificato «Developer ID Application» esportato da Accesso Portachiavi (docs/RELEASING.md).
#  Crea la chiave degli aggiornamenti nel Portachiavi, controlla le credenziali e le salva come segreti
#  del repository. Le password non compaiono a schermo e non restano su disco.
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="valerioceniccola/lustro-cleaner"
P12="${1:-}"
fail() { echo "✗ $*" >&2; exit 1; }
ask() { local v; read -r -s -p "$1: " v </dev/tty; echo >&2; printf '%s' "$v"; }

[ -f "$P12" ] || fail "Indica il certificato: tools/setup-release.sh ~/Desktop/Certificato.p12"
gh auth status >/dev/null 2>&1 || fail "gh non è collegato: gh auth login"
gh repo view "$REPO" >/dev/null || fail "Con questo account gh non si vede $REPO."

TMP="$(mktemp -d)"; chmod 700 "$TMP"
KC="$TMP/check.keychain-db"
trap 'security delete-keychain "$KC" 2>/dev/null || true; rm -rf "$TMP"' EXIT

echo "→ Certificato"
P12_PASSWORD="$(ask "Password scelta esportando il .p12")"
security create-keychain -p check "$KC"
security unlock-keychain -p check "$KC"
security import "$P12" -k "$KC" -f pkcs12 -P "$P12_PASSWORD" >/dev/null 2>&1 || fail "Il .p12 non si apre con questa password."
NAME="$(security find-identity -p codesigning "$KC" | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')" || true
[ -n "$NAME" ] || fail "Nel .p12 non c'è un certificato «Developer ID Application» con la sua chiave privata."
TEAM_ID="$(printf '%s' "$NAME" | sed -E 's/.*\(([A-Z0-9]{10})\)$/\1/')"
echo "  $NAME"

echo "→ Credenziali per la notarizzazione"
read -r -p "Email dell'Apple ID sviluppatore: " APPLE_ID </dev/tty
APP_PASSWORD="$(ask "Password specifica per le app (account.apple.com › Accesso e sicurezza)")"
xcrun notarytool history --apple-id "$APPLE_ID" --password "$APP_PASSWORD" --team-id "$TEAM_ID" >/dev/null \
  || fail "Apple non accetta queste credenziali."

echo "→ Chiave degli aggiornamenti (Portachiavi, account «lustro»)"
swift package resolve
KEYS=".build/artifacts/sparkle/Sparkle/bin/generate_keys"
"$KEYS" --account lustro -p >/dev/null 2>&1 || "$KEYS" --account lustro >/dev/null
PUBLIC_KEY="$("$KEYS" --account lustro -p)"
"$KEYS" --account lustro -x "$TMP/sparkle.key" >/dev/null

echo "→ Salvo i segreti su GitHub"
base64 -i "$P12" | gh secret set MAC_CERT_P12_BASE64 --repo "$REPO"
printf '%s' "$P12_PASSWORD" | gh secret set MAC_CERT_PASSWORD --repo "$REPO"
printf '%s' "$APPLE_ID" | gh secret set APPLE_ID --repo "$REPO"
printf '%s' "$APP_PASSWORD" | gh secret set APPLE_APP_SPECIFIC_PASSWORD --repo "$REPO"
printf '%s' "$TEAM_ID" | gh secret set APPLE_TEAM_ID --repo "$REPO"
gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" < "$TMP/sparkle.key"
gh variable set SPARKLE_PUBLIC_KEY --repo "$REPO" --body "$PUBLIC_KEY"

echo
echo "✓ Fatto. Ora cancella $P12."
echo "  Per pubblicare subito la versione $(tr -d '[:space:]' < VERSION): gh workflow run release.yml --repo $REPO"
