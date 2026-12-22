#!/usr/bin/env bash
# Removes everything install.sh added. Leaves this folder alone.
set -euo pipefail
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/okna-gest"
systemctl --user disable okna-gest-auto.service 2>/dev/null || true
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/okna-gest-auto.service"; systemctl --user daemon-reload || true
for d in "$HOME"/.local/share/kwin/effects/okna-gest-*; do
  [ -d "$d" ] || continue; id="$(basename "$d")"
  qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect "$id" >/dev/null || true
  kwriteconfig6 --file kwinrc --group Plugins --key "${id}Enabled" --delete
  rm -rf "$d"
done
if [ -e "$STATE/overview-off" ]; then
  kwriteconfig6 --file kwinrc --group Plugins --key overviewEnabled --delete
  qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect overview >/dev/null || true
fi
rm -rf "$STATE" "${XDG_CACHE_HOME:-$HOME/.cache}/okna-gest"
echo "Removed."
