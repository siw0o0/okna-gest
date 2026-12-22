// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once
#include <QObject>
#include <QPointer>
#include <QTimer>
#include <QtQml/qqmlextensionplugin.h>
#include <chrono>
#include <deque>
#include <memory>

namespace KWin { class QuickSceneEffect; }

// Przestrzeń nazw zależna od wersji: KWin nie wyładowuje bibliotek, więc po wdrożeniu nowej
// stara wciąż siedzi w procesie i nie mogą się pomylić.
namespace OKNA_NS {

class SwipeSpy;

/**
 * Silnik gestu. Robi dwie rzeczy, których nie da się zrobić z QML:
 *  1. trzyma widoki efektu (kontekst GL, shadery, bufory) między gestami – normalnie KWin
 *     niszczy je przy każdym schowaniu i buduje od nowa,
 *  2. liczy położenie okien na czas wyświetlenia każdej klatki: 1:1 z palcami, a po puszczeniu
 *     sprężyną, która przejmuje prędkość palców.
 */
class Motor : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool supported READ supported CONSTANT)
    Q_PROPERTY(bool awake READ awake NOTIFY awakeChanged)
    Q_PROPERTY(bool open READ open NOTIFY openChanged)
    Q_PROPERTY(double factor READ factor NOTIFY factorChanged)
    // Droga palców od zamknięcia do pełnego rozłożenia, w jednostkach libinput.
    Q_PROPERTY(double travel MEMBER m_travel)
    // Czas reakcji sprężyny w sekundach (mniej = szybciej).
    Q_PROPERTY(double response MEMBER m_response)
    // Po ilu ms bez gestu oddać bufory obrazu (kontekst i shadery zostają).
    Q_PROPERTY(int trimDelay MEMBER m_trimDelay)

public:
    explicit Motor(QObject *parent = nullptr);
    ~Motor() override;

    bool supported() const;
    bool awake() const { return m_awake; }
    bool open() const { return m_open; }
    double factor() const { return m_x; }

    Q_INVOKABLE bool attach(QObject *effect);
    Q_INVOKABLE void setOpen(bool open);
    Q_INVOKABLE void hold(double value); // tylko do testów

    Q_INVOKABLE void swipeBegin(int fingers);
    Q_INVOKABLE void swipeUpdate(double dx, double dy, double timeMs);
    Q_INVOKABLE void swipeEnd(double timeMs, bool cancelled);

    void fingersResting(int fingers);

    // Wołane z podmienionych metod efektu.
    void step(double presentMs);
    void afterPaint();

#ifdef OKNA_TEST
    Q_INVOKABLE void testSwipe(int phase, double dy);
#endif

Q_SIGNALS:
    // Rozgrzewka: podepnij / odepnij sceny bez pokazywania efektu.
    void prime(bool on);
    void awakeChanged();
    void openChanged();
    void factorChanged();

private:
    enum class Axis { None, Vertical, Other };
    struct Sample { double t; double p; };

    void warmUp();
    void beginPriming(int frames);
    void renderPriming();
    void endPriming();
    void coolDown();
    void trim();
    void untrim();
    bool wake();
    void sleep();
    void reset();
    void setX(double x);
    void setTarget(bool open);
    double velocity(double now, double window) const;
    static double rubber(double p);
    static double unrubber(double x);

    QPointer<KWin::QuickSceneEffect> m_effect;
    std::unique_ptr<SwipeSpy> m_spy;
    QTimer m_warmTimer;
    bool m_warm = false;
    bool m_priming = false;
    int m_primeFrames = 0;
    QTimer m_primeTimer;
    QTimer m_trimTimer;
    bool m_trimmed = false;
    int m_trimStage = 0;
    int m_trimDelay = 20000;
    bool m_awake = false;
    bool m_open = false;
    bool m_tracking = false;
    bool m_springing = false;
    bool m_sleepQueued = false;

    int m_fingers = 0;
    Axis m_axis = Axis::None;
    double m_accX = 0, m_accY = 0, m_base = 0;
    std::deque<Sample> m_samples;

    double m_x = 0, m_v = 0, m_lastStep = 0;
    double m_travel = 260, m_response = 0.36;
};

class Plugin : public QQmlExtensionPlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
public:
    void registerTypes(const char *uri) override;
};

}
