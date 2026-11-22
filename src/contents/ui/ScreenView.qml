import QtQuick
import Qt5Compat.GraphicalEffects
import org.kde.kirigami as Kirigami
import org.kde.kwin as KWinComponents
import org.kde.kwin.private.effects

FocusScope {
    // Id celowo "targetScreen": WindowHeap/WindowHeapDelegate z KWin odwołują się do tej nazwy.
    id: targetScreen
    focus: true

    readonly property QtObject output: KWinComponents.SceneView.screen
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

    // Rozmyta kopia liczona raz (stały promień), gest zmienia tylko jej przezroczystość.
    FastBlur {
        anchors.fill: background
        source: background
        radius: 64
        cached: true
        opacity: targetScreen.factor
        visible: opacity > 0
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
        animationDuration: effect.animationDuration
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
