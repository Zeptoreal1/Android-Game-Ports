// Axiom: measurement-first performance mod for Geometry Dash 2.2091 on Android.
//
// Every hook in this file calls the original function exactly once, with the original
// arguments, on the original thread. Gameplay, trigger, physics and visibility logic is
// never replaced. The only replaced code paths are, each behind its own setting:
//   - CCTextureAtlas::drawNumberOfQuads (BatchRender.cpp): same draw, minus quads that
//     cannot produce pixels;
//   - CCString::initWithFormatAndValist (FastFormat.cpp): same string, no 100 KB malloc.

#include "Clock.hpp"
#include "Config.hpp"
#include "Device.hpp"
#include "Diagnostics.hpp"
#include "BatchRender.hpp"
#include "VisSkip.hpp"
#include "FastFormat.hpp"
#include "FramePacing.hpp"
#include "GpuTimer.hpp"
#include "Profiler.hpp"
#include "SafeStart.hpp"
#include "GroupShadow.hpp"
#include "AreaFast.hpp"
#include "MoveDefer.hpp"
#include <string_view>
#include <Geode/ui/Notification.hpp>
#include "FrameStats.hpp"
#include "Overlay.hpp"
#include "TriggerRegistry.hpp"
#include "WorkerPool.hpp"

#include <Geode/Geode.hpp>
#include <Geode/modify/AppDelegate.hpp>
#include <Geode/modify/CCDirector.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/LevelEditorLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>
#include <dlfcn.h>

using namespace geode::prelude;
using namespace axiom;

static bool g_timeLevelGpu = false;
namespace {
    // Per-frame accumulators. Main thread only.
    struct FrameAccum {
        int64_t updateNs = 0, visibilityNs = 0, visitNs = 0;
    } g_accum;

    int64_t g_lastFrameStart = 0;
    int64_t g_lastSecondTick = 0;
    int64_t g_lastFlush = 0;
    bool g_started = false;
    bool g_noticeShown = false;

    // Level session tracking. The pointer is only compared, never dereferenced.
    void* g_sessionLayer = nullptr;
    int g_sessionObjects = 0;
    int g_sessionTriggers = 0;

    // cocos2d's own draw counter, resolved at runtime so a missing symbol cannot stop the
    // mod from loading. Counts glDrawArrays/glDrawElements issued through cocos2d.
    unsigned int* drawCounter() {
        static unsigned int* ptr = [] {
            auto p = reinterpret_cast<unsigned int*>(dlsym(RTLD_DEFAULT, "g_uNumberOfDraws"));
            if (!p) log::warn("Axiom: g_uNumberOfDraws not found, draw-call count disabled");
            return p;
        }();
        return ptr;
    }

    struct ScopedTimer {
        int64_t& target;
        int64_t start;
        explicit ScopedTimer(int64_t& t) : target(t), start(nowNs()) {}
        ~ScopedTimer() { target += nowNs() - start; }
    };

    void beginLevelSession(GJBaseGameLayer* layer, GJGameLevel* level, char const* kind) {
        if (!Config::get().enabled) return;
        TriggerRegistry::get().buildFromGame();
        auto census = TriggerRegistry::get().census(layer->m_objects);
        g_sessionLayer = layer;
        g_sessionObjects = layer->m_objects ? int(layer->m_objects->count()) : 0;
        g_sessionTriggers = census.triggers;
        std::string label = fmt::format("{} {} ({})", kind, level ? level->m_levelName : std::string("?"),
            level ? level->m_levelID.value() : 0);
        FrameStats::get().beginSession(label, g_sessionObjects, census.text);
        // The parity harness is a diagnostic: it only runs with Diagnostic logging on, and only
        // in real levels (the editor rebuilds groups constantly).
        if (Config::get().logging && std::string_view(kind) == "level") GroupShadow::get().beginLevel(layer);
        Profiler::get().resetTotals();
        BatchRender::get().resetTotals();
        if (std::string_view(kind) == "level") {
            AreaFast::get().beginLevel(layer, Config::get().enabled && Config::get().triggerOpt, Config::get().logging);
            MoveDefer::get().beginLevel(layer, Config::get().enabled && Config::get().triggerOpt);
            VisSkip::get().beginLevel(typeinfo_cast<PlayLayer*>(layer), Config::get().enabled && !Config::get().compatibility);
        }
    }
}

$on_mod(Loaded) {
    SafeStart::get().load(Mod::get()->getSaveDir().string());
    Config::get().reload();
    Config::get().listen();
    Diagnostics::get().init(Mod::get()->getSaveDir().string());
    WorkerPool::get().configure();
    FastFormat::get().install();
    applyRuntimeToggles();
    log::info("Axiom loaded (enabled: {}, compatibility: {}, frame pacing: {})",
        Config::get().enabled.load(), Config::get().compatibility.load(), Config::get().framePacing.load());
}

class $modify(AxiomDirector, CCDirector) {
    void drawScene() {
        if (!Config::get().enabled) {
            CCDirector::drawScene();
            return;
        }
        auto start = nowNs();
        if (!g_started) {
            g_started = true;
            Device::get().queryGL(); // GL context is current here
            FramePacing::get().apply("startup");
        }

        auto counter = drawCounter();
        unsigned int drawsBefore = counter ? *counter : 0;
        g_accum = {};
        Profiler::get().beginFrame();
        BatchRender::get().beginFrame();
        auto& gpu = GpuTimer::get();
        // GPU timing only while someone is looking at the numbers.
        bool timeGpu = Device::get().hasTimerQuery() && Config::get().gpuTimer &&
            (Config::get().overlay || Config::get().logging);
        // Queries can't nest: even frames time the whole frame, odd frames only the level layer.
        static uint64_t s_gpuFrame = 0;
        bool levelFrame = (s_gpuFrame++ & 1) != 0;
        g_timeLevelGpu = timeGpu && levelFrame;
        if (timeGpu && !levelFrame) gpu.begin();

        CCDirector::drawScene();

        if (timeGpu && !levelFrame) gpu.end();
        g_timeLevelGpu = false;
        auto end = nowNs();
        auto const& zones = Profiler::get().current();
        auto const& batches = BatchRender::get().current();
        BatchRender::get().tickController(end);
        unsigned int drawsAfter = counter ? *counter : 0;

        auto layer = GJBaseGameLayer::get();
        if (g_sessionLayer && layer != g_sessionLayer) {
            FrameStats::get().endSession("left level");
            g_sessionLayer = nullptr;
            GroupShadow::get().endLevel();
            { auto z = Profiler::get().totalsSummary(); Diagnostics::get().line(z); log::info("Axiom: {}", z); }
            { auto a = AreaFast::get().summary(Profiler::get().totalFrames()); Diagnostics::get().line(a); log::info("Axiom: {}", a); AreaFast::get().endLevel(); }
            { auto m = MoveDefer::get().summary(Profiler::get().totalFrames()); Diagnostics::get().line(m); log::info("Axiom: {}", m); MoveDefer::get().endLevel(); }
            { auto r = BatchRender::get().summary(); Diagnostics::get().line(r); log::info("Axiom: {}", r); }
            { auto v = VisSkip::get().summary(Profiler::get().totalFrames()); Diagnostics::get().line(v); log::info("Axiom: {}", v); VisSkip::get().endLevel(); }
            SafeStart::get().disarm();
        }

        FrameSample s{};
        s.startNs = start;
        s.intervalUs = g_lastFrameStart ? int32_t((start - g_lastFrameStart) / 1000) : 0;
        s.cpuUs = int32_t((end - start) / 1000);
        s.updateUs = int32_t(g_accum.updateNs / 1000);
        s.visibilityUs = int32_t(g_accum.visibilityNs / 1000);
        s.visitUs = int32_t(g_accum.visitNs / 1000);
        // cocos2d resets the counter inside showStats; a smaller value means it was reset.
        s.draws = counter ? int32_t(drawsAfter >= drawsBefore ? drawsAfter - drawsBefore : drawsAfter) : -1;
        s.activeObjects = layer ? layer->m_activeObjectsCount : 0;
        s.inLevel = layer && layer == g_sessionLayer ? 1 : 0;
        s.triggerUs = int32_t(zones.triggerTopNs / 1000);
        s.collisionUs = int32_t(zones.ns[int(Zone::Collisions)] / 1000);
        float gpuMs = timeGpu ? gpu.lastMs() : -1.f; // result of an earlier frame (non-blocking)
        float levelGpuMs = timeGpu ? GpuTimer::level().lastMs() : -1.f;
        s.levelGpuUs = levelGpuMs >= 0 ? int32_t(levelGpuMs * 1000.f) : -1;
        s.gpuUs = gpuMs >= 0 ? int32_t(gpuMs * 1000.f) : -1;
        s.quads = int32_t(batches.quads);
        s.culledQuads = int32_t(batches.quads - batches.keptQuads);
        g_lastFrameStart = start;
        // Ignore the first frame and frames after a long pause (backgrounding).
        if (s.intervalUs > 0 && s.intervalUs < 5'000'000) FrameStats::get().push(s);

        SafeStart::get().tick(end, s.inLevel != 0);
        if (s.inLevel) GroupShadow::get().tick(end);
        if (!g_noticeShown) {
            g_noticeShown = true;
            auto notice = SafeStart::get().takeNotice();
            if (!notice.empty()) Notification::create(notice, NotificationIcon::Warning, 6.f)->show();
        }
        FrameStats::get().maybeDispatch(end);
        Device::get().maybeSample(end);
        if (end - g_lastSecondTick > 1'000'000'000LL) {
            g_lastSecondTick = end;
            WorkerPool::get().tick(end);
        }
        if (end - g_lastFlush > 2'000'000'000LL) {
            g_lastFlush = end;
            Diagnostics::get().flush();
        }
        Overlay::get().update(end, layer ? g_sessionObjects : 0, layer ? g_sessionTriggers : 0);
    }
};

class $modify(AxiomBaseLayer, GJBaseGameLayer) {
    void update(float dt) {
        ScopedTimer t(g_accum.updateNs);
        GJBaseGameLayer::update(dt);
    }
    void visit() {
        ScopedTimer t(g_accum.visitNs);
        bool lg = g_timeLevelGpu;
        g_timeLevelGpu = false;  // only the outermost level visit
        if (lg) GpuTimer::level().begin();
        GJBaseGameLayer::visit();
        if (lg) GpuTimer::level().end();
    }
};

class $modify(AxiomPlayLayer, PlayLayer) {
    bool init(GJGameLevel* level, bool dontCreateObjects) {
        if (Config::get().enabled) SafeStart::get().arm();
        return PlayLayer::init(level, dontCreateObjects);
    }
    // GD 2.2 creates level objects over several frames; setupHasCompleted runs once they
    // all exist, so the census and session start see the complete level.
    void setupHasCompleted() {
        PlayLayer::setupHasCompleted();
        beginLevelSession(this, m_level, "level");
    }
    void updateVisibility(float dt) {
        ScopedTimer t(g_accum.visibilityNs);
        PlayLayer::updateVisibility(dt);
    }
};

class $modify(AxiomEditorLayer, LevelEditorLayer) {
    bool init(GJGameLevel* level, bool noUI) {
        if (Config::get().enabled) SafeStart::get().arm();
        if (!LevelEditorLayer::init(level, noUI)) return false;
        beginLevelSession(this, level, "editor");
        return true;
    }
    void updateVisibility(float dt) {
        ScopedTimer t(g_accum.visibilityNs);
        LevelEditorLayer::updateVisibility(dt);
    }
};

class $modify(AxiomAppDelegate, AppDelegate) {
    void applicationDidEnterBackground() {
        // Leaving the app (including closing it from recents) is not a freeze.
        SafeStart::get().disarm();
        AppDelegate::applicationDidEnterBackground();
    }
    void applicationWillEnterForeground() {
        AppDelegate::applicationWillEnterForeground();
        if (!Config::get().enabled) return;
        // The GL context may have been recreated and Android may have reset the display mode.
        g_lastFrameStart = 0;
        Device::get().queryGL(true);
        GpuTimer::get().reset();
        GpuTimer::level().reset();
        BatchRender::get().onContextLost();
        FramePacing::get().apply("resume");
    }
};
