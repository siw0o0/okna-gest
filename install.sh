#!/usr/bin/env bash
# Installs the effect for the current user. No root needed; missing packages are only listed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; EFFECTS="$HOME/.local/share/kwin/effects"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"; UNIT=okna-gest-auto.service
[ "$(id -u)" != 0 ] || { echo "Run this as your normal user, not root." >&2; exit 1; }
command -v dpkg-query >/dev/null || { echo "Only Kubuntu/Debian-based systems are supported." >&2; exit 1; }

PKGS=(git g++ binutils python3 qdbus-qt6 libkf6config-bin qml6-module-qt5compat-graphicaleffects
  qt6-base-dev qt6-base-dev-tools qt6-declarative-dev libkf6config-dev libkf6coreaddons-dev
  libkf6windowsystem-dev libxcb1-dev libepoxy-dev dbus-daemon libnotify-bin)
MISSING=()
for p in "${PKGS[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || MISSING+=("$p")
done
if [ ${#MISSING[@]} -gt 0 ]; then
  echo "Missing packages. Install them and run this script again:"; echo; echo "  sudo apt install ${MISSING[*]}"; exit 1
fi
KWIN="$(dpkg-query -W -f='${Version}' libkwin6 2>/dev/null | sed -E 's/^[0-9]+://; s/-.*//')"
case "$KWIN" in 6.*) ;; *) echo "KWin 6 (Plasma 6) is required, found: ${KWIN:-none}." >&2; exit 1;; esac
pgrep -u "$(id -u)" -x kwin_wayland >/dev/null || { echo "A Wayland session is required." >&2; exit 1; }

LAST="$(find "$EFFECTS" -maxdepth 1 -type d -name 'okna-gest-*' 2>/dev/null | sed 's/.*-//' | sort -n | tail -1)"
# KWin caches code by id until logout, so a reinstall must never reuse an old number.
NOW="$(date +%y%m%d%H%M%S)"; N=$(( ${LAST:-0} + 1 )); [ "$N" -ge "$NOW" ] || N="$NOW"
"$HERE/deploy.sh" "okna-gest-$N" --release

# The stock Overview uses the same 4-finger swipe.
if [ "$(kreadconfig6 --file kwinrc --group Plugins --key overviewEnabled --default true)" = true ]; then
  A=n; [ ! -t 0 ] || read -rp "KWin's Overview uses the same 4-finger gesture. Turn Overview off? [y/N] " A
  if [[ "$A" =~ ^[yYtT] ]]; then
    kwriteconfig6 --file kwinrc --group Plugins --key overviewEnabled false
    qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect overview >/dev/null || true
    mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/okna-gest"; touch "${XDG_STATE_HOME:-$HOME/.local/state}/okna-gest/overview-off"
  else
    echo "Overview left on: with 4 fingers both effects will react."
  fi
fi

systemctl --user disable "$UNIT" 2>/dev/null || true
mkdir -p "$UNITS"; rm -f "$UNITS/$UNIT"
python3 - "$HERE" "$HERE/systemd/$UNIT" "$UNITS/$UNIT" <<'PY'
import sys; d,a,b=sys.argv[1:]; open(b,"w").write(open(a).read().replace("@KATALOG@",d.replace("%","%%")))
PY
systemctl --user daemon-reload && systemctl --user enable "$UNIT" 2>/dev/null
echo "Done. Swipe up with 3 or 4 fingers. Keep this folder: it is used to rebuild after KWin updates."
