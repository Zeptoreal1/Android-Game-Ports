#pragma once
#include <atomic>
#include <cstdint>

namespace axiom {
    // GPU frame time through GL_EXT_disjoint_timer_query, when the driver exposes it.
    // Queries wrap the whole drawScene. Results are read back a few frames later only when
    // GL_QUERY_RESULT_AVAILABLE says so, so the CPU never waits on the GPU. Results from a
    // disjoint period (GL_GPU_DISJOINT_EXT, e.g. a clock change) are discarded.
    class GpuTimer {
    public:
        static GpuTimer& get();
        // Second timer for the level layer's own draw (GJBaseGameLayer::visit). Timer queries
        // can't nest, so main.cpp alternates: even frames time drawScene, odd frames the level.
        static GpuTimer& level();
        void begin();      // main thread, GL context current
        void end();        // main thread
        void reset();      // after a context loss
        bool available() const { return m_supported; }
        // Most recent measured GPU time in ms, or -1 if not measured yet.
        float lastMs() const { return m_lastMs.load(); }

    private:
        GpuTimer() = default;
        bool init();
        static constexpr int kRing = 4;
        unsigned m_queries[kRing] = {};
        bool m_pending[kRing] = {};
        int m_index = 0;
        bool m_tried = false, m_supported = false, m_active = false;
        std::atomic<float> m_lastMs{-1.f};
    };
}
