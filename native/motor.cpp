// SPDX-License-Identifier: GPL-2.0-or-later
#include "motor.h"

#include "effect/effecthandler.h"
#include "effect/quickeffect.h"
#include "input.h"
#include "input_event.h"
#include "input_event_spy.h"

#include <QDebug>
#include <QQuickItem>
#include <QQuickWindow>
#include <QScreen>
#include <QtQml/qqml.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <dlfcn.h>
#include <elf.h>
#include <link.h>

namespace OKNA_NS {

using namespace KWin;

// ---------------------------------------------------------------------------------------------
// Zgodność: moduł używa wewnętrznego układu klas KWin, więc działa wyłącznie z dokładnie tą
// biblioteką, z którą go zbudowano (porównanie build-id). Inaczej efekt wraca do wersji QML.

static QByteArray kwinBuildId()
{
    Dl_info info;
    // Adres funkcji, nie zmiennej: zmienne z biblioteki linker potrafi skopiować do pliku kwin_wayland.
    void *symbol = dlsym(RTLD_DEFAULT, "_ZNK4KWin16QuickSceneEffect9isRunningEv");
    if (!symbol || !dladdr(symbol, &info)) {
        return {};
    }
    struct Ctx { void *base; QByteArray id; } ctx{info.dli_fbase, {}};
    dl_iterate_phdr([](dl_phdr_info *i, size_t, void *data) {
        auto c = static_cast<Ctx *>(data);
        if (reinterpret_cast<void *>(i->dlpi_addr) != c->base) {
            return 0;
        }
        for (int n = 0; n < i->dlpi_phnum; ++n) {
            if (i->dlpi_phdr[n].p_type != PT_NOTE) {
                continue;
            }
            auto p = reinterpret_cast<const char *>(i->dlpi_addr + i->dlpi_phdr[n].p_vaddr);
            const auto end = p + i->dlpi_phdr[n].p_memsz;
            while (p + sizeof(ElfW(Nhdr)) <= end) {
                auto h = reinterpret_cast<const ElfW(Nhdr) *>(p);
                const char *name = p + sizeof(*h);
                const char *desc = name + ((h->n_namesz + 3) & ~3u);
                if (h->n_type == NT_GNU_BUILD_ID && h->n_namesz == 4 && !memcmp(name, "GNU", 4)) {
                    c->id = QByteArray(desc, h->n_descsz).toHex();
                    return 1;
                }
                p = desc + ((h->n_descsz + 3) & ~3u);
            }
        }
        return 1;
    }, &ctx);
    return ctx.id;
}

// ---------------------------------------------------------------------------------------------
// Podmiana trzech metod wirtualnych w tym jednym obiekcie efektu (klasa ScriptedQuickSceneEffect
// nie jest eksportowana, więc nie można po niej dziedziczyć).

static Motor *s_motor = nullptr;

using IsActiveFn = bool (*)(const Effect *);
using PrePaintFn = void (*)(Effect *, ScreenPrePaintData &, std::chrono::milliseconds);
using PostPaintFn = void (*)(Effect *);
static IsActiveFn s_isActive;
static PrePaintFn s_prePaint;
static PostPaintFn s_postPaint;

static bool isActiveHook(const Effect *e)
{
    // Uśpione widoki istnieją, ale efekt nie bierze udziału w rysowaniu.
    if (s_motor && !s_motor->awake()) {
        return false;
    }
    return s_isActive(e);
}
static void prePaintHook(Effect *e, ScreenPrePaintData &data, std::chrono::milliseconds present)
{
    if (s_motor) {
        s_motor->step(present.count());
    }
    s_prePaint(e, data, present);
}
static void postPaintHook(Effect *e)
{
    s_postPaint(e);
    if (s_motor) {
        s_motor->afterPaint();
    }
}

template<typename F>
static size_t slotOf(F method)
{
    // Itanium C++ ABI (x86-64): wskaźnik na metodę wirtualną = 1 + przesunięcie w tablicy.
    uintptr_t raw[2];
    static_assert(sizeof(method) == sizeof(raw));
    memcpy(raw, &method, sizeof(raw));
    Q_ASSERT(raw[0] & 1);
    return (raw[0] - 1) / sizeof(void *);
}

struct LastVirtual : QuickSceneEffect {
    static size_t slot() { return slotOf(&LastVirtual::initialProperties); }
};

static void patch(QuickSceneEffect *effect)
{
    const size_t count = LastVirtual::slot() + 1;
    void ***vptr = reinterpret_cast<void ***>(effect);
    void **original = *vptr;
    // Dwa wpisy przed tablicą to offset-to-top i RTTI. Kopia celowo żyje do końca procesu.
    void **copy = new void *[count + 2];
    std::copy(original - 2, original + count, copy);
    void **table = copy + 2;
    const size_t a = slotOf(&Effect::isActive), b = slotOf(&Effect::prePaintScreen), c = slotOf(&Effect::postPaintScreen);
    s_isActive = reinterpret_cast<IsActiveFn>(table[a]);
    s_prePaint = reinterpret_cast<PrePaintFn>(table[b]);
    s_postPaint = reinterpret_cast<PostPaintFn>(table[c]);
    table[a] = reinterpret_cast<void *>(&isActiveHook);
    table[b] = reinterpret_cast<void *>(&prePaintHook);
    table[c] = reinterpret_cast<void *>(&postPaintHook);
    *vptr = table;
}

// ---------------------------------------------------------------------------------------------

class SwipeSpy : public InputEventSpy
{
public:
    explicit SwipeSpy(Motor *m) : m(m) {}
    static double ms(std::chrono::microseconds t) { return t.count() / 1000.0; }
    void holdGestureBegin(PointerHoldGestureBeginEvent *e) override { m->fingersResting(e->fingerCount); }
    void swipeGestureBegin(PointerSwipeGestureBeginEvent *e) override { m->swipeBegin(e->fingerCount); }
    void swipeGestureUpdate(PointerSwipeGestureUpdateEvent *e) override { m->swipeUpdate(e->delta.x(), e->delta.y(), ms(e->time)); }
    void swipeGestureEnd(PointerSwipeGestureEndEvent *e) override { m->swipeEnd(ms(e->time), false); }
    void swipeGestureCancelled(PointerSwipeGestureCancelEvent *e) override { m->swipeEnd(ms(e->time), true); }

private:
    Motor *m;
};

Motor::Motor(QObject *parent)
    : QObject(parent)
{
    m_warmTimer.setSingleShot(true);
    connect(&m_warmTimer, &QTimer::timeout, this, [this] {
        warmUp();
        beginPriming(3);
    });
    m_trimTimer.setSingleShot(true);
    connect(&m_trimTimer, &QTimer::timeout, this, &Motor::trim);
    m_primeTimer.setSingleShot(true);
    connect(&m_primeTimer, &QTimer::timeout, this, &Motor::renderPriming);
}

Motor::~Motor()
{
    if (s_motor == this) {
        s_motor = nullptr;
    }
}

bool Motor::supported() const
{
    static const bool ok = kwinBuildId() == QByteArray(KWIN_BUILD_ID);
    return ok;
}

bool Motor::attach(QObject *object)
{
    auto effect = qobject_cast<QuickSceneEffect *>(object);
    if (!supported() || !effect || s_motor || !input()) {
        qWarning() << "okna-gest: silnik niepodpięty; KWin zgodny:" << supported() << kwinBuildId()
                   << "efekt:" << bool(effect) << "zajęty:" << bool(s_motor);
        return false;
    }
    m_effect = effect;
    s_motor = this;
    patch(effect);
    m_spy = std::make_unique<SwipeSpy>(this);
    input()->installInputEventSpy(m_spy.get());

    // Zmiana ekranów: widoki trzeba zbudować od nowa. Kolejka, bo KWin i QML muszą skończyć swoje.
    const auto rebuild = [this] {
        reset();
        QMetaObject::invokeMethod(this, &Motor::coolDown, Qt::QueuedConnection);
        m_warmTimer.start(800);
    };
    connect(effects, &EffectsHandler::screenAdded, this, rebuild);
    connect(effects, &EffectsHandler::screenRemoved, this, rebuild);
    connect(effects, &EffectsHandler::screenLockingChanged, this, [this](bool locked) {
        if (locked) {
            reset();
        }
    });
    m_warmTimer.start(300);
    return true;
}

// Buduje widoki, zanim będą potrzebne, i od razu oddaje klawiaturę i mysz.
void Motor::warmUp()
{
    if (!m_effect || m_warm) {
        return;
    }
    if (effects->activeFullScreenEffect() || effects->isScreenLocked()) {
        m_warmTimer.start(1000);
        return;
    }
    m_effect->setRunning(true);
    if (!m_effect->isRunning()) {
        m_warmTimer.start(1000);
        return;
    }
    effects->ungrabKeyboard();
    effects->stopMouseInterception(m_effect);
    effects->setActiveFullScreenEffect(nullptr);
    m_warm = true;
}

// Rozgrzewka: kilka klatek wyrenderowanych do niewidocznego bufora, żeby shadery, ikony i czcionki
// były gotowe już przy pierwszym geście po zalogowaniu.
void Motor::beginPriming(int frames)
{
    if (!m_warm || m_awake || m_priming) {
        return;
    }
    m_priming = true;
    m_primeFrames = frames;
    Q_EMIT prime(true);
    setX(0.5);
    effects->addRepaintFull(); // zwykła klatka pulpitu wypełnia przy okazji miniatury
    m_primeTimer.start(frames > 1 ? 100 : 0);
}

void Motor::renderPriming()
{
    if (!m_priming || !m_effect) {
        return;
    }
    const auto screens = effects->screens();
    for (LogicalOutput *screen : screens) {
        if (auto view = m_effect->viewForScreen(screen)) {
            view->update(nullptr);
        }
    }
    if (--m_primeFrames > 0) {
        effects->addRepaintFull();
        m_primeTimer.start(40);
    } else {
        endPriming();
    }
}

void Motor::endPriming()
{
    if (!m_priming) {
        return;
    }
    m_priming = false;
    m_primeTimer.stop();
    setX(0);
    Q_EMIT prime(false);
    m_trimTimer.start(m_trimDelay);
}

// Bufor obrazu wielkości ekranu jest potrzebny tylko podczas gestu. KWin alokuje go od nowa, gdy
// zmieni się rozmiar w pikselach, więc w spoczynku zmniejszamy go przez współczynnik skali –
// układ sceny się od tego nie zmienia.
void Motor::trim()
{
    if (!m_effect || !m_warm || m_awake || m_priming) {
        return;
    }
    m_trimmed = true;
    const auto screens = effects->screens();
    for (LogicalOutput *screen : screens) {
        if (auto view = m_effect->viewForScreen(screen)) {
            view->setDevicePixelRatio(m_trimStage % 2 ? 0.02 : 0.01);
            view->update(nullptr);
        }
    }
    // Sterownik (Mesa) odkłada zwolnione bufory na później i oddaje je systemowi dopiero przy
    // kolejnej operacji po ponad sekundzie. Dwie malutkie klatki w odstępach to wymuszają.
    if (++m_trimStage < 3) {
        m_trimTimer.start(2200);
    }
}

// Touchpad zgłasza spoczywające palce, zanim ruszą: to moment, żeby przygotować bufory z wyprzedzeniem.
void Motor::fingersResting(int fingers)
{
    if ((fingers == 3 || fingers == 4) && m_trimmed && !m_awake && !effects->isScreenLocked()) {
        untrim();
        beginPriming(1);
    }
}

void Motor::untrim()
{
    m_trimTimer.stop();
    m_trimStage = 0;
    if (!m_trimmed || !m_effect) {
        return;
    }
    m_trimmed = false;
    const auto screens = effects->screens();
    for (LogicalOutput *screen : screens) {
        if (auto view = m_effect->viewForScreen(screen)) {
            const QScreen *qscreen = view->window()->screen();
            view->setDevicePixelRatio(qscreen ? qscreen->devicePixelRatio() : 1.0);
        }
    }
}

void Motor::coolDown()
{
    endPriming();
    m_trimTimer.stop();
    m_trimStage = 0;
    m_trimmed = false; // widoki i tak powstaną od nowa
    if (!m_effect || !m_warm) {
        return;
    }
    // setRunning(false) oddaje klawiaturę bezwarunkowo, więc najpierw trzeba ją mieć.
    if (!effects->grabKeyboard(m_effect)) {
        QTimer::singleShot(500, this, &Motor::coolDown);
        return;
    }
    Effect *other = effects->activeFullScreenEffect();
    m_effect->setRunning(false);
    if (other && other != m_effect) {
        effects->setActiveFullScreenEffect(other);
    }
    m_warm = false;
    m_warmTimer.start(800);
}

bool Motor::wake()
{
    if (m_awake) {
        return true;
    }
    if (!m_effect || effects->activeFullScreenEffect() || effects->isScreenLocked()) {
        return false;
    }
    endPriming();
    if (!m_warm) {
        warmUp();
        if (!m_warm) {
            return false;
        }
    }
    if (!effects->grabKeyboard(m_effect)) {
        return false;
    }
    effects->startMouseInterception(m_effect, Qt::ArrowCursor);
    effects->setActiveFullScreenEffect(m_effect);
    untrim();
    m_awake = true;
    m_lastStep = 0;
    Q_EMIT awakeChanged();
    m_effect->activateView(m_effect->activeView());
    const auto screens = effects->screens();
    for (LogicalOutput *screen : screens) {
        if (auto view = m_effect->viewForScreen(screen)) {
            view->scheduleRepaint();
        }
    }
    return true;
}

void Motor::sleep()
{
    m_sleepQueued = false;
    if (!m_awake || m_tracking || m_springing || m_open || m_x != 0) {
        return; // gest zdążył zacząć się od nowa
    }
    m_awake = false;
    m_trimTimer.start(m_trimDelay);
    Q_EMIT awakeChanged();
    if (m_effect) {
        effects->ungrabKeyboard();
        effects->stopMouseInterception(m_effect);
        effects->setActiveFullScreenEffect(nullptr);
    }
    effects->addRepaintFull();
}

void Motor::reset()
{
    m_tracking = m_springing = false;
    m_axis = Axis::Other;
    m_v = 0;
    if (m_open) {
        m_open = false;
        Q_EMIT openChanged();
    }
    setX(0);
    sleep();
}

void Motor::setX(double x)
{
    if (x != m_x) {
        m_x = x;
        Q_EMIT factorChanged();
    }
}

void Motor::setTarget(bool open)
{
    m_tracking = false;
    m_springing = true;
    if (m_open != open) {
        m_open = open;
        Q_EMIT openChanged();
    }
    effects->addRepaintFull();
}

void Motor::setOpen(bool open)
{
    if (!m_awake && (!open || !wake())) {
        return;
    }
    if (m_tracking) {
        m_axis = Axis::Other;
    }
    setTarget(open);
}

void Motor::hold(double value)
{
    if (value > 0 && wake()) {
        m_springing = false;
        m_tracking = true;
        m_samples = {{0, value}};
        setX(value);
        effects->addRepaintFull();
    } else {
        reset();
    }
}

// Za końcem zakresu okna miękko hamują: najwyżej 5% poza układ, bez skoku prędkości na granicy.
static constexpr double s_give = 0.05;

double Motor::rubber(double p)
{
    return p <= 1 ? std::max(p, 0.0) : 1 + s_give * (1 - std::exp(-(p - 1) / s_give));
}

double Motor::unrubber(double x)
{
    return x <= 1 ? x : 1 - s_give * std::log(1 - std::min((x - 1) / s_give, 0.9));
}

// Prędkość z ostatnich window ms (regresja liniowa – pojedyncze skoki touchpada nie szarpią).
double Motor::velocity(double now, double window) const
{
    double n = 0, st = 0, sp = 0, stt = 0, stp = 0;
    for (const Sample &s : m_samples) {
        if (now - s.t > window) {
            continue;
        }
        const double t = (s.t - now) / 1000;
        n += 1; st += t; sp += s.p; stt += t * t; stp += t * s.p;
    }
    const double det = n * stt - st * st;
    if (n < 2 || det < 1e-9) {
        return 0;
    }
    return std::clamp((n * stp - st * sp) / det, -15.0, 15.0);
}

void Motor::swipeBegin(int fingers)
{
    m_fingers = fingers;
    m_axis = (fingers == 3 || fingers == 4) ? Axis::None : Axis::Other;
    m_accX = m_accY = 0;
    m_samples.clear();
}

void Motor::swipeUpdate(double dx, double dy, double t)
{
    if (m_axis == Axis::Other) {
        return;
    }
    m_accX += dx;
    m_accY += dy;
    if (m_axis == Axis::None) {
        const double ax = std::abs(m_accX), ay = std::abs(m_accY);
        if (ax >= 6 && ax >= ay) {
            m_axis = Axis::Other;
            return;
        }
        if (ay < 1.5 || ay <= ax) {
            return;
        }
        // Zamknięte okna i ruch w dół: nie ma czego robić, ale gest może jeszcze zawrócić.
        if (!m_awake && m_accY > 0) {
            return;
        }
        if (!wake()) {
            m_axis = Axis::Other;
            return;
        }
        m_axis = Axis::Vertical;
        // Złapanie w trakcie animacji: jedziemy od miejsca, w którym okna akurat są.
        m_base = m_x;
        m_tracking = true;
        m_springing = false;
        m_samples.push_back({t - 8, m_base});
    }
    m_samples.push_back({t, m_base - m_accY / m_travel});
    while (m_samples.size() > 32) {
        m_samples.pop_front();
    }
    effects->addRepaintFull();
}

void Motor::swipeEnd(double t, bool cancelled)
{
    const bool mine = m_axis == Axis::Vertical && m_tracking;
    m_axis = Axis::Other;
    if (!mine) {
        return;
    }
    const double p = m_samples.back().p;
    // Palce, które zatrzymały się przed puszczeniem, nie nadają pędu.
    const double v = cancelled || t - m_samples.back().t > 45 ? 0 : velocity(m_samples.back().t, 50);
    // Gdzie okna „doleciałyby” z tym pędem – to decyduje, a nie samo położenie palców.
    const double projected = p + v * 0.16;
    const bool open = m_open ? projected > 0.7 : projected > 0.3;
    // Poza zakresem okna prawie już stoją, więc i pęd jest odpowiednio mniejszy.
    m_v = p > 1 ? v * std::exp(-(p - 1) / s_give) : v;
    setTarget(open);
}

void Motor::step(double now)
{
    if (!m_awake || (m_lastStep && now <= m_lastStep)) {
        return;
    }
    const double gap = now - m_lastStep;
    // Po przerwie w rysowaniu (palce stały) nie nadrabiamy czasu jednym skokiem.
    const double dt = m_lastStep && gap < 40 ? gap / 1000 : 1.0 / 60;
    m_lastStep = now;
#ifdef OKNA_TEST
    if (m_tracking && !m_samples.empty()) {
        QMetaObject::invokeMethod(this, [this, now, raw = m_samples.back().p] {
            qInfo("KROK %.1f %.4f %.4f", now, m_x, raw);
        }, Qt::QueuedConnection);
    }
#endif

    if (m_tracking && !m_samples.empty()) {
        const Sample &last = m_samples.back();
        const double age = now - last.t;
        double target = last.p;
        // Przewidujemy, gdzie palce będą w chwili wyświetlenia klatki. Gdy touchpad milczy dłużej
        // niż ok. 3 odczyty, palce stoją i przewidywanie wygasa. Wartości dobrane symulacją
        // (touchpad 138 Hz, ekran 60 i 200 Hz).
        const double fade = std::clamp(1 - (age - 20) / 18, 0.0, 1.0);
        target += velocity(last.t, 24) * std::clamp(age, 0.0, 22.0) / 1000 * fade;
        target = rubber(target);
        const double k = 1 - std::exp(-dt / 0.006);
        double x = m_x + (target - m_x) * k;
        if (std::abs(target - x) < 0.0005) {
            x = target;
        }
        setX(x);
        return;
    }

    if (m_springing) {
        const double target = m_open ? 1 : 0;
        const double w = 2 * M_PI / m_response;
        const double zeta = m_open ? 0.92 : 1.0;
        double x = unrubber(m_x);
        const int steps = std::max(1, int(std::ceil(dt / 0.001)));
        const double h = dt / steps;
        for (int i = 0; i < steps; ++i) {
            m_v += (-w * w * (x - target) - 2 * zeta * w * m_v) * h;
            x += m_v * h;
        }
        if ((std::abs(x - target) < 0.0006 && std::abs(m_v) < 0.02) || (!m_open && x <= 0)) {
            x = target;
            m_v = 0;
            m_springing = false;
        }
        setX(rubber(x));
    }
}

void Motor::afterPaint()
{
    if (!m_awake) {
        return;
    }
    if (m_springing || (m_tracking && !m_samples.empty() && m_lastStep - m_samples.back().t < 60)) {
        effects->addRepaintFull();
    } else if (!m_tracking && !m_open && m_x == 0 && !m_sleepQueued) {
        // Nie w trakcie malowania: ta klatka ma jeszcze pójść z naszego widoku.
        m_sleepQueued = true;
        QMetaObject::invokeMethod(this, &Motor::sleep, Qt::QueuedConnection);
    }
}

#ifdef OKNA_TEST
} // namespace
#include "pointer_input.h"
namespace OKNA_NS {
void Motor::testSwipe(int phase, double dy)
{
    const auto t = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch());
    if (phase == 3) {
        input()->pointer()->processHoldGestureBegin(3, t);
    } else if (phase == 4) {
        input()->pointer()->processHoldGestureCancelled(t);
    } else if (phase == 0) {
        input()->pointer()->processSwipeGestureBegin(3, t);
    } else if (phase == 1) {
        input()->pointer()->processSwipeGestureUpdate(QPointF(0, dy), t);
    } else {
        input()->pointer()->processSwipeGestureEnd(t);
    }
}
#endif

void Plugin::registerTypes(const char *uri)
{
    qmlRegisterType<Motor>(uri, 1, 0, "Motor");
}

}
