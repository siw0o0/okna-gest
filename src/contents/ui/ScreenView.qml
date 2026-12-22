// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import Qt5Compat.GraphicalEffects
import org.kde.kirigami as Kirigami
import org.kde.kwin as KWinComponents
import org.kde.kwin.private.effects

FocusScope {
    // Id celowo "targetScreen": WindowHeap/WindowHeapDelegate z KWin odwołują się do tej nazwy.
    id: targetScreen
    focus: true

    required property QtObject output
    width: output.geometry.width
    height: output.geometry.height

    // Rozmycie dołącza od drugiej klatki: przygotowanie jego shaderów (~5 ms) opóźniałoby pierwszą.
    property bool firstFrameShown: false
    Connections {
        target: targetScreen.Window.window
        enabled: !targetScreen.firstFrameShown
        function onAfterFrameEnd() { targetScreen.firstFrameShown = true; }
    }

    // Wołane tuż przed podpięciem sceny do widoku.
    function prepare() {
        firstFrameShown = false;
        heap.resetSelected();
    }

    // Wołane po schowaniu. Wartość inna niż -1, bo zamykane okno dostaje index = -1, uznałoby się
    // za zaznaczone i WindowHeapDelegate sypałby błędem o braku okna.
    function park() {
        heap.selectedIndex = -2;
    }
    Component.onCompleted: park()
    readonly property real factor: effect.partialActivationFactor

    Keys.onEscapePressed: effect.deactivate()

    KWinComponents.WindowModel { id: stackModel }

    // Tapeta + widżety pulpitu.
    KWinComponents.DesktopBackground {
        id: background
        anchors.fill: parent
        activity: KWinComponents.Workspace.currentActivity
        desktop: KWinComponents.Workspace.currentDesktop
        outputName: targetScreen.output.name
    }

    // Rozmyta kopia tapety, liczona na obrazie pomniejszonym 4x (16x mniej pikseli dla GPU,
    // a po rozmyciu różnicy nie widać). Gest zmienia tylko jej przezroczystość.
    ShaderEffectSource {
        id: smallBackground
        width: Math.ceil(targetScreen.width / 4)
        height: Math.ceil(targetScreen.height / 4)
        sourceItem: background
        textureSize: Qt.size(width, height)
        visible: false
    }
    FastBlur {
        width: smallBackground.width
        height: smallBackground.height
        source: smallBackground
        radius: 32
        cached: true
        transformOrigin: Item.TopLeft
        transform: Scale {
            xScale: targetScreen.width / smallBackground.width
            yScale: targetScreen.height / smallBackground.height
        }
        opacity: targetScreen.factor
        visible: opacity > 0 && targetScreen.firstFrameShown
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.3 * targetScreen.factor
    }

    TapHandler {
        onTapped: effect.deactivate()
    }

    WindowHeap {
        id: heap
        anchors.fill: parent
        focus: true
        padding: Kirigami.Units.largeSpacing
        organized: effect.activated
        // Zero poza stanem rozłożonym: układ zmieniony, gdy scena była schowana,
        // ma być gotowy od razu, a nie dojeżdżać w trakcie gestu.
        animationDuration: effect.activated && Number.isInteger(effect.partialActivationFactor) ? effect.animationDuration : 0
        model: KWinComponents.WindowFilterModel {
            activity: KWinComponents.Workspace.currentActivity
            desktop: KWinComponents.Workspace.currentDesktop
            screenName: targetScreen.output.name
            windowModel: stackModel
            minimizedWindows: true
            windowType: ~KWinComponents.WindowFilterModel.Dock &
                        ~KWinComponents.WindowFilterModel.Desktop &
                        ~KWinComponents.WindowFilterModel.Notification &
                        ~KWinComponents.WindowFilterModel.CriticalNotification
        }
        delegate: WindowHeapDelegate {
            windowHeap: heap
            // Jak w Przeglądzie KWin: miniatury rysowane we współrzędnych całego ekranu,
            // więc przy 0 leżą dokładnie na oknach, a przy 1 w siatce.
            contentItemParent: targetScreen
            partialActivationFactor: effect.partialActivationFactor
            // Wyłącza wewnętrzne animacje miniatur, dopóki współczynnik jest „w drodze”
            // (gest albo dokańczanie po puszczeniu palców) – inaczej okna się spóźniają.
            gestureInProgress: !Number.isInteger(effect.partialActivationFactor)
        }
        onActivated: effect.deactivate()
    }

    // Panele: zostają na miejscu i znikają w miarę rozkładania okien.
    Repeater {
        model: KWinComponents.WindowFilterModel {
            activity: KWinComponents.Workspace.currentActivity
            desktop: KWinComponents.Workspace.currentDesktop
            screenName: targetScreen.output.name
            windowModel: stackModel
            windowType: KWinComponents.WindowFilterModel.Dock
        }
        KWinComponents.WindowThumbnail {
            required property QtObject window
            wId: window.internalId
            x: window.x - targetScreen.output.geometry.x
            y: window.y - targetScreen.output.geometry.y
            width: window.width
            height: window.height
            z: 10
            opacity: 1 - targetScreen.factor
            visible: opacity > 0
        }
    }
}
