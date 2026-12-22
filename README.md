# Window Gesture (okna-gest)

A macOS-style "show all windows" gesture for KDE Plasma 6 on Kubuntu. Swipe up with 3 or 4 fingers
and your windows spread out; swipe down and they return. Unlike the stock Overview there is no
virtual desktop bar.

- Windows follow your fingers 1:1. A quick flick is enough, and you can reverse or catch them mid-air.
- The first frame takes about 1 ms to prepare, compared with about 22 ms for the same effect in plain QML.
- Nothing runs between gestures, and graphics memory is given back after 30 seconds.

*Unofficial project, not affiliated with KDE.* [Po polsku](#po-polsku)

## Requirements

Plasma 6 on **Wayland**, x86-64, a Kubuntu/Debian-based system and a touchpad.
Developed and tested only on Kubuntu 26.04 with KWin 6.6.7. Other versions may work, but are untested.

## Install

```bash
git clone https://github.com/siw0o0/okna-gest.git
cd okna-gest
./install.sh
```

The script lists any missing packages, builds the effect, tries it in a separate off-screen KWin and
only then enables it. No root is needed apart from installing those packages. Keep the folder, as
it is used for rebuilds. To remove everything: `./uninstall.sh`.

The installer offers to turn off the stock Overview, because it uses the same 4-finger swipe.
If you use several virtual desktops stacked vertically, 3-finger swipes may clash as well.

## Please read: how it works

`src/` is a normal QML effect. `native/` is a small C++ library loaded **into KWin itself**. It
replaces three virtual methods of this one effect object, which KWin offers no public API for. A bug
there could crash your desktop session, so there are safeguards:

- the library refuses to run unless KWin's build ID matches exactly the one it was built for;
  the effect then falls back to the slower QML version,
- after a KWin update, a user service (`okna-gest-auto`) rebuilds it at login. It downloads KWin's
  sources for that version from invent.kde.org and tests the result off-screen first,
- if that fails, nothing is changed and you get a notification.

Log: `journalctl --user -u okna-gest-auto`

## Tuning

Edit `src/contents/ui/Native.qml`, then run `./install.sh` again:

| Setting | Meaning |
|---|---|
| `travel` | how far your fingers move for a full spread (more = heavier) |
| `response` | how quickly windows settle after release, in seconds |
| `trimDelay` | idle time before graphics memory is released, in ms |

## Po polsku

Gest „pokaż wszystkie okna” w stylu macOS dla Plasmy 6 na Kubuntu: 3 lub 4 palce w górę rozkładają
okna, w dół je składają. Wymaga sesji Wayland i procesora x86-64. Testowane tylko na Kubuntu 26.04
z KWin 6.6.7.

Instalacja: `./install.sh` (wypisze brakujące pakiety), usunięcie: `./uninstall.sh`. Folderu nie
kasuj, bo służy do przebudowy po aktualizacjach KWin. Część w C++ działa wewnątrz KWin, więc błąd
mógłby wywrócić sesję. Dlatego działa tylko z dokładnie tą wersją KWin, dla której powstała, a każda
przebudowa przechodzi najpierw próbę bez ekranu.

## License

GPL-2.0-or-later, see [LICENSE](LICENSE). Uses KWin's window layout components at run time.
