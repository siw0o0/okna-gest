# Okna — gest

Własny efekt KWin pokazujący okna po geście 3 lub 4 palcami, używany zamiast wbudowanego Przeglądu.

- `src/` – efekt w QML. Działa samodzielnie.
- `native/` – silnik gestu w C++: trzyma widoki gotowe między gestami i liczy ruch na każdą klatkę
  (1:1 z palcami, pęd po puszczeniu, sprężyna).

Wdrożenie: `./deploy.sh <id> [--release]`, np. `./deploy.sh okna-gest-10 --release`. KWin buforuje QML
i biblioteki, więc każde wdrożenie musi dostać nowe Id.

**Po aktualizacji KWin** silnik przestaje pasować (sprawdza build-id biblioteki) i efekt sam wraca do
wersji QML. Przy najbliższym logowaniu `auto.sh` (usługa `okna-gest-auto`) buduje nowy silnik, sprawdza
go w osobnym KWin bez ekranu (`native/smoke.sh`) i wdraża. Gdy się nie uda, nic nie zmienia i powiadamia.

    systemctl --user enable "$PWD/systemd/okna-gest-auto.service"   # włączenie
    journalctl --user -u okna-gest-auto                             # przebieg

Tempo gestu: `travel` (droga palców) i `response` (szybkość sprężyny) w `src/contents/ui/Native.qml`.
