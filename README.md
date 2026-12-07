# Okna — gest

Własny efekt KWin (QML) pokazujący okna po geście, używany zamiast wbudowanego Przeglądu.

Wdrożenie: `./deploy.sh <id> [--release]`, np. `./deploy.sh oknagest-dev3`. KWin buforuje QML efektu,
więc każde wdrożenie zmian musi dostać nowe Id (inaczej zostaje stara wersja do restartu sesji).
Potem włącz efekt w Ustawieniach systemu → Efekty pulpitu i przypisz gest.
