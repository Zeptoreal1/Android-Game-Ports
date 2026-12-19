#pragma once
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>

namespace axiom {
    // Bounded pool of persistent background threads.
    //
    // Rules for anything submitted here:
    //  * never touch cocos2d nodes, GD objects or OpenGL;
    //  * only read data that was copied into the job (immutable snapshot);
    //  * publish results through the owner's own synchronisation.
    //
    // Threads sleep on a condition variable (no busy waiting), run at a lower priority
    // than the game thread (nice +10, no root needed) and are never pinned to cores.
    class WorkerPool {
    public:
        static WorkerPool& get();

        // Re-read worker settings. Main thread.
        void configure();
        // Queue a job. Returns false if the pool is saturated (job dropped, caller retries later).
        bool submit(std::function<void()> job);
        // Runs fn(0..chunks-1) on the calling thread plus idle workers and returns when every
        // chunk is done. The caller always participates, so this completes even when every
        // worker is busy (no deadlock, no busy-wait: the caller sleeps only on chunks that
        // workers already claimed). fn must follow the same rules as submit().
        void parallelFor(int chunks, std::function<void(int)> const& fn);

        // Called about once per second from the main thread to evaluate auto scaling.
        void tick(int64_t nowNs);

        int activeWorkers() const { return m_running.load(); }
        // Fraction of wall time workers spent running jobs over the last window (0..1, measured).
        float utilization() const { return m_utilization.load(); }
        float avgQueueWaitMs() const { return m_lastWaitMs.load(); }

    private:
        WorkerPool() = default;
        void spawnMissing();
        void workerMain(int index);

        struct Job {
            std::function<void()> fn;
            int64_t queuedAt;
        };

        static constexpr int kMaxWorkers = 3;
        static constexpr size_t kMaxQueue = 64;

        std::mutex m_mutex;
        std::condition_variable m_cv;
        std::deque<Job> m_queue;
        int m_target = 1;
        bool m_alive[kMaxWorkers] = {};
        std::atomic<int> m_running{0};

        // Stats, each on its own cache line to avoid false sharing between workers.
        alignas(64) std::atomic<int64_t> m_busyNs{0};
        alignas(64) std::atomic<int64_t> m_waitNs{0};
        alignas(64) std::atomic<int64_t> m_jobs{0};
        alignas(64) std::atomic<float> m_utilization{0.f};
        std::atomic<float> m_lastWaitMs{0.f};
        int64_t m_windowStart = 0;
        int m_highWaitWindows = 0;
        int m_idleWindows = 0;
        int m_autoTarget = 1;
    };
}
