#include "Config.hpp"
#include "FramePacing.hpp"
#include "Overlay.hpp"
#include "WorkerPool.hpp"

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
    }

    static void onChanged() {
        Config::get().reload();
        FramePacing::get().apply("setting changed");
        WorkerPool::get().configure();
        Overlay::get().refreshVisibility();
    }

    void Config::listen() {
        for (auto key : {"enabled", "compatibility-mode", "frame-pacing", "auto-worker-count",
                         "performance-overlay", "diagnostic-logging"}) {
            listenForSettingChanges<bool>(key, [](bool) { onChanged(); });
        }
        listenForSettingChanges<std::string>("frame-rate-target", [](std::string) { onChanged(); });
        listenForSettingChanges<int64_t>("worker-count", [](int64_t) { onChanged(); });
    }
}
