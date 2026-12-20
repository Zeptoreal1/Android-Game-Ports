#include "VisSkip.hpp"

#include <Geode/Geode.hpp>
#include <Geode/binding/GJEffectManager.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/binding/PlayLayer.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/GJEffectManager.hpp>
#include <Geode/modify/PlayLayer.hpp>
#include <cstring>

using namespace geode::prelude;

// Offsets below are GD 2.2091 android64, read from PlayLayer::updateVisibility (0x700cd4),
// PlayLayer::getRelativeModNew (0x6f5930) and PlayLayer::applyEnterEffect (0x6f5980).
namespace {
    template <class T> T& fld(void* o, uintptr_t off) { return *reinterpret_cast<T*>(reinterpret_cast<uintptr_t>(o) + off); }
    template <class T> T const& fldc(void const* o, uintptr_t off) { return *reinterpret_cast<T const*>(reinterpret_cast<uintptr_t>(o) + off); }

    // PlayLayer
    constexpr uintptr_t kVisible = 0x31a0, kVisibleCount = 0x31b8;
    constexpr uintptr_t kCamX = 0x4b4, kViewWidth = 0x317c, kHalfWidth = 0x3188, kLastRealPos = 0x37bc;
    constexpr uintptr_t kFlipRefresh = 0x313c, kReparentSet = 0x38f8;
    constexpr uintptr_t kCacheRgb = 0x39c8, kCacheOpacity = 0x39e0;
    // GameObject
    constexpr uintptr_t kMainMode = 0x290, kMainChannel = 0x294, kSecMode = 0x528, kSecChannel = 0x52c;
    constexpr uintptr_t kHalfW = 0x34c, kActivated = 0x305, kAnimated = 0x377, kAudioScale = 0x3c8;
    constexpr uintptr_t kEnterSide1 = 0x3f0, kEnterSide0 = 0x3f2, kEnterOnce = 0x3f8, kObjType = 0x404;
    constexpr uintptr_t kNoFadeFlags = 0x408, kCapPath = 0x430, kGlowColor = 0x431, kGlowAlt = 0x432;
    constexpr uintptr_t kUnk458 = 0x458, kForceEnter = 0x541, kGroupOpacity = 0x444;
    constexpr uintptr_t kHolder1 = 0x448, kHolder2 = 0x450, kColorSprite = 0x378;

    // PlayLayer::getRelativeModNew(pt, width, offset, ?, side) with offset 0, GD's float steps.
    inline bool modIsOne(float x, float camX, float viewW, bool side) {
        float v = side ? (((camX + viewW) - x) + 0.f) / 70.f : ((x - camX) - 0.f) / 70.f;
        return v >= 1.f;  // clampf(v, 0, 1) == 1
    }
}

namespace axiom {
    VisSkip& VisSkip::get() {
        static VisSkip v;
        return v;
    }

    void VisSkip::beginLevel(PlayLayer* layer, bool enabled) {
        endLevel();
        m_layer = layer;
        m_enabled = enabled && layer;
        m_snap.reserve(16384);
    }

    void VisSkip::endLevel() {
        m_layer = nullptr;
        m_enabled = false;
        m_inVis = m_compacted = false;
        m_snap.clear();
        m_never.clear();
        m_full.clear(); m_kept.clear(); m_skipped.clear(); m_check.clear();
        m_frame = 0;
        m_frames = m_visible = m_skippedTotal = m_checks = m_mismatch = 0;
        m_mismatchLog.clear();
    }

    // Flags under which GD's loop body may write something even in a steady state.
    bool VisSkip::staticOk(GameObject* o) const {
        if (!fldc<uint8_t>(o, kActivated)) return false;                 // activateObject would run
        if (fldc<int>(o, kMainChannel) < 1) return false;               // updateMainColor() every frame
        if (fldc<uint8_t>(o, kAnimated) || fldc<uint8_t>(o, kAudioScale)) return false;
        if (fldc<uint8_t>(o, kNoFadeFlags) || fldc<uint8_t>(o, kCapPath)) return false;
        if (fldc<uint8_t>(o, kGlowColor) || fldc<uint8_t>(o, kGlowAlt)) return false;
        if (fldc<uint8_t>(o, kUnk458) || fldc<uint8_t>(o, kForceEnter)) return false;
        if (fldc<int16_t>(o, kEnterSide1) != -1 || fldc<int16_t>(o, kEnterSide0) != -1) return false;
        if (fldc<uint8_t>(o, kEnterOnce)) return false;
        if (fldc<int>(o, kObjType) == 0x8f) return false;
        if (int(o->getType()) == 0x1e) return false;
        if (o->getHasSyncedAnimation() || o->getHasRotateAction()) return false;
        return true;
    }

    // Fully inside the fade window and idle in the enter effect: setOpacity(255) and
    // applyEnterEffect change nothing. Side and adjusted x as GD computes them.
    bool VisSkip::fadeIdle(GameObject* o, float camX, float half, float viewW) const {
        CCPoint real = o->getRealPosition();
        bool side = camX + half < real.x;                // 0x3f0 == -1 and 0x3f2 == -1 here
        // Enter type for this side: table PlayLayer+0x598 (side 1) or +0x5b0 (side 0), index 0x3f4.
        // -15 runs applyCustomEnterEffect every frame: never skip those.
        auto table = fldc<int*>(m_layer, side ? 0x598 : 0x5b0);
        if (!table || table[fldc<int16_t>(o, 0x3f4)] == -15) return false;
        float x = side ? real.x - fldc<float>(o, kHalfW) : real.x + fldc<float>(o, kHalfW);
        if (!o->ignoreFade() && !modIsOne(x, camX, viewW, side)) return false;
        // applyEnterEffect: getRelativeModNew(realPos, 70, 0, false, side) == 1 (or ignoreEnter).
        if (!o->ignoreEnter() && !modIsOne(real.x, camX, viewW, side)) return false;
        return true;
    }

    VisSkip::Out VisSkip::capture(GameObject* o) const {
        Out out{};
        std::memcpy(out.bytes, reinterpret_cast<uint8_t const*>(o) + 0x148, 8);
        out.px = fldc<float>(o, 0x4c);
        out.py = fldc<float>(o, 0x50);
        auto h1 = fldc<void*>(o, kHolder1), h2 = fldc<void*>(o, kHolder2);
        out.h1 = h1 ? fldc<float>(h1, 8) : -1.f;
        out.h2 = h2 ? fldc<float>(h2, 8) : -1.f;
        return out;
    }

    void VisSkip::beginVisibility() {
        m_inVis = true;
        m_compacted = false;
    }

    void VisSkip::afterColors() {
        if (!m_inVis || !m_layer) return;
        m_inVis = false;  // only the processColors call made by updateVisibility itself
        m_frame++;
        m_frames++;
        auto* L = m_layer;
        int n = fldc<int>(L, kVisibleCount);
        auto list = fldc<GameObject**>(L, kVisible);
        if (n <= 0 || !list) return;
        m_visible += uint64_t(n);
        // Frame-wide conditions under which the loop does extra work for everyone.
        if (L->isFlipping() || fldc<uint8_t>(L, kFlipRefresh)) return;
        if (fldc<size_t>(L, kReparentSet + 0x18) != 0) return;  // libc++ unordered_set size

        float camX = fldc<float>(L, kCamX), half = fldc<float>(L, kHalfWidth), viewW = fldc<float>(L, kViewWidth);
        auto em = L->m_effectManager;
        if (!em) return;

        m_validate = (m_frame % 32) == 0;
        m_full.assign(list, list + n);
        m_kept.clear();
        m_skipped.clear();
        m_check.clear();
        if (m_chanSeen.size() < 1101) m_chanSeen.assign(1101, 0);
        else std::fill(m_chanSeen.begin(), m_chanSeen.end(), 0);

        for (int i = 0; i < n; i++) {
            GameObject* o = list[i];
            bool keep = true;
            if (o) {
                int c1 = fldc<int>(o, kMainChannel);
                bool sec = o->hasSecondaryColor();
                int c2 = sec ? fldc<int>(o, kSecChannel) : 0;
                // The first user of a channel fills GD's colour cache: always let GD process it.
                // Record the value GD will cache for the channel this frame (main role first).
                bool first = false;
                if (c1 >= 1 && c1 < 1101 && !m_chanSeen[c1]) {
                    m_chanSeen[c1] = 1; first = true;
                    auto& c = o->colorForMode(fldc<int>(o, kMainMode), true);
                    m_chanRgb[c1 * 3] = c.r; m_chanRgb[c1 * 3 + 1] = c.g; m_chanRgb[c1 * 3 + 2] = c.b;
                    m_chanOp[c1] = o->opacityModForMode(fldc<int>(o, kMainMode), true);
                }
                if (sec && c2 >= 1 && c2 < 1101 && !m_chanSeen[c2]) {
                    m_chanSeen[c2] = 1; first = true;
                    auto& c = o->colorForMode(fldc<int>(o, kSecMode), false);
                    m_chanRgb[c2 * 3] = c.r; m_chanRgb[c2 * 3 + 1] = c.g; m_chanRgb[c2 * 3 + 2] = c.b;
                    m_chanOp[c2] = o->opacityModForMode(fldc<int>(o, kSecMode), false);
                }
                auto it = m_snap.find(o);
                if (!first && it != m_snap.end() && it->second.ok && it->second.frame + 1 >= m_frame &&
                    !m_never.count(o) && c1 < 1101 && c2 < 1101 && staticOk(o) &&
                    it->second.x == o->m_positionX && it->second.y == o->m_positionY &&
                    it->second.groupOpacity == fldc<float>(o, kGroupOpacity) &&
                    fadeIdle(o, camX, half, viewW)) {
                    // GD gives this object its channels' cached values (filled from the first
                    // user above). Same as what it was last given -> its setters do nothing.
                    auto const& s = it->second;
                    bool same = std::memcmp(&m_chanRgb[c1 * 3], s.rgb1, 3) == 0 && m_chanOp[c1] == s.op1;
                    if (same && sec) same = std::memcmp(&m_chanRgb[c2 * 3], s.rgb2, 3) == 0 && m_chanOp[c2] == s.op2;
                    keep = !same;
                }
            }
            if (keep) m_kept.push_back(o);
            else if (m_validate) { m_kept.push_back(o); m_check.push_back({o, capture(o)}); }
            else m_skipped.push_back(o);
        }
        if (m_skipped.empty()) return;
        // Compact: GD's loop sees only the kept objects, in the original order.
        for (size_t i = 0; i < m_kept.size(); i++) list[i] = m_kept[i];
        fld<int>(L, kVisibleCount) = int(m_kept.size());
        m_compacted = true;
        m_skippedTotal += m_skipped.size();
    }

    void VisSkip::restore() {
        if (!m_compacted || !m_layer) return;
        m_compacted = false;
        auto* L = m_layer;
        auto list = fldc<GameObject**>(L, kVisible);
        for (size_t i = 0; i < m_full.size(); i++) list[i] = m_full[i];
        fld<int>(L, kVisibleCount) = int(m_full.size());
        // GD's loop leaves the last object's real position here.
        if (!m_full.empty() && m_full.back() && (m_kept.empty() || m_kept.back() != m_full.back())) {
            fld<CCPoint>(L, kLastRealPos) = m_full.back()->getRealPosition();
        }
    }

    void VisSkip::beforeEnterEffects() { restore(); }

    void VisSkip::endVisibility() {
        restore();
        m_inVis = false;
        if (!m_layer || m_full.empty()) return;
        auto* L = m_layer;
        // Self-check on validation frames.
        for (auto& [o, before] : m_check) {
            m_checks++;
            Out after = capture(o);
            if (std::memcmp(&before, &after, sizeof(Out)) != 0) {
                m_mismatch++;
                m_never[o] = true;
                if (m_mismatchLog.size() < 5) m_mismatchLog.push_back(fmt::format("object id {} changed while Axiom would have skipped it", o->m_objectID));
            }
        }
        m_check.clear();
        // Snapshot what GD just gave every object it processed (its cache is now filled).
        auto rgb = fldc<uint8_t*>(L, kCacheRgb);
        auto opa = fldc<float*>(L, kCacheOpacity);
        if (!rgb || !opa) return;
        for (auto o : m_kept) {
            if (!o) continue;
            auto& s = m_snap[o];
            int c1 = fldc<int>(o, kMainChannel);
            if (c1 < 1 || c1 >= 1101) { s.ok = false; continue; }
            s.x = o->m_positionX; s.y = o->m_positionY;
            s.groupOpacity = fldc<float>(o, kGroupOpacity);
            std::memcpy(s.rgb1, rgb + c1 * 3, 3);
            s.op1 = opa[c1];
            if (o->hasSecondaryColor()) {
                int c2 = fldc<int>(o, kSecChannel);
                if (c2 < 1 || c2 >= 1101) { s.ok = false; continue; }
                std::memcpy(s.rgb2, rgb + c2 * 3, 3);
                s.op2 = opa[c2];
            }
            s.frame = m_frame;
            s.ok = staticOk(o);
        }
        // Skipped objects keep their snapshot; GD would have left them as they were.
        for (auto o : m_skipped) {
            auto it = m_snap.find(o);
            if (it != m_snap.end()) it->second.frame = m_frame;
        }
    }

    std::string VisSkip::summary(uint64_t) const {
        double f = m_frames ? double(m_frames) : 1.0;
        std::string out = fmt::format(
            "object visibility: {}; {:.0f} objects on screen per frame, {:.0f} skipped per frame ({:.1f}%) because nothing about them changed; "
            "self-check compared {} objects, {} changed (those are never skipped again)",
            m_layer ? "optimization ON" : "off", m_visible / f, m_skippedTotal / f,
            m_visible ? 100.0 * double(m_skippedTotal) / double(m_visible) : 0.0, m_checks, m_mismatch);
        for (auto const& s : m_mismatchLog) out += "\n  self-check: " + s;
        return out;
    }
}

using namespace axiom;

class $modify(AxiomVisPlayLayer, PlayLayer) {
    void updateVisibility(float dt) {
        bool on = VisSkip::get().active(this);
        if (on) VisSkip::get().beginVisibility();
        PlayLayer::updateVisibility(dt);
        if (on) VisSkip::get().endVisibility();
    }
};

class $modify(AxiomVisEffects, GJEffectManager) {
    void processColors() {
        GJEffectManager::processColors();
        auto pl = PlayLayer::get();
        if (pl && VisSkip::get().active(pl)) VisSkip::get().afterColors();
    }
};

class $modify(AxiomVisBase, GJBaseGameLayer) {
    void updateEnterEffects(float dt) {
        auto pl = PlayLayer::get();
        if (pl && static_cast<GJBaseGameLayer*>(pl) == this && VisSkip::get().active(pl)) VisSkip::get().beforeEnterEffects();
        GJBaseGameLayer::updateEnterEffects(dt);
    }
};
