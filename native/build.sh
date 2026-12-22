#!/usr/bin/env bash
# Użycie: build.sh <id> <katalog-docelowy>
# Buduje silnik gestu dla zainstalowanej wersji KWin. Nagłówki bierze ze źródeł KWin o tym samym
# numerze wersji (KWIN_SRC=ścieżka pomija pobieranie), bo pakiet kwin-dev nie zawiera wszystkich.
set -euo pipefail
ID="$1"; OUT="$2"; HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(uname -m)" = x86_64 ] || { echo "Silnik natywny działa tylko na x86-64 (jest $(uname -m))." >&2; exit 1; }
LIBDIR=/usr/lib/x86_64-linux-gnu
LIB="$(readlink -f "$LIBDIR/libkwin.so.6")"
VER="$(dpkg-query -W -f='${Version}' libkwin6 | sed -E 's/^[0-9]+://; s/-.*//')"
BID="$(readelf -n "$LIB" | awk '/Build ID/{print $3}')"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/okna-gest"; SRC="${KWIN_SRC:-$CACHE/kwin-$VER}"
[ -n "$BID" ] || { echo "Brak build-id w $LIB" >&2; exit 1; }
if [ ! -f "$SRC/src/effect/quickeffect.h" ]; then
  mkdir -p "$CACHE"; rm -rf "$SRC.tmp"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "v$VER" https://invent.kde.org/plasma/kwin.git "$SRC.tmp"
  mv "$SRC.tmp" "$SRC"
fi
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cat > "$W/kwin_export.h" <<'H'
#pragma once
#define KWIN_EXPORT __attribute__((visibility("default")))
#define KWIN_NO_EXPORT __attribute__((visibility("hidden")))
#define KWIN_DEPRECATED [[deprecated]]
#define KWIN_DEPRECATED_EXPORT KWIN_EXPORT
H
# Te same przełączniki, z którymi Ubuntu buduje KWin i które widać w używanych nagłówkach.
cat > "$W/config-kwin.h" <<'H'
#pragma once
#include <QLatin1String>
#define KWIN_BUILD_X11 1
#define KWIN_BUILD_SCREENLOCKER 1
#define KWIN_BUILD_ACTIVITIES 1
#define KWIN_BUILD_GLOBALSHORTCUTS 1
H
NS="$(tr -c 'A-Za-z0-9\n' _ <<<"$ID")"; Q=/usr/include/x86_64-linux-gnu/qt6
INC=(-I"$W" -I"$HERE" -I"$SRC/src" -I"$SRC/src/effect" -I"$Q")
for m in Core Gui Qml Quick QmlIntegration DBus Widgets OpenGL Network; do INC+=(-I"$Q/Qt$m"); done
for k in KConfigCore KConfig KCoreAddons KWindowSystem; do INC+=(-I"/usr/include/KF6/$k"); done
DEF=(-DOKNA_NS="$NS" -DKWIN_BUILD_ID="\"$BID\"" -DNDEBUG -DQT_NO_DEBUG ${OKNA_TEST:+-DOKNA_TEST})
/usr/lib/qt6/libexec/moc "${DEF[@]}" "${INC[@]}" "$HERE/motor.h" -o "$W/moc_motor.cpp"
mkdir -p "$OUT"
# -z now: brakujący symbol ma zablokować wczytanie modułu (wtedy działa wersja QML), a nie wywrócić KWin.
g++ -std=c++20 -O2 -fPIC -shared -Wall -Wno-deprecated-declarations "${DEF[@]}" "${INC[@]}" \
  "$HERE/motor.cpp" "$W/moc_motor.cpp" -o "$OUT/libmotor.so" "$LIB" -lQt6Quick -lQt6Qml -lQt6Gui -lQt6Core \
  -Wl,-z,now -Wl,--no-undefined
printf 'module %s\nplugin motor\n' "$NS" > "$OUT/qmldir"
echo "Zbudowano dla KWin $VER ($BID)"
