#!/usr/bin/env bash
# Uruchamiane raz przy logowaniu (systemd/okna-gest-auto.service): przebudowuje silnik gestu,
# jeśli KWin zmienił się od ostatniego wdrożenia. Bez zmian kończy się od razu.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFFECTS="${OKNA_EFFECTS:-$HOME/.local/share/kwin/effects}"; STATE="${XDG_STATE_HOME:-$HOME/.local/state}/okna-gest"
LIB="$(readlink -f "${OKNA_LIBKWIN:-/usr/lib/x86_64-linux-gnu/libkwin.so.6}")"
BID="$(readelf -n "$LIB" | awk '/Build ID/{print $3}')"
CUR="$(find "$EFFECTS" -maxdepth 1 -type d -name 'okna-gest-*' | sort -V | tail -1)"
[ -n "$BID" ] && [ -n "$CUR" ] || { echo "Brak KWin albo wdrożonego efektu."; exit 0; }
if grep -qaF "$BID" "$CUR/contents/ui/native/libmotor.so" 2>/dev/null; then echo "Silnik pasuje do KWin."; exit 0; fi

# KWin zaktualizowany w trakcie sesji: działa jeszcze stary, więc nowy silnik poczeka do logowania.
PID="$(pgrep -u "$(id -u)" -x kwin_wayland | head -1 || true)"
[ -n "$PID" ] || { echo "KWin nie działa."; exit 0; }
START=$(( $(date +%s) - $(ps -o etimes= -p "$PID") ))
if [ "$(stat -c %Z "$LIB")" -gt "$START" ]; then echo "KWin zmieni się dopiero po ponownym zalogowaniu."; exit 0; fi

N="${CUR##*-}"; NEW="okna-gest-$((N + 1))"
echo "KWin się zmienił, buduję $NEW."
[ -z "${OKNA_DRY:-}" ] || exit 0
mkdir -p "$STATE"
if "$HERE/deploy.sh" "$NEW" --release --require-native; then
  rm -f "$STATE/failed"
  VER="$(dpkg-query -W -f='${Version}' libkwin6 | sed -E 's/^[0-9]+://; s/-.*//')"
  find "${XDG_CACHE_HOME:-$HOME/.cache}/okna-gest" -maxdepth 1 -name 'kwin-*' ! -name "kwin-$VER" -exec rm -rf {} + 2>/dev/null || true
else
  # Jedno powiadomienie na wersję KWin, nie przy każdej próbie. Gest działa dalej w wersji QML.
  if [ "$(cat "$STATE/failed" 2>/dev/null)" != "$BID" ]; then
    echo "$BID" > "$STATE/failed"
    notify-send -a "Okna pod gestem" "Gest działa w wolniejszej wersji" "Silnik nie zbudował się dla nowego KWin. Szczegóły: journalctl --user -u okna-gest-auto" || true
  fi
  exit 1
fi
