#include "Overlay.hpp"
#include "Config.hpp"
#include "Device.hpp"
#include "FramePacing.hpp"
#include "FrameStats.hpp"
#include "BatchRender.hpp"
#include "FastFormat.hpp"
#include "Profiler.hpp"
#include "WorkerPool.hpp"

#include <Geode/cocos/label_nodes/CCLabelBMFont.h>
#include <Geode/cocos/CCDirector.h>
#include <Geode/ui/OverlayManager.hpp>
#include <fmt/format.h>
#include <algorithm>

using namespace geode::prelude;

namespace axiom {
    Overlay& Overlay::get() {
        static Overlay o;
        return o;
    }

    void Overlay::destroy() {
        if (m_label) {
            m_label->removeFromParent();
            m_label->release();
            m_label = nullptr;
        }
    }

    void Overlay::ensureLabel() {
        // OverlayManager drops its children when textures reload; recreate in that case so
        // the label never points at a released font atlas.
        if (m_label && !m_label->getParent()) {
            m_label->release();
            m_label = nullptr;
        }
        if (m_label) return;
        auto overlay = OverlayManager::get();
        if (!overlay) return;
        m_label = CCLabelBMFont::create("Axiom", "chatFont.fnt");
        if (!m_label) return;
        m_label->retain();
        m_label->setAnchorPoint({0.f, 1.f});
        m_label->setScale(0.45f);
        m_label->setOpacity(220);
        auto size = CCDirector::sharedDirector()->getWinSize();
        m_label->setPosition({4.f, size.height - 4.f});
        overlay->addChild(m_label, 1000);
    }

    void Overlay::refreshVisibility() {
        if (!(Config::get().enabled && Config::get().overlay)) destroy();
    }

    void Overlay::update(int64_t now, int totalObjects, int triggerObjects) {
        if (!(Config::get().enabled && Config::get().overlay)) {
            if (m_label) destroy();
            return;
        }
        if (now - m_lastUpdate < 250'000'000LL && m_label && m_label->getParent()) return;
        m_lastUpdate = now;
        ensureLabel();
        if (!m_label) return;

        StatsSnapshot s;
        if (!FrameStats::get().latest(s)) return;
        auto dev = Device::get().snapshot();
        auto& pool = WorkerPool::get();
        // Top three CPU zones of the last frame (inclusive times).
        auto const& z = Profiler::get().lastFrame();
        std::string zonesText;
        if (Profiler::get().on()) {
            int order[kZoneCount];
            for (int i = 0; i < kZoneCount; i++) order[i] = i;
            std::sort(order, order + kZoneCount, [&](int a, int b) { return z.ns[a] > z.ns[b]; });
            for (int k = 0; k < 3; k++) {
                if (z.ns[order[k]] <= 0) break;
                zonesText += fmt::format("{}{} {:.2f}", k ? "  " : "", zoneName(Zone(order[k])), z.ns[order[k]] / 1e6);
            }
        }
        if (zonesText.empty()) zonesText = "-";
        auto b = BatchRender::get().lastFrame();
        auto& ff = FastFormat::get();
        uint64_t ffCalls = ff.calls.load();
        std::string gpuText = s.gpuMs >= 0 ? fmt::format("{:.2f} ms", s.gpuMs) : std::string("not measured (no timer query)");
        auto text = fmt::format(
            "FPS {:.0f}  avg {:.0f}  1% {:.0f}  0.1% {:.0f}  (target {})\n"
            "frame {:.2f} ms  median {:.2f}  p99 {:.2f}\n"
            "CPU drawScene {:.2f}  update {:.2f}  vis {:.2f}  visit {:.2f}\n"
            "triggers {:.2f}  collisions {:.2f}  top: {}\n"
            "GPU {}\n"
            "batches {}  quads {}  culled {:.0f}%  culled draws {}  [{}]\n"
            "upload {:.0f} KB/frame  scan {:.2f} ms  par {}  fmt fast {}/{}\n"
            "draws {}  objects {}  active {}  triggers {}\n"
            "workers {}  util {:.0f}%  RSS {:.0f} MB  thermal {}\n"
            "estimate: {}",
            s.fps, s.avgFps, s.low1, s.low01, FramePacing::get().targetFps(),
            s.frameMs, s.medianMs, s.p99Ms,
            s.cpuMs, s.updateMs, s.visibilityMs, s.visitMs,
            s.triggerMs, s.collisionMs, zonesText,
            gpuText,
            b.batches, b.quads, s.culledPct, b.culledDraws, BatchRender::get().controllerState(),
            b.uploadBytes / 1024.0, b.scanNs / 1e6, b.parallelScans, ff.stackHits.load(), ffCalls,
            s.draws, totalObjects, s.activeObjects, triggerObjects,
            pool.activeWorkers(), pool.utilization() * 100.f, dev.rssBytes / (1024.0 * 1024.0), dev.thermalLabel(),
            s.bottleneck);
        m_label->setString(text.c_str());
    }
}
