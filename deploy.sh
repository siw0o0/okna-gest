#!/usr/bin/env bash
# Użycie: deploy.sh <id> [--release] [--require-native]
#   --release         usuwa skróty debug
#   --require-native  bez działającego silnika nic nie zmienia i kończy błędem (tryb automatyczny)
set -euo pipefail
ID="$1"; shift; RELEASE=; REQUIRE=
for a in "$@"; do case "$a" in --release) RELEASE=1;; --require-native) REQUIRE=1;; *) echo "Nieznana opcja: $a" >&2; exit 2;; esac; done
HERE="$(cd "$(dirname "$0")" && pwd)"; EFFECTS="$HOME/.local/share/kwin/effects"; DST="$EFFECTS/$ID"
[ ! -e "$DST" ] || { echo "Id $ID jest już wdrożone – KWin wymaga nowego." >&2; exit 2; }

# Całość powstaje i przechodzi próbę obok, zanim ruszymy działającą wersję.
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp -r "$HERE/src/." "$STAGE/"
python3 - "$STAGE/metadata.json" "$ID" <<'PY'
import json,sys; p,i=sys.argv[1:]; d=json.load(open(p)); d["KPlugin"]["Id"]=i; json.dump(d,open(p,"w"),ensure_ascii=False,indent=2)
PY
[ -z "$RELEASE" ] || sed -i '/\/\/DEBUG-START/,/\/\/DEBUG-END/d' "$STAGE/contents/ui/main.qml"
if ! { "$HERE/native/build.sh" "$ID" "$STAGE/contents/ui/native" && "$HERE/native/smoke.sh" "$STAGE" "$ID"; }; then
  rm -rf "$STAGE/contents/ui/native"
  [ -z "$REQUIRE" ] || { echo "Silnik nie działa z tą wersją KWin, niczego nie zmieniam." >&2; exit 1; }
  echo "UWAGA: silnik nie działa z tą wersją KWin, wdrażam samą wersję QML." >&2
fi

for old in "$EFFECTS"/okna-gest-*; do
  [ -d "$old" ] || continue; o=$(basename "$old")
  qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect "$o" >/dev/null || true
  kwriteconfig6 --file kwinrc --group Plugins --key "${o}Enabled" --delete
  rm -rf "$old"
done
mkdir -p "$DST"; cp -r "$STAGE/." "$DST/"
kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" true
qdbus6 org.kde.KWin /KWin reconfigure
sleep 0.5
qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect "$ID"
