#pragma once
#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>

namespace axiom {
    struct DeviceSnapshot {
        std::string glVendor, glRenderer, glVersion, cpuTopology;
        bool isMali = false;
        bool hasTimerQuery = false, hasMapBufferRange = false, hasVAO = false, hasInstancing = false;
        float displayRefresh = 0, displayMaxRefresh = 0; // Hz, 0 = unknown
        int thermalStatus = -2;   // AThermalStatus, -2 = API unavailable
        float thermalHeadroom = -1; // 0..1+ forecast, <0 = unavailable
        int64_t rssBytes = 0;

        char const* thermalLabel() const;
        std::string summary() const;
    };

    class Device {
    public:
        static Device& get();

        // Main thread with the GL context current. Safe to call repeatedly; queries once
        // per context (call again after a context loss with force = true).
        void queryGL(bool force = false);
        void setDisplayRefresh(float current, float max);
        // Queues a thermal and memory sample on a worker; at most every 2 s.
        void maybeSample(int64_t nowNs);

        DeviceSnapshot snapshot();
        bool hasTimerQuery() const { return m_timerQuery.load(std::memory_order_relaxed); }

    private:
        Device() = default;
        void sampleNow();   // worker thread
        void readCpuTopology(); // worker thread, once

        std::mutex m_mutex;
        DeviceSnapshot m_snap;
        bool m_glDone = false;
        bool m_cpuDone = false;
        int64_t m_lastSample = 0;
        std::atomic<bool> m_sampleQueued{false};
        std::atomic<bool> m_timerQuery{false};
        void* m_thermalManager = nullptr;
        bool m_thermalTried = false;
    };
}
