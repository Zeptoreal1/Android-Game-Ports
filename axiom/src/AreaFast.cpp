#include "AreaFast.hpp"
#include "Clock.hpp"
#include "Config.hpp"
#include "MoveDefer.hpp"

#include <Geode/Geode.hpp>
#include <Geode/binding/EnterEffectInstance.hpp>
#include <Geode/binding/EnterEffectObject.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>

using namespace geode::prelude;

namespace axiom {
    namespace {
        constexpr char const* kNames[AreaFast::kKinds] = {"move", "rotate", "scale", "fade", "tint"};

        // Raw offsets checked against the 2.2091 arm64 binary (processAreaMoveGroupAction).
        inline uint8_t byteAt(void const* p, size_t off) {
            return *reinterpret_cast<uint8_t const*>(reinterpret_cast<uintptr_t>(p) + off);
        }
    }

    AreaFast& AreaFast::get() {
        static AreaFast a;
        return a;
    }

    void AreaFast::beginLevel(GJBaseGameLayer* layer, bool enabled, bool probe) {
        endLevel();
        if (!layer || !layer->m_objects) return;
        m_layer = layer;
        m_enabled = enabled;
        m_probe = probe;
        // Every object that some trigger could read as a position source: the main object of
        // each of its groups (centre, follow target, camera target, area centre...).
        std::unordered_set<int> groups;
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (!obj) continue;
            m_levelObjects++;
            if (!obj->m_groups) continue;
            for (int i = 0; i < obj->m_groupCount && i < 10; i++) {
                int g = obj->m_groups->at(i);
                if (g > 0) groups.insert(g);
            }
        }
        for (int g : groups) {
            if (auto m = layer->tryGetMainObject(g)) m_mainObjects.insert(m);
        }
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (obj && obj->m_objectType == GameObjectType::Decoration && !m_mainObjects.count(obj) &&
                byteAt(obj, 0x305) == 0)
                m_deferrableObjects++;
        }
    }

    void AreaFast::endLevel() {
        for (auto& [arr, e] : m_cache) {
            if (e.filtered) e.filtered->release();
        }
        m_cache.clear();
        m_seen.clear();
        m_mainObjects.clear();
        m_layer = nullptr;
        m_stats = {};
        m_deferrableObjects = m_levelObjects = 0;
        m_visibleStep = true;
        m_inStep = false;
        m_sawVisible = m_filteredThisFrame = false;
        m_missedFrames = 0;
        m_fallbackReason.clear();
    }

    CCArray* AreaFast::filter(Kind k, CCArray* arr, bool statefulCall) {
        auto& st = m_stats[k];
        st.calls++;
        // Whatever an area or enter effect touches must not be on the deferred move path.
        if (arr && m_seen.insert(arr).second) MoveDefer::get().exclude(arr, kNames[k]);
        if (!arr || !m_enabled || !m_inStep || m_visibleStep) return arr;
        if (statefulCall) {
            st.statefulCalls++;
            return arr;
        }
        auto& e = m_cache[arr];
        unsigned count = arr->count();
        if (!e.filtered || e.srcCount != count) {
            if (e.filtered) e.filtered->release();
            e.filtered = CCArray::createWithCapacity(count);
            e.filtered->retain();
            e.removed = 0;
            for (auto o : CCArrayExt<GameObject*>(arr)) {
                if (!o) break;  // GD stops at the first null too
                bool deferrable = o->m_objectType == GameObjectType::Decoration && !m_mainObjects.count(o) &&
                    byteAt(o, 0x305) == 0;
                if (deferrable) e.removed++;
                else e.filtered->addObject(o);
            }
            e.srcCount = count;
        }
        if (!e.removed) return arr;
        m_filteredThisFrame = true;
        st.deferredCalls++;
        st.objectsSkipped += e.removed;
        return e.filtered;
    }

    void AreaFast::frameEnd() {
        // GD can end a frame without a drawn step (time-warp change mid-frame collapses the
        // remaining steps). Skipped decoration objects then show without their area offset
        // for that one frame. Count it; if it keeps happening, this level goes back to vanilla.
        if (m_enabled && m_filteredThisFrame && !m_sawVisible) {
            m_missedFrames++;
            if (m_missedFrames >= 3) {
                m_enabled = false;
                m_fallbackReason = fmt::format(
                    "switched to vanilla: {} frames ended without a drawn physics step (time warp changes)", m_missedFrames);
                log::warn("Axiom: area triggers {}", m_fallbackReason);
            }
        }
    }

    void AreaFast::record(Kind k, CCArray* passed, CCArray*, int64_t ns) {
        auto& st = m_stats[k];
        st.ns += ns;
        if (passed) st.objectsPassed += passed->count();
    }

    std::string AreaFast::summary(uint64_t frames) const {
        double n = frames ? double(frames) : 1.0;
        std::string out = fmt::format(
            "area triggers: {} (decoration objects that can skip undrawn steps: {} of {})",
            !m_fallbackReason.empty() ? m_fallbackReason : (m_enabled ? std::string("optimization ON") : std::string("optimization OFF (vanilla)")),
            m_deferrableObjects, m_levelObjects);
        if (m_missedFrames) out += fmt::format("\n  frames without a drawn step while skipping: {}", m_missedFrames);
        bool any = false;
        for (int k = 0; k < kKinds; k++) {
            auto const& s = m_stats[k];
            if (!s.calls) continue;
            any = true;
            uint64_t total = s.objectsPassed + s.objectsSkipped;
            out += fmt::format(
                "\n  area {}: {:.3f} ms per frame, {:.1f} calls per frame; {} object updates skipped of {} ({:.1f}%); "
                "{} calls on undrawn steps used the fast path, {} kept vanilla (trigger keeps per-object state)",
                kNames[k], s.ns / n / 1e6, s.calls / n, s.objectsSkipped, total,
                total ? 100.0 * double(s.objectsSkipped) / double(total) : 0.0, s.deferredCalls, s.statefulCalls);
        }
        if (!any) out += "\n  no area triggers ran in this level";
        return out;
    }
}

using namespace axiom;

namespace {
    // EnterEffectObject byte 0x7b5: per-object ease state kept in EnterEffectInstance across
    // steps (indexed by array position), so filtering would change it.
    bool keepsState(EnterEffectInstance* inst) {
        if (!inst || !inst->m_gameObject) return true;
        return byteAt(inst->m_gameObject, 0x7b5) != 0;
    }

    struct Call {
        AreaFast::Kind k; CCArray* orig; CCArray* use; int64_t t0; bool on;
        Call(GJBaseGameLayer* l, AreaFast::Kind k, CCArray* arr, bool stateful)
            : k(k), orig(arr), use(arr), t0(0), on(AreaFast::get().active(l)) {
            if (!on) return;
            use = AreaFast::get().filter(k, arr, stateful);
            t0 = nowNs();
        }
        ~Call() {
            if (on) AreaFast::get().record(k, use, orig, nowNs() - t0);
        }
    };
}

class $modify(AxiomAreaLayer, GJBaseGameLayer) {
    void update(float dt) {
        bool on = AreaFast::get().active(this);
        if (on) AreaFast::get().frameBegin();
        GJBaseGameLayer::update(dt);
        if (on) AreaFast::get().frameEnd();
    }
    void processMoveActionsStep(float dt, bool visible) {
        bool on = AreaFast::get().active(this);
        if (on) AreaFast::get().setStep(visible);
        GJBaseGameLayer::processMoveActionsStep(dt, visible);
        if (on) AreaFast::get().endStep();
    }
    void processAreaMoveGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int a, int b, int c, int d,
                                    int start, bool targetGroups, bool reset) {
        Call call(this, AreaFast::Move, objs, targetGroups || keepsState(inst));
        GJBaseGameLayer::processAreaMoveGroupAction(call.use, inst, pos, a, b, c, d, start, targetGroups, reset);
    }
    void processAreaRotateGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int a, int b, int c, int d,
                                      int start, bool targetGroups, bool reset) {
        Call call(this, AreaFast::Rotate, objs, targetGroups || keepsState(inst));
        GJBaseGameLayer::processAreaRotateGroupAction(call.use, inst, pos, a, b, c, d, start, targetGroups, reset);
    }
    void processAreaTransformGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int a, int b, int c,
                                         int d, int start, bool targetGroups, bool reset) {
        Call call(this, AreaFast::Transform, objs, targetGroups || keepsState(inst));
        GJBaseGameLayer::processAreaTransformGroupAction(call.use, inst, pos, a, b, c, d, start, targetGroups, reset);
    }
    void processAreaFadeGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, bool targetGroups) {
        Call call(this, AreaFast::Fade, objs, targetGroups || keepsState(inst));
        GJBaseGameLayer::processAreaFadeGroupAction(call.use, inst, pos, targetGroups);
    }
    void processAreaTintGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, bool targetGroups) {
        Call call(this, AreaFast::Tint, objs, targetGroups || keepsState(inst));
        GJBaseGameLayer::processAreaTintGroupAction(call.use, inst, pos, targetGroups);
    }
};

// Layout checks against the offsets read from the 2.2091 arm64 binary.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Winvalid-offsetof"
static_assert(offsetof(EnterEffectInstance, m_gameObject) == 0xa8);
static_assert(offsetof(GameObject, m_objectType) == 0x398);
static_assert(offsetof(GameObject, m_positionXOffset) == 0x29c);
static_assert(offsetof(GameObject, m_tempOffsetXRelated) == 0x2c4);
static_assert(offsetof(GameObject, m_positionX) == 0x3b0);
#pragma clang diagnostic pop
