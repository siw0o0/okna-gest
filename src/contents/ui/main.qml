// SPDX-License-Identifier: GPL-2.0-or-later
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

    // KWin przy każdym pokazaniu efektu buduje delegata od zera, a przy schowaniu go niszczy.
    // Dlatego delegat jest pustą ramką, a właściwe sceny (po jednej na ekran) żyją stale i są
    // tylko do niej podpinane. Odpięta scena nic nie rysuje: miniatury bez okna nie mają źródła.
    // Silnik natywny (native/). null = moduł nie pasuje do tej wersji KWin i działa sama wersja QML.
    property QtObject motor: null

    Component.onCompleted: {
        const component = Qt.createComponent("Native.qml");
        const candidate = component.status === Component.Ready ? component.createObject(effect) : null;
        if (candidate && candidate.attach(effect)) {
            motor = candidate;
        } else {
            console.warn("okna-gest: bez silnika natywnego, wersja QML.", component.errorString());
            candidate?.destroy();
        }
    }

    Connections {
        target: effect.motor
        function onFactorChanged() { effect.partialActivationFactor = effect.motor.factor; }
        function onOpenChanged() { effect.activated = effect.motor.open; }
        function onAwakeChanged() {
            if (effect.motor.awake) effect.frames.forEach(frame => effect.attachScene(frame));
            else effect.parkScenes();
        }
        function onPrime(on) {
            if (on) effect.frames.forEach(frame => effect.attachScene(frame));
            else effect.parkScenes();
        }
    }

    // Puste ramki istniejących widoków. Z silnikiem natywnym żyją między gestami.
    property var frames: []

    delegate: Component {
        FocusScope {
            id: frame
            focus: true
            readonly property QtObject output: KWinComponents.SceneView.screen
            Component.onCompleted: {
                effect.frames.push(frame);
                if (!effect.motor || effect.motor.awake) effect.attachScene(frame);
            }
            Component.onDestruction: effect.frames = effect.frames.filter(f => f !== frame)
        }
    }

    Instantiator {
        id: scenes
        model: KWinComponents.Workspace.screens
        delegate: ScreenView {
            required property var modelData
            output: modelData
        }
    }

    function attachScene(frame) {
        for (let i = 0; i < scenes.count; ++i) {
            const scene = scenes.objectAt(i);
            if (scene && scene.output === frame.output) {
                scene.prepare();
                scene.parent = frame;
                return;
            }
        }
    }

    // Sceny celowo nie odpinamy ręcznie: visible = false działa dopiero w następnym obiegu pętli,
    // więc mignęłaby pusta klatka. Qt odpina ją samo, gdy KWin niszczy ramkę.
    onVisibleChanged: if (!visible) parkScenes()

    function parkScenes() {
        for (let i = 0; i < scenes.count; ++i) {
            const scene = scenes.objectAt(i);
            if (!scene) continue;
            scene.park();
            // Silnik już wyłączył rysowanie, a odpięte miniatury nie obciążają karty w tle.
            if (motor) scene.parent = null;
        }
    }

    // Zmiana zestawu ekranów tworzy sceny od nowa – otwarty widok zostałby wtedy pusty.
    Connections {
        target: KWinComponents.Workspace
        function onScreensChanged() {
            if (effect.motor) return; // silnik sam przebudowuje widoki
            factorAnimation.stop();
            effect.gestureInProgress = false;
            effect.activated = false;
            effect.partialActivationFactor = 0;
            effect.visible = false;
        }
    }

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
        if (motor) { motor.setOpen(true); return; }
        gestureInProgress = false;
        visible = true;
        activated = true;
        animateTo(1);
    }

    function deactivate() {
        if (motor) { motor.setOpen(false); return; }
        gestureInProgress = false;
        activated = false;
        animateTo(0);
    }

    function toggle() {
        if (activated) deactivate(); else activate();
    }

    // Krzywa gestu: na starcie ruch ~3x szybszy niż palce, potem łagodnie dochodzi do końca.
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
    // Z silnikiem natywnym tylko rezerwuje gest w KWin; ruch palców silnik czyta sam.
    component GesturePair: Item {
        id: pair
        required property int fingers

        KWinComponents.SwipeGestureHandler {
            direction: KWinComponents.SwipeGestureHandler.Direction.Up
            fingerCount: pair.fingers
            deviceType: KWinComponents.SwipeGestureHandler.Device.Touchpad
            onProgressChanged: {
                if (!effect.motor && !effect.activated && progress > 0)
                    effect.follow(effect.ease(progress));
            }
            onActivated: {
                if (!effect.motor && !effect.activated) effect.activate();
            }
            // KWin uznaje gest za „anulowany”, gdy palce nie dojechały do końca progu.
            // Od 20% wysunięcia i tak dokańczamy otwieranie.
            onCancelled: {
                if (effect.motor || effect.activated) return;
                if (effect.partialActivationFactor >= effect.releaseThreshold) effect.activate();
                else effect.deactivate();
            }
        }

        KWinComponents.SwipeGestureHandler {
            direction: KWinComponents.SwipeGestureHandler.Direction.Down
            fingerCount: pair.fingers
            deviceType: KWinComponents.SwipeGestureHandler.Device.Touchpad
            onProgressChanged: {
                if (!effect.motor && effect.activated && progress > 0)
                    effect.follow(1 - effect.ease(progress));
            }
            onActivated: {
                if (!effect.motor && effect.activated) effect.deactivate();
            }
            // Analogicznie przy zamykaniu: od 20% schowania dokańczamy zamykanie.
            onCancelled: {
                if (effect.motor || !effect.activated) return;
                if (effect.partialActivationFactor <= 1 - effect.releaseThreshold) effect.deactivate();
                else effect.activate();
            }
        }
    }

    GesturePair { fingers: 3 }
    GesturePair { fingers: 4 }

    KWinComponents.ShortcutHandler {
        name: "OknaGest"
        text: Qt.locale().name.startsWith("pl") ? "Pokaż okna (gest okien)" : "Show windows (Window Gesture)"
        sequence: ""
        onActivated: effect.toggle()
    }

    //DEBUG-START
    // Tylko do testów: zamraża efekt na zadanym etapie gestu.
    function debugHold(value) {
        if (motor) { motor.hold(motor.awake ? 0 : value); return; }
        if (visible) { gestureInProgress = false; activated = false; visible = false; }
        else follow(value);
    }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg0"; text: "dbg 0"; sequence: ""; onActivated: effect.debugHold(0) }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg5"; text: "dbg 0.5"; sequence: ""; onActivated: effect.debugHold(0.5) }
    KWinComponents.ShortcutHandler { name: "OknaGestDbg1"; text: "dbg 1"; sequence: ""; onActivated: effect.debugHold(1) }
    //DEBUG-END
}
