#pragma once
#include <atomic>

namespace axiom {
    // Settings are read on the main thread once and then on change, and cached here so
    // hot hooks never parse settings every frame.
    struct Config {
        std::atomic<bool> enabled{true};
        std::atomic<bool> compatibility{false};
        std::atomic<bool> framePacing{true};
        std::atomic<int> frameRateTarget{0}; // 0 = auto
        std::atomic<bool> autoWorkers{true};
        std::atomic<int> manualWorkers{1};
        std::atomic<bool> overlay{false};
        std::atomic<bool> logging{false};

        static Config& get();
        void reload();
        void listen();
        bool pacingActive() const { return enabled && framePacing && !compatibility; }
    };
}
