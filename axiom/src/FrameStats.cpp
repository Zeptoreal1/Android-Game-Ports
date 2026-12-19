#include "FrameStats.hpp"
#include "Clock.hpp"
#include "Config.hpp"
#include "Device.hpp"
#include "Diagnostics.hpp"
#include "WorkerPool.hpp"

#include <algorithm>
#include <fmt/format.h>
#include <Geode/loader/Log.hpp>

namespace axiom {
    void FrameHistogram::add(double ms) {
        int bin = int(ms * 10.0);
        if (bin < 0) bin = 0;
        if (bin > kBins) bin = kBins;
        bins[bin]++;
        count++;
        sumMs += ms;
    }

    double FrameHistogram::percentileMs(double p) const {
        if (!count) return 0;
        uint64_t rank = uint64_t(double(count - 1) * p);
        uint64_t seen = 0;
        for (int i = 0; i <= kBins; i++) {
            seen += bins[i];
            if (seen > rank) return (i + 0.5) / 10.0;
        }
        return kBins / 10.0;
    }

    BottleneckInput bottleneckInput(FrameSample const& s, double targetMs) {
        BottleneckInput in;
        in.frameMs = s.intervalUs / 1000.0;
        in.cpuMs = s.cpuUs / 1000.0;
        in.updateMs = s.updateUs / 1000.0;
        in.visitMs = s.visitUs / 1000.0;
        in.triggerMs = s.triggerUs / 1000.0;
        in.collisionMs = s.collisionUs / 1000.0;
        in.gpuMs = s.gpuUs >= 0 ? s.gpuUs / 1000.0 : -1;
        in.targetMs = targetMs;
        return in;
    }

    std::string classifyBottleneck(BottleneckInput const& in) {
        if (in.frameMs <= in.targetMs * 1.15) return "within budget";
        // A measured GPU time close to the frame time is direct evidence of a GPU limit.
        if (in.gpuMs >= 0 && in.gpuMs >= in.frameMs * 0.85 && in.gpuMs > in.cpuMs) return "GPU: rendering (measured)";
        if (in.cpuMs >= in.frameMs * 0.8) {
            if (in.updateMs >= in.visitMs) {
                if (in.triggerMs >= in.updateMs * 0.5) return "CPU: trigger processing";
                if (in.collisionMs >= in.updateMs * 0.5) return "CPU: collision checks";
                return "CPU: gameplay update";
            }
            return "CPU: scene traversal and draw submission";
        }
        if (in.cpuMs <= in.frameMs * 0.6) {
            if (in.gpuMs >= 0) return "outside game frame: buffer swap or display wait";
            return "outside game frame: GPU, buffer swap or display wait";
        }
        return "mixed CPU and GPU";
    }

    FrameStats& FrameStats::get() {
        static auto* s = new FrameStats();
        return *s;
    }

    void FrameStats::push(FrameSample const& s) {
        m_ring[m_written & (kRing - 1)] = s;
        m_written++;
    }

    void FrameStats::enqueue(Item item) {
        {
            std::lock_guard lock(m_pendingMutex);
            m_pending.push_back(std::move(item));
        }
        // If the pool queue is full the item stays pending and the next drain picks it up.
        WorkerPool::get().submit([this] { drain(); });
    }

    void FrameStats::maybeDispatch(int64_t now) {
        if (now - m_lastDispatch < 500'000'000LL) return;
        m_lastDispatch = now;
        uint64_t available = m_written - m_dispatched;
        if (!available) return;
        if (available > kRing) {
            // Workers fell more than kRing frames behind; skip the overwritten part.
            m_dispatched = m_written - kRing;
            available = kRing;
        }
        Item item;
        item.kind = Item::Samples;
        item.samples.reserve(available);
        for (uint64_t i = m_dispatched; i < m_written; i++) {
            item.samples.push_back(m_ring[i & (kRing - 1)]);
        }
        m_dispatched = m_written;
        enqueue(std::move(item));
    }

    bool FrameStats::latest(StatsSnapshot& out) {
        std::unique_lock lock(m_pubMutex, std::try_to_lock);
        if (!lock.owns_lock() || !m_published.valid) return false;
        out = m_published;
        return true;
    }

    void FrameStats::beginSession(std::string label, int objects, std::string census) {
        m_lastDispatch = 0;
        maybeDispatch(nowNs()); // flush frames from before the level
        Item item;
        item.kind = Item::Begin;
        item.label = std::move(label);
        item.census = std::move(census);
        item.objects = objects;
        item.timeNs = nowNs();
        enqueue(std::move(item));
    }

    void FrameStats::endSession(char const* reason) {
        m_lastDispatch = 0;
        maybeDispatch(nowNs());
        Item item;
        item.kind = Item::End;
        item.reason = reason;
        item.timeNs = nowNs();
        enqueue(std::move(item));
    }

    void FrameStats::drain() {
        std::lock_guard agg(m_aggMutex);
        int64_t latestNs = 0;
        while (true) {
            Item item;
            {
                std::lock_guard lock(m_pendingMutex);
                if (m_pending.empty()) break;
                item = std::move(m_pending.front());
                m_pending.erase(m_pending.begin());
            }
            process(item);
            if (!item.samples.empty()) latestNs = item.samples.back().startNs;
        }
        if (latestNs) publish(latestNs);
    }

    void FrameStats::process(Item& item) {
        auto& diag = Diagnostics::get();
        switch (item.kind) {
            case Item::Begin: {
                m_sessionActive = true;
                m_sessionStartNs = item.timeNs;
                m_sessionCold.clear();
                m_sessionSustained.clear();
                m_sessionUpdateMsSum = m_sessionVisitMsSum = m_sessionCpuMsSum = m_sessionGpuMsSum = m_sessionLevelGpuMsSum = m_sessionVisMsSum = 0;
                m_sessionGpuFrames = m_sessionLevelGpuFrames = m_sessionQuads = m_sessionCulled = m_sessionOnScreen = 0;
                m_sessionFrames = m_sessionSpikes = m_sessionDraws = 0;
                m_sessionLabel = item.label;
                m_sessionCensus = item.census;
                m_sessionObjects = item.objects;
                diag.line(fmt::format("session start: {} ({} objects)", item.label, item.objects));
                break;
            }
            case Item::End: {
                if (m_sessionActive) writeSessionReport(item.reason, item.timeNs);
                m_sessionActive = false;
                break;
            }
            case Item::Samples: {
                double target = targetFrameMs();
                for (auto const& s : item.samples) {
                    m_window.push_back(s);
                    double frameMs = s.intervalUs / 1000.0;
                    if (!m_sessionActive || !s.inLevel || s.startNs < m_sessionStartNs) continue;

                    // The first 10 s of a session are kept apart from the rest so that
                    // shader/texture warm-up does not hide sustained behaviour.
                    bool cold = s.startNs - m_sessionStartNs < 10'000'000'000LL;
                    (cold ? m_sessionCold : m_sessionSustained).add(frameMs);
                    m_sessionFrames++;
                    m_sessionCpuMsSum += s.cpuUs / 1000.0;
                    m_sessionUpdateMsSum += s.updateUs / 1000.0;
                    m_sessionVisitMsSum += s.visitUs / 1000.0;
                    m_sessionVisMsSum += s.visibilityUs / 1000.0;
                    m_sessionDraws += uint64_t(std::max(0, s.draws));
                    if (s.gpuUs >= 0) { m_sessionGpuMsSum += s.gpuUs / 1000.0; m_sessionGpuFrames++; }
                    if (s.levelGpuUs >= 0) { m_sessionLevelGpuMsSum += s.levelGpuUs / 1000.0; m_sessionLevelGpuFrames++; }
                    m_sessionQuads += uint64_t(std::max(0, s.quads));
                    m_sessionOnScreen += uint64_t(std::max(0, s.activeObjects));
                    m_sessionCulled += uint64_t(std::max(0, s.culledQuads));

                    if (frameMs > target * 1.5 && frameMs < 5000.0) {
                        m_sessionSpikes++;
                        if (Config::get().logging) {
                            auto dev = Device::get().snapshot();
                            diag.line(fmt::format(
                                "spike {:.2f} ms (budget {:.2f}): drawScene {:.2f}, update {:.2f} (triggers {:.2f}, collisions {:.2f}), visibility {:.2f}, visit {:.2f}, GPU {}, draws {}, quads {} (culled {}), active objects {}, thermal {} -> {}",
                                frameMs, target, s.cpuUs / 1000.0, s.updateUs / 1000.0, s.triggerUs / 1000.0,
                                s.collisionUs / 1000.0, s.visibilityUs / 1000.0, s.visitUs / 1000.0,
                                s.gpuUs >= 0 ? fmt::format("{:.2f}", s.gpuUs / 1000.0) : std::string("n/a"),
                                s.draws, s.quads, s.culledQuads, s.activeObjects, dev.thermalLabel(),
                                classifyBottleneck(bottleneckInput(s, target))));
                        }
                    }
                }
                if (m_window.size() > kWindow) {
                    m_window.erase(m_window.begin(), m_window.end() - kWindow);
                }
                break;
            }
        }
    }

    void FrameStats::publish(int64_t latestNs) {
        if (m_window.empty()) return;
        thread_local std::vector<int32_t> scratch; // reused per worker, no per-run allocation
        scratch.clear();
        scratch.reserve(m_window.size());

        double sumInterval = 0, sumCpu = 0, sumUpdate = 0, sumVis = 0, sumVisit = 0;
        double sumTrigger = 0, sumCollision = 0, sumGpu = 0, sumQuads = 0, sumCulled = 0;
        size_t gpuN = 0;
        for (auto const& s : m_window) {
            sumTrigger += s.triggerUs;
            sumCollision += s.collisionUs;
            if (s.gpuUs >= 0) { sumGpu += s.gpuUs; gpuN++; }
            sumQuads += s.quads;
            sumCulled += s.culledQuads;
            scratch.push_back(s.intervalUs);
            sumInterval += s.intervalUs;
            sumCpu += s.cpuUs;
            sumUpdate += s.updateUs;
            sumVis += s.visibilityUs;
            sumVisit += s.visitUs;
        }
        size_t n = m_window.size();

        // "Current" values: frames from the last 0.5 s.
        double recentSum = 0;
        size_t recentN = 0;
        for (auto it = m_window.rbegin(); it != m_window.rend(); ++it) {
            if (latestNs - it->startNs > 500'000'000LL) break;
            recentSum += it->intervalUs;
            recentN++;
        }

        std::sort(scratch.begin(), scratch.end());
        auto pct = [&](double p) { return scratch[size_t(double(n - 1) * p)] / 1000.0; };
        // x% low = FPS equivalent of the average of the slowest x% of frames.
        auto low = [&](double frac) {
            size_t k = std::max<size_t>(1, size_t(double(n) * frac));
            double sum = 0;
            for (size_t i = n - k; i < n; i++) sum += scratch[i];
            double ms = sum / double(k) / 1000.0;
            return ms > 0 ? 1000.0 / ms : 0.0;
        };

        StatsSnapshot snap;
        snap.valid = true;
        snap.windowFrames = n;
        snap.avgFrameMs = sumInterval / double(n) / 1000.0;
        snap.avgFps = snap.avgFrameMs > 0 ? 1000.0 / snap.avgFrameMs : 0;
        snap.frameMs = recentN ? recentSum / double(recentN) / 1000.0 : snap.avgFrameMs;
        snap.fps = snap.frameMs > 0 ? 1000.0 / snap.frameMs : 0;
        snap.medianMs = pct(0.5);
        snap.p95Ms = pct(0.95);
        snap.p99Ms = pct(0.99);
        snap.low1 = low(0.01);
        snap.low01 = low(0.001);
        snap.cpuMs = sumCpu / double(n) / 1000.0;
        snap.updateMs = sumUpdate / double(n) / 1000.0;
        snap.visibilityMs = sumVis / double(n) / 1000.0;
        snap.visitMs = sumVisit / double(n) / 1000.0;
        snap.draws = m_window.back().draws;
        snap.activeObjects = m_window.back().activeObjects;
        snap.triggerMs = sumTrigger / double(n) / 1000.0;
        snap.collisionMs = sumCollision / double(n) / 1000.0;
        snap.gpuMs = gpuN ? sumGpu / double(gpuN) / 1000.0 : -1;
        snap.culledPct = sumQuads > 0 ? 100.0 * sumCulled / sumQuads : 0;
        BottleneckInput in;
        in.frameMs = snap.avgFrameMs; in.cpuMs = snap.cpuMs; in.updateMs = snap.updateMs; in.visitMs = snap.visitMs;
        in.triggerMs = snap.triggerMs; in.collisionMs = snap.collisionMs; in.gpuMs = snap.gpuMs;
        in.targetMs = targetFrameMs();
        snap.bottleneck = classifyBottleneck(in);

        std::lock_guard lock(m_pubMutex);
        m_published = std::move(snap);
    }

    void FrameStats::writeSessionReport(std::string const& reason, int64_t endNs) {
        auto line = [](FrameHistogram const& h, char const* name) {
            if (!h.count) return fmt::format("{}: no frames\n", name);
            double avg = h.sumMs / double(h.count);
            return fmt::format(
                "{}: {} frames, avg {:.2f} ms ({:.1f} FPS), median {:.2f} ms, p95 {:.2f} ms, p99 {:.2f} ms, p99.9 {:.2f} ms\n",
                name, h.count, avg, avg > 0 ? 1000.0 / avg : 0.0, h.percentileMs(0.5), h.percentileMs(0.95),
                h.percentileMs(0.99), h.percentileMs(0.999));
        };
        FrameHistogram all = m_sessionCold;
        for (int i = 0; i <= FrameHistogram::kBins; i++) all.bins[i] += m_sessionSustained.bins[i];
        all.count += m_sessionSustained.count;
        all.sumMs += m_sessionSustained.sumMs;

        auto dev = Device::get().snapshot();
        std::string report = fmt::format(
            "Axiom session report (all values measured on this device unless marked)\n"
            "level: {}\nended by: {}\nduration: {:.1f} s\nobjects at load: {}\n"
            "target frame time: {:.2f} ms\n\n",
            m_sessionLabel, reason, (endNs - m_sessionStartNs) / 1e9, m_sessionObjects, targetFrameMs());
        report += line(all, "whole session");
        report += line(m_sessionCold, "cold (first 10 s)");
        report += line(m_sessionSustained, "sustained (after 10 s)");
        if (m_sessionFrames) {
            double f = double(m_sessionFrames);
            report += fmt::format(
                "avg drawScene CPU {:.2f} ms, gameplay update {:.2f} ms, level visit {:.2f} ms, draws/frame {:.1f}\n"
                "frames over 1.5x budget: {}\n",
                m_sessionCpuMsSum / f, m_sessionUpdateMsSum / f, m_sessionVisitMsSum / f,
                double(m_sessionDraws) / f, m_sessionSpikes);
            // One line in the Geode log too, so the cause of lag is visible without the report file.
            double avg = all.count ? all.sumMs / double(all.count) : 0.0;
            std::string gpu = m_sessionGpuFrames ? fmt::format("{:.2f} ms", m_sessionGpuMsSum / double(m_sessionGpuFrames)) : std::string("not measured (turn on Overlay or Diagnostic logging)");
            if (m_sessionGpuFrames && m_sessionLevelGpuFrames) {
                double all = m_sessionGpuMsSum / double(m_sessionGpuFrames), lvl = m_sessionLevelGpuMsSum / double(m_sessionLevelGpuFrames);
                gpu += fmt::format(" (level layer: objects, background, ground, player {:.2f} ms; everything else, such as shader effects, UI and other mods' overlays, {:.2f} ms)", lvl, std::max(0.0, all - lvl));
            }
            geode::log::info("Axiom: frames: {} frames, avg {:.2f} ms ({:.1f} FPS), p99 {:.2f} ms, spikes {}; per frame: CPU {:.2f} ms (gameplay {:.2f} incl. object visibility and colours {:.2f}, level draw {:.2f}), GPU {}, draw calls {:.1f}, quads {:.0f} ({:.1f}% left out by culling), objects on screen {:.0f}",
                all.count, avg, avg > 0 ? 1000.0 / avg : 0.0, all.percentileMs(0.99), m_sessionSpikes,
                m_sessionCpuMsSum / f, m_sessionUpdateMsSum / f, m_sessionVisMsSum / f, m_sessionVisitMsSum / f, gpu, double(m_sessionDraws) / f,
                double(m_sessionQuads) / f, m_sessionQuads ? 100.0 * double(m_sessionCulled) / double(m_sessionQuads) : 0.0, double(m_sessionOnScreen) / f);
        }
        report += fmt::format("\ndevice: {}\n", dev.summary());
        report += fmt::format("\ntrigger census (object ID x count, from this level's objects):\n{}\n", m_sessionCensus);
        Diagnostics::get().sessionReport(m_sessionLabel, report);
    }
}
