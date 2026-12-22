#!/usr/bin/env bash
# Użycie: smoke.sh <katalog-efektu> <id>
# Próba efektu w osobnym KWin bez ekranu, na prywatnej szynie D-Bus i z pustą konfiguracją.
# Kod 0 = silnik się podpiął, a KWin przeżył serię otwarć i zamknięć.
set -uo pipefail
EFFECT="$(cd "$1" && pwd)"; ID="$2"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T"/{config,cache,run,data/kwin/effects}; chmod 700 "$T/run"
cp -r "$EFFECT" "$T/data/kwin/effects/$ID"
# Bez katalogów usług: inaczej prywatna szyna uruchamia portale KDE, które bez ekranu się wywracają.
cat > "$T/bus.conf" <<'X'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>
X
cat > "$T/inner.sh" <<'X'
kwin_wayland --virtual --width 1280 --height 800 --socket okna-smoke --no-lockscreen >"$T/log" 2>&1 & K=$!
for _ in $(seq 80); do [ -S "$XDG_RUNTIME_DIR/okna-smoke" ] && break; sleep 0.1; done
sleep 0.7
export WAYLAND_DISPLAY=okna-smoke QT_QPA_PLATFORM=wayland
E="qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects"
W=; command -v kdialog >/dev/null && { kdialog --msgbox test >/dev/null 2>&1 & W=$!; }
[ "$($E.loadEffect "$ID")" = true ] || { echo "efekt się nie wczytał"; kill $K $W; exit 1; }
sleep 1.2
for _ in 1 2 3 4 5 6; do
  qdbus6 org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.invokeShortcut OknaGest || { echo "brak skrótu"; kill $K $W; exit 1; }
  sleep 0.6
done
R=0
[ "$($E.isEffectLoaded "$ID" 2>/dev/null)" = true ] || { echo "KWin nie przeżył próby"; R=1; }
$E.unloadEffect "$ID" >/dev/null 2>&1; sleep 0.3
kill -0 $K 2>/dev/null || { echo "KWin padł przy wyładowaniu"; R=1; }
[ -n "$W" ] && kill $W 2>/dev/null; kill $K 2>/dev/null; wait $K 2>/dev/null
exit $R
X
export T ID XDG_CONFIG_HOME="$T/config" XDG_CACHE_HOME="$T/cache" XDG_DATA_HOME="$T/data" XDG_RUNTIME_DIR="$T/run" KDE_DEBUG=1
unset WAYLAND_DISPLAY DISPLAY DBUS_SESSION_BUS_ADDRESS KDE_FULL_SESSION
ulimit -c 0
timeout 40 dbus-run-session --config-file="$T/bus.conf" -- bash "$T/inner.sh" || { echo "Próba nieudana:"; grep -v "time query" "$T/log" | tail -5; exit 1; }
if grep -q "okna-gest:" "$T/log"; then echo "Silnik się nie podpiął:"; grep "okna-gest:" "$T/log"; exit 1; fi
echo "Próba w KWin bez ekranu udana."
