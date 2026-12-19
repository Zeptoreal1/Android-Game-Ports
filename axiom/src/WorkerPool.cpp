#include "WorkerPool.hpp"
#include "Clock.hpp"
#include "Config.hpp"

#include <Geode/loader/Log.hpp>
#include <sys/resource.h>
#include <memory>
#include <thread>
#include <unistd.h>
#include <sys/syscall.h>

using namespace geode::prelude;

namespace axiom {
    WorkerPool& WorkerPool::get() {
        // Intentionally leaked: detached workers may outlive static destruction at process exit.
        static auto* pool = new WorkerPool();
        return *pool;
    }

    void WorkerPool::configure() {
        auto& cfg = Config::get();
        int target = cfg.autoWorkers ? m_autoTarget : cfg.manualWorkers.load();
        if (target < 1) target = 1;
        if (target > kMaxWorkers) target = kMaxWorkers;
        {
            std::lock_guard lock(m_mutex);
            m_target = target;
        }
        m_cv.notify_all(); // lets surplus workers notice and exit
        spawnMissing();
    }

    void WorkerPool::spawnMissing() {
        std::lock_guard lock(m_mutex);
        for (int index = 0; index < m_target; index++) {
            if (m_alive[index]) continue;
            try {
                std::thread([this, index] { workerMain(index); }).detach();
                m_alive[index] = true;
                m_running.fetch_add(1);
            }
            catch (std::exception const& e) {
                log::warn("Axiom: could not start worker {}: {}", index, e.what());
                return;
            }
        }
    }

    bool WorkerPool::submit(std::function<void()> job) {
        if (m_running.load() == 0) configure();
        {
            std::lock_guard lock(m_mutex);
            if (m_queue.size() >= kMaxQueue) return false;
            m_queue.push_back({std::move(job), nowNs()});
        }
        m_cv.notify_one();
        return true;
    }

    namespace {
        struct ParallelState {
            std::function<void(int)> const* fn;
            int chunks;
            std::atomic<int> next{0};
            std::atomic<int> done{0};
            std::mutex mutex;
            std::condition_variable cv;
            void runAvailable() {
                int claimed = 0;
                while (true) {
                    int c = next.fetch_add(1);
                    if (c >= chunks) break;
                    (*fn)(c);
                    claimed++;
                }
                if (claimed && done.fetch_add(claimed) + claimed == chunks) {
                    std::lock_guard lock(mutex);
                    cv.notify_all();
                }
            }
        };
    }

    void WorkerPool::parallelFor(int chunks, std::function<void(int)> const& fn) {
        if (chunks <= 1 || m_running.load() == 0) {
            for (int c = 0; c < chunks; c++) fn(c);
            return;
        }
        auto state = std::make_shared<ParallelState>();
        state->fn = &fn;
        state->chunks = chunks;
        int helpers = std::min(chunks - 1, m_running.load());
        for (int i = 0; i < helpers; i++) {
            // A helper that starts after every chunk is claimed returns at once, so `fn`
            // is never touched after this function returns.
            submit([state] { state->runAvailable(); });
        }
        state->runAvailable();
        std::unique_lock lock(state->mutex);
        state->cv.wait(lock, [&] { return state->done.load() == chunks; });
    }

    void WorkerPool::workerMain(int index) {
        // Lower priority than the game and render thread so the scheduler prefers them
        // for the big cores. This only affects this thread and needs no permissions.
        setpriority(PRIO_PROCESS, static_cast<id_t>(syscall(SYS_gettid)), 10);

        while (true) {
            Job job;
            {
                std::unique_lock lock(m_mutex);
                m_cv.wait(lock, [&] { return !m_queue.empty() || index >= m_target; });
                if (index >= m_target) {
                    // Surplus worker retires. Indices stay unique because spawning and
                    // retiring both happen under m_mutex and are tracked in m_alive.
                    m_alive[index] = false;
                    m_running.fetch_sub(1);
                    return;
                }
                job = std::move(m_queue.front());
                m_queue.pop_front();
            }
            auto start = nowNs();
            m_waitNs.fetch_add(start - job.queuedAt, std::memory_order_relaxed);
            try {
                job.fn();
            }
            catch (std::exception const& e) {
                log::error("Axiom: worker job failed: {}", e.what());
            }
            catch (...) {
                log::error("Axiom: worker job failed with an unknown exception");
            }
            m_busyNs.fetch_add(nowNs() - start, std::memory_order_relaxed);
            m_jobs.fetch_add(1, std::memory_order_relaxed);
        }
    }

    void WorkerPool::tick(int64_t now) {
        if (m_windowStart == 0) {
            m_windowStart = now;
            return;
        }
        auto elapsed = now - m_windowStart;
        if (elapsed < 10'000'000'000LL) return;

        auto busy = m_busyNs.exchange(0);
        auto wait = m_waitNs.exchange(0);
        auto jobs = m_jobs.exchange(0);
        int workers = std::max(1, m_running.load());
        m_utilization = float(double(busy) / double(elapsed * workers));
        float waitMs = jobs ? float(nsToMs(wait) / double(jobs)) : 0.f;
        m_lastWaitMs = waitMs;
        m_windowStart = now;

        if (!Config::get().autoWorkers) return;

        // Hysteresis: two consecutive slow windows to grow, six idle windows to shrink.
        if (waitMs > 4.f) { m_highWaitWindows++; m_idleWindows = 0; }
        else if (m_utilization < 0.05f) { m_idleWindows++; m_highWaitWindows = 0; }
        else { m_highWaitWindows = 0; m_idleWindows = 0; }

        int prev = m_autoTarget;
        if (m_highWaitWindows >= 2 && m_autoTarget < kMaxWorkers) { m_autoTarget++; m_highWaitWindows = 0; }
        if (m_idleWindows >= 6 && m_autoTarget > 1) { m_autoTarget--; m_idleWindows = 0; }
        if (prev != m_autoTarget) {
            log::info("Axiom: auto worker count {} -> {} (avg queue wait {:.2f} ms, utilization {:.1f}%)",
                prev, m_autoTarget, waitMs, m_utilization.load() * 100.f);
            configure();
        }
    }
}
