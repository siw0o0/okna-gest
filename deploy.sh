#!/usr/bin/env bash
# Użycie: deploy.sh <id> [--release]   (np. oknagest-dev3; --release usuwa skróty debug)
set -euo pipefail
ID="$1"; SRC="$(dirname "$0")/src"; DST="$HOME/.local/share/kwin/effects/$ID"
# Silnik natywny powstaje przed ruszeniem działającej wersji. Bez niego efekt działa w samym QML.
NATIVE="$(mktemp -d)"; trap 'rm -rf "$NATIVE"' EXIT
"$(dirname "$0")/native/build.sh" "$ID" "$NATIVE" || { echo "UWAGA: silnik się nie zbudował, wdrażam samą wersję QML." >&2; rm -f "$NATIVE"/*; }
for old in "$HOME"/.local/share/kwin/effects/okna*; do
  [ -d "$old" ] || continue; o=$(basename "$old")
  qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect "$o" >/dev/null || true
  kwriteconfig6 --file kwinrc --group Plugins --key "${o}Enabled" --delete
  rm -rf "$old"
done
mkdir -p "$DST"; cp -r "$SRC"/. "$DST"/
[ -f "$NATIVE/libmotor.so" ] && cp -r "$NATIVE" "$DST/contents/ui/native"
python3 - "$DST/metadata.json" "$ID" <<'PY'
import json,sys; p,i=sys.argv[1:]; d=json.load(open(p)); d["KPlugin"]["Id"]=i; json.dump(d,open(p,"w"),ensure_ascii=False,indent=2)
PY
if [ "${2:-}" = "--release" ]; then sed -i '/\/\/DEBUG-START/,/\/\/DEBUG-END/d' "$DST/contents/ui/main.qml"; fi
kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" true
qdbus6 org.kde.KWin /KWin reconfigure
sleep 0.5
qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect "$ID"
