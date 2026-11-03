#!/bin/bash
# =============================================================================
#  mac-report.sh — Analisi dello spazio su Mac, SOLO LETTURA
#
#  Non cancella, sposta, copia, rinomina o modifica nulla.
#  Usa solo comandi di lettura: du, find, stat, mdfind, mdls, plutil -extract,
#  tmutil listlocalsnapshots, xcrun simctl runtime list, docker system df.
#  Scrive solo sul Terminale.
#
#  Uso:   bash mac-report.sh                    (progetti in ~/Developer, soglia 60 giorni)
#         bash mac-report.sh 90                 (soglia personalizzata)
#         bash mac-report.sh 60 ~/Altra/Cartella (cartella progetti diversa)
# =============================================================================

DAYS="${1:-60}"      # progetti non toccati da più di N giorni
PROJ_DIR="${2:-$HOME/Developer}"   # dove stanno i progetti
BIG_DAYS=180         # file grandi non aperti da più di N giorni
DL_DAYS=90           # file in Download più vecchi di N giorni
H="$HOME"
NOW=$(date +%s)
TAB=$'\t'
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1

if [ -t 1 ]; then BOLD=$'\033[1m'; DIM=$'\033[2m'; RST=$'\033[0m'; else BOLD=""; DIM=""; RST=""; fi

# ---------- helper ----------------------------------------------------------
kb()    { du -sk "$1" 2>/dev/null | awk '{print $1}'; }
human() { awk -v k="${1:-0}" 'BEGIN{ if(k>=1048576) printf "%.1f GB", k/1048576; else if(k>=1024) printf "%.0f MB", k/1024; else printf "%d KB", k }'; }
short() { echo "${1/#$H/~}"; }
title() { printf "\n${BOLD}== %s ==${RST}\n" "$1"; }
note()  { printf "  ${DIM}%s${RST}\n" "$1"; }
row()   { printf "  %-58s %12s\n" "$1" "$2"; }
show() {  # etichetta, percorso -> stampa la dimensione e la somma a TOTAL
  [ -e "$2" ] || return
  local s; s=$(kb "$2")
  if [ -n "$s" ]; then row "$1" "$(human "$s")"; TOTAL=$((TOTAL + s))
  else row "$1" "non leggibile"; fi
}
# stampa righe "kb<TAB>colonna<TAB>testo" ordinate per dimensione
print_sorted() {  # $1 = intestazione colonna centrale, $2 = max righe
  sort -t "$TAB" -k1,1 -rn | head -"${2:-30}" | awk -F'\t' -v hdr="$1" '
    function h(k){ if(k>=1048576) return sprintf("%.1f GB",k/1048576); if(k>=1024) return sprintf("%.0f MB",k/1024); return k " KB" }
    NF>=3 { printf "  %10s  %8s  %s\n", h($1), $2 hdr, $3 }'
}

printf "${BOLD}Analisi Mac — %s${RST}\n" "$(date '+%d/%m/%Y %H:%M')"
note "Solo lettura. Può richiedere qualche minuto."
df -h / | awk 'NR==2{printf "  Disco: %s usati su %s, liberi %s\n", $3, $2, $4}'

# =============================================================================
title "1. Cache dei package manager (si ricreano da sole)"
TOTAL=0
show "Homebrew (download)"                "$H/Library/Caches/Homebrew"
show "npm"                                "$H/.npm"
show "Yarn v1"                            "$H/Library/Caches/Yarn"
show "Yarn Berry"                         "$H/.yarn/berry/cache"
show "pnpm store"                         "$H/Library/pnpm/store"
show "Bun"                                "$H/.bun/install/cache"
show "CocoaPods"                          "$H/Library/Caches/CocoaPods"
show "Swift Package Manager (cache)"      "$H/Library/Caches/org.swift.swiftpm"
show "Swift Package Manager"              "$H/Library/org.swift.swiftpm"
show "Gradle"                             "$H/.gradle/caches"
row "TOTALE" "$(human $TOTAL)"

echo
note "Non sono cache, solo per riferimento:"
show "Android: emulatori e config (~/.android)"  "$H/.android"
show "Android SDK"                               "$H/Library/Android/sdk"
show "Docker (disco virtuale)"                   "$H/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
if command -v brew >/dev/null 2>&1; then
  multi=$(brew list --versions 2>/dev/null | awk 'NF>2' | wc -l | tr -d ' ')
  row "Homebrew: formule con più versioni installate" "$multi"
fi
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  echo; note "Docker:"; docker system df 2>/dev/null | sed 's/^/  /'
fi

# =============================================================================
title "2. Progetti in $(short "$PROJ_DIR") non modificati da più di $DAYS giorni"
note "node_modules, ios/Pods, ios|android/build, .expo, .next — ricreabili con install/build"
TOTAL=0; COUNT=0; results=""
while IFS= read -r p; do
  name=$(basename "$p"); parent=$(dirname "$p"); pb=$(basename "$parent")
  case "$name" in
    node_modules|.expo|.next) proj="$parent" ;;
    Pods)  [ "$pb" = "ios" ] || continue; proj=$(dirname "$parent") ;;
    build) case "$pb" in ios|android) proj=$(dirname "$parent") ;; *) continue ;; esac ;;
    *) continue ;;
  esac
  # ultima attività del progetto: la data più recente tra cartella, package.json, git, Podfile.lock
  m=0
  for f in "$proj" "$proj/package.json" "$proj/.git/index" "$proj/ios/Podfile.lock" "$parent/Podfile.lock"; do
    if [ -e "$f" ]; then t=$(stat -f %m "$f" 2>/dev/null); [ -n "$t" ] && [ "$t" -gt "$m" ] && m=$t; fi
  done
  age=$(( (NOW - m) / 86400 ))
  [ "$age" -lt "$DAYS" ] && continue
  [ -t 2 ] && printf "\r\033[K  ${DIM}misuro: %s${RST}" "$(short "$p" | cut -c1-70)" >&2
  s=$(kb "$p"); [ -z "$s" ] && continue
  TOTAL=$((TOTAL + s)); COUNT=$((COUNT + 1))
  results="$results$s$TAB$age$TAB$(short "$p")"$'\n'
done < <(find "$PROJ_DIR" \
           -type d \( -name node_modules -o -name Pods -o -name build -o -name .expo -o -name .next \) -prune -print \
           -o \( -path "$H/Library" -o -path "$H/.Trash" -o -name ".*" -o -name "*.app" \
                 -o -name "*.photoslibrary" -o -name "*.musiclibrary" -o -name "*.fcpbundle" \) -prune \
           2>/dev/null)
[ -t 2 ] && printf "\r\033[K" >&2
if [ ! -d "$PROJ_DIR" ]; then
  note "Cartella $(short "$PROJ_DIR") non trovata."
elif [ "$COUNT" -gt 0 ]; then
  printf "  %10s  %8s  %s\n" "Peso" "Fermo da" "Cartella"
  printf "%s" "$results" | print_sorted " gg" 40
  row "TOTALE ($COUNT cartelle)" "$(human $TOTAL)"
else
  note "Nessuna cartella trovata oltre la soglia."
fi
note "Con pnpm lo spazio reale liberato è minore (i file sono collegati allo store)."

# =============================================================================
title "3. Xcode — quello che SimCleaner non copre"
A="$H/Library/Developer/Xcode/Archives"
if [ -d "$A" ]; then
  arch=""
  while IFS= read -r x; do
    n=$(plutil -extract Name raw -o - "$x/Info.plist" 2>/dev/null)
    [ -z "$n" ] && n=$(basename "$x" .xcarchive)
    s=$(kb "$x")
    arch="$arch${s:-0}$TAB$n"$'\n'
  done < <(find "$A" -maxdepth 2 -type d -name "*.xcarchive" 2>/dev/null)
  note "Archives per app (peso totale, numero di archivi):"
  printf "%s" "$arch" | awk -F'\t' 'NF==2{c[$2]++; s[$2]+=$1} END{for(k in c) printf "%d\t%d\t%s\n", s[k], c[k], k}' \
    | print_sorted " arch." 30
  show "TOTALE Archives" "$A"
else
  note "Nessuna cartella Archives."
fi
echo
show "Cache di Xcode (~/Library/Caches/com.apple.dt.Xcode)" "$H/Library/Caches/com.apple.dt.Xcode"
show "Immagini runtime simulatori (/Library/…/CoreSimulator/Images)" "/Library/Developer/CoreSimulator/Images"
note "Per riferimento (le gestisce SimCleaner):"
show "DerivedData"            "$H/Library/Developer/Xcode/DerivedData"
show "iOS DeviceSupport"      "$H/Library/Developer/Xcode/iOS DeviceSupport"

echo; note "Versioni di Xcode installate:"
found=0
for x in /Applications/Xcode*.app; do
  [ -d "$x" ] || continue; found=1
  v=$(plutil -extract CFBundleShortVersionString raw -o - "$x/Contents/Info.plist" 2>/dev/null)
  row "$(basename "$x") ${v:+($v)}" "$(human "$(kb "$x")")"
done
[ $found -eq 0 ] && note "Nessuna in /Applications."

if xcode-select -p >/dev/null 2>&1 && xcrun --find simctl >/dev/null 2>&1; then
  echo; note "Runtime dei simulatori:"
  xcrun simctl runtime list 2>/dev/null | sed 's/^/  /'
fi

# =============================================================================
title "4. Da valutare a mano (solo elenco)"

printf "\n  ${BOLD}4a. File oltre 1 GB non aperti da più di %s giorni${RST}\n" "$BIG_DAYS"
note "Esclusa ~/Library. Spotlight non indicizza tutte le cartelle."
mdfind -onlyin "$H" 'kMDItemFSSize > 1073741824' 2>/dev/null | while IFS= read -r f; do
  case "$f" in "$H/Library/"*) continue ;; esac
  [ -f "$f" ] || continue
  lu=$(mdls -raw -name kMDItemLastUsedDate "$f" 2>/dev/null)
  t=""
  if [ -n "$lu" ] && [ "$lu" != "(null)" ]; then t=$(date -j -f "%Y-%m-%d %H:%M:%S %z" "$lu" +%s 2>/dev/null); fi
  [ -z "$t" ] && t=$(stat -f %m "$f" 2>/dev/null)
  age=$(( (NOW - t) / 86400 ))
  [ "$age" -lt "$BIG_DAYS" ] && continue
  printf "%s\t%s\t%s\n" "$(( $(stat -f %z "$f") / 1024 ))" "$age" "$(short "$f")"
done | print_sorted " gg" 25

printf "\n  ${BOLD}4b. Download più vecchi di %s giorni${RST}\n" "$DL_DAYS"
if [ -r "$H/Downloads" ]; then
  dl=""
  while IFS= read -r f; do
    s=$(kb "$f"); dl="$dl${s:-0}$TAB$(( (NOW - $(stat -f %m "$f")) / 86400 ))$TAB$(basename "$f")"$'\n'
  done < <(find "$H/Downloads" -mindepth 1 -maxdepth 1 -mtime +"$DL_DAYS" ! -name ".*" 2>/dev/null)
  n=$(printf "%s" "$dl" | grep -c .)
  tot=$(printf "%s" "$dl" | awk -F'\t' '{s+=$1} END{print s+0}')
  row "$n elementi" "$(human "$tot")"
  [ "$n" -gt 0 ] && { note "I 15 più pesanti:"; printf "%s" "$dl" | print_sorted " gg" 15; }
else
  note "non leggibile"
fi

printf "\n  ${BOLD}4c. Backup di iPhone/iPad sul Mac${RST}\n"
B="$H/Library/Application Support/MobileSync/Backup"
if [ -d "$B" ]; then
  if ls "$B" >/dev/null 2>&1; then
    any=0
    for d in "$B"/*/; do
      [ -d "$d" ] || continue; any=1
      dev=$(plutil -extract "Device Name" raw -o - "$d/Info.plist" 2>/dev/null)
      dt=$(plutil -extract "Last Backup Date" raw -o - "$d/Info.plist" 2>/dev/null)
      row "${dev:-$(basename "$d")} — ultimo backup ${dt:0:10}" "$(human "$(kb "$d")")"
    done
    [ $any -eq 0 ] && note "Nessun backup."
  else
    note "non leggibile (serve Accesso completo al disco per il Terminale)"
  fi
else
  note "Nessun backup."
fi

printf "\n  ${BOLD}4d. LaunchAgents/LaunchDaemons che puntano a programmi inesistenti${RST}\n"
orph=0
for dir in "$H/Library/LaunchAgents" /Library/LaunchAgents /Library/LaunchDaemons; do
  for p in "$dir"/*.plist; do
    [ -f "$p" ] || continue
    prog=$(plutil -extract Program raw -o - "$p" 2>/dev/null)
    [ -z "$prog" ] && prog=$(plutil -extract ProgramArguments.0 raw -o - "$p" 2>/dev/null)
    case "$prog" in
      /*) if [ ! -e "$prog" ]; then orph=1; printf "  %s\n     ${DIM}→ manca %s${RST}\n" "$(short "$p")" "$prog"; fi ;;
    esac
  done
done
[ $orph -eq 0 ] && note "Nessun residuo trovato."
note "Elenco completo: Impostazioni → Generali → Elementi login ed estensioni."

printf "\n  ${BOLD}4e. Container di app che sembrano non esistere più${RST}\n"
note "Possibili residui: verifica prima, alcune estensioni non vengono trovate da Spotlight."
C="$H/Library/Containers"
if ls "$C" >/dev/null 2>&1; then
  cont=""
  for d in "$C"/*/; do
    id=$(basename "$d")
    case "$id" in com.apple.*) continue ;; esac
    [[ "$id" =~ ^[0-9A-Fa-f-]{36}$ ]] && continue
    [ -n "$(mdfind "kMDItemCFBundleIdentifier == '$id'" 2>/dev/null | head -1)" ] && continue
    base="${id%.*}"   # es. com.azienda.app.widget -> com.azienda.app
    [ -n "$(mdfind "kMDItemCFBundleIdentifier == '$base'" 2>/dev/null | head -1)" ] && continue
    s=$(kb "$d"); [ "${s:-0}" -lt 1024 ] && continue   # ignora sotto 1 MB
    cont="$cont$s$TAB$TAB$id"$'\n'
  done
  if [ -n "$cont" ]; then printf "%s" "$cont" | print_sorted "" 25; else note "Nessuno sopra 1 MB."; fi
else
  note "non leggibile (serve Accesso completo al disco per il Terminale)"
fi

printf "\n  ${BOLD}4f. Le 20 cartelle più pesanti in Application Support${RST}\n"
note "Da confrontare con le app che hai: quelle di app disinstallate sono residui."
for d in "$H/Library/Application Support"/*/; do
  s=$(kb "$d"); [ -n "$s" ] && printf "%s\t\t%s\n" "$s" "$(basename "$d")"
done | print_sorted "" 20

printf "\n  ${BOLD}4g. Le 10 cache più pesanti (~/Library/Caches)${RST}\n"
for d in "$H/Library/Caches"/*/; do
  s=$(kb "$d"); [ -n "$s" ] && printf "%s\t\t%s\n" "$s" "$(basename "$d")"
done | print_sorted "" 10

printf "\n  ${BOLD}4h. Altro${RST}\n"
TOTAL=0
show "Cestino" "$H/.Trash"
snaps=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c "com.apple")
row "Snapshot locali di Time Machine" "${snaps:-0}"
note "(macOS li elimina da solo quando serve spazio)"

echo; note "Fine analisi. Nessun file è stato modificato."
