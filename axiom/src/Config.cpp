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

    static int parseTarget(std::string const& s) {
        if (s == "60") return 60;
        if (s == "90") return 90;
        if (s == "120") return 120;
        return 0;
    }

    static int parseMode(std::string const& s) {
        if (s == "Off") return 0;
        if (s == "On") return 2;
        return 1;
    }

    void Config::reload() {
        auto mod = Mod::get();
        enabled = mod->getSettingValue<bool>("enabled");
        compatibility = mod->getSettingValue<bool>("compatibility-mode");
        framePacing = mod->getSettingValue<bool>("frame-pacing");
        frameRateTarget = parseTarget(mod->getSettingValue<std::string>("frame-rate-target"));
        autoWorkers = mod->getSettingValue<bool>("auto-worker-count");
        manualWorkers = int(mod->getSettingValue<int64_t>("worker-count"));
        overlay = mod->getSettingValue<bool>("performance-overlay");
        logging = mod->getSettingValue<bool>("diagnostic-logging");
        renderMode = parseMode(mod->getSettingValue<std::string>("rendering-optimization"));
        spatialCulling = mod->getSettingValue<bool>("spatial-optimization");
        parallelMode = parseMode(mod->getSettingValue<std::string>("multithreaded-preparation"));
        memoryOpt = mod->getSettingValue<bool>("memory-optimization");
        profiler = mod->getSettingValue<bool>("cpu-profiler");

        // Features that froze or crashed a level stay off (SafeStart.hpp).
        auto& safe = SafeStart::get();
        if (safe.off(SafeRender)) { renderMode = 0; parallelMode = 0; }
        if (safe.off(SafeFastFormat)) memoryOpt = false;
        if (safe.off(SafeProfiler)) profiler = false;
        if (safe.off(SafePacing)) framePacing = false;
        gpuTimer = !safe.off(SafeGpuTimer);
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
        for (auto key : {"enabled", "compatibility-mode", "frame-pacing", "auto-worker-count",
                         "performance-overlay", "diagnostic-logging", "spatial-optimization",
                         "memory-optimization", "cpu-profiler"}) {
            listenForSettingChanges<bool>(key, [](bool) { onChanged(); });
        }
        for (auto key : {"frame-rate-target", "rendering-optimization", "multithreaded-preparation"}) {
            listenForSettingChanges<std::string>(key, [](std::string) { onChanged(); });
        }
        listenForSettingChanges<int64_t>("worker-count", [](int64_t) { onChanged(); });
        listenForSettingChanges<bool>("reset-freeze-recovery", [](bool on) {
            if (!on) return;
            SafeStart::get().clear();
            Mod::get()->setSettingValue<bool>("reset-freeze-recovery", false);
            onChanged();
        });
    }
}
