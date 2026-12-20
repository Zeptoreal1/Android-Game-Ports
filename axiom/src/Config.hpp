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
        std::atomic<int> renderMode{1};        // rendering optimization: 0 off, 1 auto, 2 on
        std::atomic<bool> spatialCulling{true}; // drop off-screen quads (else hidden only)
        std::atomic<int> parallelMode{1};      // multithreaded preparation: 0 off, 1 auto, 2 on
        std::atomic<bool> memoryOpt{true};     // fast string formatting
        std::atomic<bool> profiler{true};      // trigger and subsystem CPU zones
        std::atomic<bool> gpuTimer{true};      // allowed by freeze recovery
        std::atomic<bool> triggerOpt{true};    // area + move trigger fast paths

        static Config& get();
        void reload();
        void listen();
        bool pacingActive() const { return enabled && framePacing && !compatibility; }
    };
    // Applies settings that switch hooks or subsystems on and off. Main thread.
    void applyRuntimeToggles();
}
