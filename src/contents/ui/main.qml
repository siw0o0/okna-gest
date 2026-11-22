import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.kwin as KWinComponents

KWinComponents.SceneEffect {
    id: effect

    // Stan docelowy: true = okna rozłożone.
    property bool activated: false
    // 0 = okna na swoich miejscach, 1 = okna rozłożone w siatkę.
    // Nazwy partialActivationFactor i gestureInProgress są wymagane przez WindowHeapDelegate z KWin.
    property real partialActivationFactor: 0
    property bool gestureInProgress: false
    readonly property bool animating: factorAnimation.running
    // Po puszczeniu palców: od tylu procent ruchu gest jest dokańczany.
    readonly property real releaseThreshold: 0.2
    // Własny czas animacji – celowo niezależny od Kirigami.Units, bo w systemie
    // animacje są wyłączone (AnimationDurationFactor=0), co dawało przeskok.
    readonly property int animationDuration: 350

    delegate: Component { ScreenView {} }

    NumberAnimation {
        id: factorAnimation
        target: effect
        property: "partialActivationFactor"
        easing.type: Easing.OutCubic
        onFinished: {
            if (!effect.activated && !effect.gestureInProgress)
                effect.visible = false;
        }
    }

    function animateTo(value) {
        factorAnimation.stop();
        // Czas proporcjonalny do pozostałej drogi, żeby dokończenie po puszczeniu palców
        // miało podobną prędkość jak pełna animacja.
        factorAnimation.duration = Math.max(150, animationDuration * Math.abs(value - partialActivationFactor));
        factorAnimation.from = partialActivationFactor;
        factorAnimation.to = value;
        factorAnimation.start();
    }

    function activate() {
        gestureInProgress = false;
        visible = true;
        activated = true;
        animateTo(1);
    }

    function deactivate() {
        gestureInProgress = false;
        activated = false;
        animateTo(0);
    }

    function toggle() {
        if (activated) deactivate(); else activate();
    }

    // Krzywa gestu: na starcie ruch ~3x szybszy niż palce (nadrabia ~70 ms, które KWin
    // potrzebuje na zbudowanie sceny), potem łagodnie dochodzi do końca.
    function ease(p) {
        const x = Math.max(0, Math.min(1, p));
        return 1 - (1 - x) * (1 - x) * (1 - x);
    }

    // Śledzenie palców: współczynnik ustawiany wprost, bez animacji.
    function follow(value) {
        factorAnimation.stop();
        gestureInProgress = true;
        visible = true;
        partialActivationFactor = Math.max(0, Math.min(1, value));
    }

    // Para gestów (w górę otwiera, w dół zamyka) dla zadanej liczby palców.
    component GesturePair: Item {
        id: pair
        required property int fingers

        KWinComponents.SwipeGestureHandler {
            direction: KWinComponents.SwipeGestureHandler.Direction.Up
            fingerCount: pair.fingers
            deviceType: KWinComponents.SwipeGestureHandler.Device.Touchpad
            onProgressChanged: {
                if (!effect.activated && progress > 0)
                    effect.follow(effect.ease(progress));
            }
            onActivated: {
                if (!effect.activated) effect.activate();
            }
            // KWin uznaje gest za „anulowany”, gdy palce nie dojechały do końca progu.
            // Od 20% wysunięcia i tak dokańczamy otwieranie.
            onCancelled: {
                if (effect.activated) return;
                if (effect.partialActivationFactor >= effect.releaseThreshold) effect.activate();
                else effect.deactivate();
            }
        }

        KWinComponents.SwipeGestureHandler {
            direction: KWinComponents.SwipeGestureHandler.Direction.Down
            fingerCount: pair.fingers
            deviceType: KWinComponents.SwipeGestureHandler.Device.Touchpad
            onProgressChanged: {
                if (effect.activated && progress > 0)
                    effect.follow(1 - effect.ease(progress));
            }
            onActivated: {
                if (effect.activated) effect.deactivate();
            }
            // Analogicznie przy zamykaniu: od 20% schowania dokańczamy zamykanie.
            onCancelled: {
                if (!effect.activated) return;
                if (effect.partialActivationFactor <= 1 - effect.releaseThreshold) effect.deactivate();
                else effect.activate();
            }
        }
    }

    GesturePair { fingers: 3 }
    GesturePair { fingers: 4 }

    KWinComponents.ShortcutHandler {
        name: "OknaGest"
        text: "Pokaż okna (efekt Okna pod gestem)"
        sequence: ""
        onActivated: effect.toggle()
    }

    //DEBUG-START
    // Tylko do testów: zamraża efekt na zadanym etapie gestu.
    function debugHold(value) {
        if (visible) { gestureInProgress = false; activated = false; visible = false; }
        else follow(value);
    }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg0"; text: "dbg 0"; sequence: ""; onActivated: effect.debugHold(0) }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg5"; text: "dbg 0.5"; sequence: ""; onActivated: effect.debugHold(0.5) }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg1"; text: "dbg 1"; sequence: ""; onActivated: effect.debugHold(1) }
    //DEBUG-END
}
