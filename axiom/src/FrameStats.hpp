#pragma once
#include <array>
#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

namespace axiom {
    // One record per CCDirector::drawScene call. Written only by the main (GL) thread.
    struct FrameSample {
        int64_t startNs;       // drawScene start
        int32_t intervalUs;    // start-to-start interval, i.e. measured frame time
        int32_t cpuUs;         // time spent inside drawScene (game update + scene draw submission)
        int32_t updateUs;      // GJBaseGameLayer::update (gameplay, physics, triggers)
        int32_t visibilityUs;  // PlayLayer/LevelEditorLayer::updateVisibility
        int32_t visitUs;       // GJBaseGameLayer::visit (level scene traversal and draw submission)
        int32_t draws;         // draw calls counted by cocos2d (g_uNumberOfDraws delta)
        int32_t activeObjects; // objects in active sections this frame (GD's own count)
        int32_t inLevel;       // 1 while a PlayLayer or LevelEditorLayer is running
        int32_t triggerUs;     // trigger processing, nested calls counted once (Profiler)
        int32_t collisionUs;   // GJBaseGameLayer::checkCollisions
        int32_t gpuUs;         // GPU time of the frame from a timer query, -1 if unavailable
        int32_t levelGpuUs = -1;  // GPU time of the level layer's draw only (alternate frames), -1 if unavailable
        int32_t quads;         // quads submitted to CCTextureAtlas::drawNumberOfQuads
        int32_t culledQuads;   // quads Axiom left out because they produce no pixels
    };

    struct BottleneckInput {
        double frameMs = 0, cpuMs = 0, updateMs = 0, visitMs = 0, triggerMs = 0, collisionMs = 0;
        double gpuMs = -1, targetMs = 16.67;
    };

    struct StatsSnapshot {
        bool valid = false;
        double fps = 0, avgFps = 0, low1 = 0, low01 = 0;
        double frameMs = 0, avgFrameMs = 0, medianMs = 0, p95Ms = 0, p99Ms = 0;
        double cpuMs = 0, updateMs = 0, visibilityMs = 0, visitMs = 0;
        double triggerMs = 0, collisionMs = 0, gpuMs = -1; // gpuMs -1 = not measured
        double culledPct = 0;
        int draws = 0, activeObjects = 0;
        size_t windowFrames = 0;
        std::string bottleneck; // classification of the rolling window
    };

    // Histogram of frame intervals at 0.1 ms resolution up to 250 ms; constant memory for
    // arbitrarily long sessions.
    struct FrameHistogram {
        static constexpr int kBins = 2500;
        std::array<uint32_t, kBins + 1> bins{};
        uint64_t count = 0;
        double sumMs = 0;
        void add(double ms);
        double percentileMs(double p) const;
        void clear() { bins.fill(0); count = 0; sumMs = 0; }
    };

    class FrameStats {
    public:
        static FrameStats& get();

        // Main thread, once per frame.
        void push(FrameSample const& s);
        // Main thread: hands the newest samples to a worker roughly twice a second.
        void maybeDispatch(int64_t nowNs);
        // Main thread: copy of the latest worker result. Never blocks.
        bool latest(StatsSnapshot& out);

        // Level session bookkeeping (main thread).
        void beginSession(std::string label, int objects, std::string census);
        void endSession(char const* reason);

        double targetFrameMs() const { return m_targetFrameMs.load(); }
        void setTargetFrameMs(double ms) { m_targetFrameMs = ms; }

    private:
        FrameStats() = default;

        // Work items are queued in order and drained under m_aggMutex, so results are
        // deterministic no matter which worker runs the drain job.
        struct Item {
            enum Kind { Samples, Begin, End } kind = Samples;
            std::vector<FrameSample> samples;
            std::string label, census, reason;
            int objects = 0;
            int64_t timeNs = 0;
        };
        void enqueue(Item item);
        void drain();                       // worker thread
        void process(Item& item);           // worker thread, m_aggMutex held
        void publish(int64_t latestNs);     // worker thread, m_aggMutex held
        void writeSessionReport(std::string const& reason, int64_t endNs); // worker thread

        static constexpr size_t kRing = 1024; // power of two
        std::array<FrameSample, kRing> m_ring{};
        uint64_t m_written = 0;
        uint64_t m_dispatched = 0;
        int64_t m_lastDispatch = 0;
        std::mutex m_pendingMutex;
        std::vector<Item> m_pending;
        std::atomic<double> m_targetFrameMs{1000.0 / 60.0};

        // Worker-owned state, guarded by m_aggMutex.
        std::mutex m_aggMutex;
        std::vector<FrameSample> m_window; // rolling window, up to kWindow frames
        static constexpr size_t kWindow = 1000;
        FrameHistogram m_sessionCold, m_sessionSustained;
        int64_t m_sessionStartNs = 0;
        bool m_sessionActive = false;
        double m_sessionUpdateMsSum = 0, m_sessionVisitMsSum = 0, m_sessionGpuMsSum = 0, m_sessionLevelGpuMsSum = 0, m_sessionVisMsSum = 0, m_sessionCpuMsSum = 0;
        uint64_t m_sessionFrames = 0, m_sessionSpikes = 0;
        uint64_t m_sessionDraws = 0, m_sessionGpuFrames = 0, m_sessionLevelGpuFrames = 0, m_sessionQuads = 0, m_sessionCulled = 0, m_sessionOnScreen = 0;
        std::string m_sessionLabel, m_sessionCensus;
        int m_sessionObjects = 0;

        std::mutex m_pubMutex;
        StatsSnapshot m_published;
    };

    std::string classifyBottleneck(BottleneckInput const& in);
    BottleneckInput bottleneckInput(FrameSample const& s, double targetMs);
}
