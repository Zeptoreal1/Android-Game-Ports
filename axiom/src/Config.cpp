#include "Config.hpp"
#include "FramePacing.hpp"
#include "Overlay.hpp"
#include "WorkerPool.hpp"
#include "FastFormat.hpp"
#include "Profiler.hpp"
#include "SafeStart.hpp"

#include <Geode/loader/Mod.hpp>
#include <Geode/loader/SettingV3.hpp>

using namespace geode::prelude;

namespace axiom {
    Config& Config::get() {
        static Config c;
        return c;
    }

    void Config::reload() {
        auto mod = Mod::get();
        // Only three user settings. Every optimization is on and self-tuning: Auto modes
        // switch culling and the parallel scan off by themselves when they don't pay off.
        enabled = mod->getSettingValue<bool>("enabled");
        overlay = mod->getSettingValue<bool>("performance-overlay");
        logging = mod->getSettingValue<bool>("diagnostic-logging");
        compatibility = false;
        framePacing = true;
        frameRateTarget = 0; // highest rate the display reports
        autoWorkers = true;
        manualWorkers = 1;
        renderMode = 1;
        spatialCulling = true;
        parallelMode = 1;
        memoryOpt = true;
        profiler = true;

        // Features that froze or crashed a level stay off (SafeStart.hpp).
        auto& safe = SafeStart::get();
        if (safe.off(SafeRender)) { renderMode = 0; parallelMode = 0; }
        if (safe.off(SafeFastFormat)) memoryOpt = false;
        if (safe.off(SafeProfiler)) profiler = false;
        if (safe.off(SafePacing)) framePacing = false;
        gpuTimer = !safe.off(SafeGpuTimer);
        triggerOpt = !compatibility && !safe.off(SafeTriggers);
    }

    void applyRuntimeToggles() {
        auto& c = Config::get();
        bool on = c.enabled && !c.compatibility;
        FastFormat::get().setEnabled(on && c.memoryOpt);
        Profiler::get().setOn(c.enabled && c.profiler);
    }

    static void onChanged() {
        Config::get().reload();
        FramePacing::get().apply("setting changed");
        WorkerPool::get().configure();
        Overlay::get().refreshVisibility();
        applyRuntimeToggles();
    }

    void Config::listen() {
        for (auto key : {"enabled", "performance-overlay", "diagnostic-logging"}) {
            listenForSettingChanges<bool>(key, [](bool) { onChanged(); });
        }
    }
}
