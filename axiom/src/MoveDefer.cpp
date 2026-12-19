#include "MoveDefer.hpp"
#include "Config.hpp"
#include <algorithm>

#include <Geode/Geode.hpp>
#include <Geode/binding/EffectGameObject.hpp>
#include <Geode/binding/CCMoveCNode.hpp>
#include <Geode/binding/GJEffectManager.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>

using namespace geode::prelude;

namespace axiom {
    namespace {
        // Trigger object IDs whose target groups are never moved, rotated, scaled or read as
        // positions by GD (colour, pulse, alpha, toggle, spawn, counters, items, collision and
        // death/touch events, random, sequence, timers, stop, animate, time warp, link
        // visible). Move (901) is the one Axiom defers. Every other trigger blocks its target
        // and centre groups.
        bool harmlessTrigger(int id) {
            switch (id) {
                case 899: case 1006: case 1007: case 1049: case 1268: case 1585: case 1595: case 1611:
                case 1616: case 1811: case 1812: case 1815: case 1817: case 1912: case 1935: case 2068:
                case 3604: case 3607: case 3609: case 3614: case 3615: case 3617: case 3618: case 3619:
                case 3620: case 3641: case 3662:
                    return true;
                default:
                    return false;
            }
        }
        inline uint8_t byteAt(void const* p, size_t off) {
            return *reinterpret_cast<uint8_t const*>(reinterpret_cast<uintptr_t>(p) + off);
        }
    }

    MoveDefer& MoveDefer::get() {
        static MoveDefer m;
        return m;
    }

    bool MoveDefer::deferrable(GameObject* o) const {
        if (!o || o->m_objectType != GameObjectType::Decoration || m_mainObjects.count(o) || m_excluded.count(o)) return false;
        if (byteAt(o, 0x305) != 0) return false;  // GD's "always process" flag
        if (!o->m_groups) return false;
        for (int i = 0; i < o->m_groupCount && i < 10; i++) {
            if (m_blockedGroups.count(o->m_groups->at(i))) return false;
        }
        return true;
    }

    void MoveDefer::beginLevel(GJBaseGameLayer* layer, bool enabled) {
        endLevel();
        if (!layer || !layer->m_objects) return;
        m_layer = layer;
        m_enabled = enabled;
        std::unordered_set<int> groups;
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (!obj) continue;
            m_levelObjects++;
            if (obj->m_groups) {
                for (int i = 0; i < obj->m_groupCount && i < 10; i++) {
                    int g = obj->m_groups->at(i);
                    if (g > 0) groups.insert(g);
                }
            }
            // Any effect object (triggers, and to be safe orbs/pads too) that isn't a move or a
            // known-harmless trigger blocks the groups it points at.
            int id = obj->m_objectID;
            if (id == 901 || harmlessTrigger(id)) continue;
            if (auto eff = typeinfo_cast<EffectGameObject*>(obj)) {
                // Follow (1347) moves its target like a move trigger; Axiom defers that too.
                // Its followee (centre group) stays blocked.
                if (eff->m_targetGroupID > 0 && id != 1347) m_blockedGroups.insert(eff->m_targetGroupID);
                if (eff->m_centerGroupID > 0) m_blockedGroups.insert(eff->m_centerGroupID);
            }
        }
        for (int g : groups) {
            if (auto m = layer->tryGetMainObject(g)) m_mainObjects.insert(m);
        }
        m_blockedGroupCount = m_blockedGroups.size();
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (deferrable(obj)) {
                m_deferrableObjects++;
                if (m_watch.size() < 4096) m_watch.push_back(obj);
            }
        }
        if (m_deferrableObjects == 0) m_enabled = false;
    }

    void MoveDefer::endLevel() {
        for (auto& [a, e] : m_cache) {
            if (e.kept) e.kept->release();
        }
        m_cache.clear();
        m_pending.clear();
        m_touched.clear();
        m_touchedSet.clear();
        m_mainObjects.clear();
        m_blockedGroups.clear();
        m_excluded.clear();
        m_excludedCount = 0;
        m_strikes = 0;
        m_strikeLog.clear();
        m_watch.clear();
        m_watchPos.clear();
        m_watchCursor = 0;
        m_layer = nullptr;
        m_enabled = false;
        m_inStep = false;
        m_visibleStep = true;
        m_fallbackReason.clear();
        m_deferrableObjects = m_levelObjects = m_blockedGroupCount = 0;
        m_calls = m_deferredCalls = m_movesSkipped = m_movesApplied = m_flushes = m_checks = m_followDeferred = 0;
        m_inFollow = false;
        m_followSplit.clear();
    }

    void MoveDefer::exclude(CCArray* arr, char const* who) {
        if (!arr || !m_layer) return;
        bool changed = false;
        for (auto o : CCArrayExt<GameObject*>(arr)) {
            if (!o) break;
            if (m_excluded.insert(o).second) {
                m_excludedCount++;
                if (m_enabled && o->m_objectType == GameObjectType::Decoration) changed = true;
            }
        }
        if (!changed || !m_enabled) return;
        // Apply what's pending for everything, then rebuild the split arrays without them.
        flush();
        for (auto& [a, e] : m_cache) {
            if (e.kept) e.kept->release();
        }
        m_cache.clear();
        m_watch.erase(std::remove_if(m_watch.begin(), m_watch.end(), [&](GameObject* o) { return m_excluded.count(o) != 0; }), m_watch.end());
        m_watchPos.clear();
        (void)who;
    }

    void MoveDefer::afterPass(char const* pass) {
        // Same check as stepEnd, but per pass, so the log names the pass that moved it.
        // First offences: take that object off the fast path (pending moves applied first)
        // and carry on. After 20, the whole level goes back to vanilla.
        if (!m_enabled || !m_inStep || m_visibleStep || m_watchPos.empty()) return;
        for (uint32_t k = 0; k < m_watchPos.size(); k++) {
            auto o = m_watch[(m_watchCursor + k) % m_watch.size()];
            if (o->m_positionX == m_watchPos[k].first && o->m_positionY == m_watchPos[k].second) continue;
            auto what = fmt::format(
                "decoration object id {} was moved by GD's {} pass during an undrawn step (({:.3f}, {:.3f}) -> ({:.3f}, {:.3f})), {}",
                o->m_objectID, pass, m_watchPos[k].first, m_watchPos[k].second, o->m_positionX, o->m_positionY,
                m_touchedSet.count(o) ? "it had moves pending" : "it had no moves pending");
            m_watchPos.clear();
            if (++m_strikes > 20) {
                fallback("switched to vanilla after 20 objects were moved by something Axiom doesn't track; last: " + what);
                return;
            }
            if (m_strikeLog.size() < 5) m_strikeLog.push_back(what);
            log::info("Axiom: move fast path: excluded one object: {}", what);
            flush();
            m_excluded.insert(o);
            m_excludedCount++;
            for (auto& [a, e] : m_cache) {
                if (e.kept) e.kept->release();
            }
            m_cache.clear();
            m_watch.erase(std::remove(m_watch.begin(), m_watch.end(), o), m_watch.end());
            return;
        }
    }

    void MoveDefer::beforeSilentMove() {
        // Instant (silent) moves fired by move triggers touch the group directly; apply what's
        // pending first so the order of additions stays GD's.
        flush();
    }

    void MoveDefer::discard() {
        m_pending.clear();
        m_touched.clear();
        m_touchedSet.clear();
    }

    MoveDefer::Entry& MoveDefer::split(CCArray* arr) {
        auto& e = m_cache[arr];
        unsigned count = arr->count();
        if (!e.kept || e.srcCount != count) {
            if (e.kept) e.kept->release();
            e.kept = CCArray::createWithCapacity(count);
            e.kept->retain();
            e.deferred.clear();
            for (auto o : CCArrayExt<GameObject*>(arr)) {
                if (!o) break;  // GD stops at the first null
                if (deferrable(o)) e.deferred.push_back(o);
                else e.kept->addObject(o);
            }
            e.srcCount = count;
        }
        return e;
    }

    void MoveDefer::record(Entry const& e, double dx, double dy) {
        if (dx != 0.0 || dy != 0.0) {
            m_pending.push_back({&e, dx, dy});
            for (auto o : e.deferred) {
                if (m_touchedSet.insert(o).second) m_touched.push_back(o);
            }
        }
    }

    CCArray* MoveDefer::onMove(CCArray* arr, double dx, double dy) {
        m_calls++;
        if (!arr || !m_inStep || m_visibleStep) return arr;
        auto& e = split(arr);
        if (e.deferred.empty()) return arr;
        // GD skips the whole call only when both deltas are zero and the node isn't forced;
        // moveObjects itself then adds nothing, so a zero op needs no record.
        record(e, dx, dy);
        m_deferredCalls++;
        m_movesSkipped += e.deferred.size();
        return e.kept;
    }

    CCArray* MoveDefer::onFollowGroup(CCArray* arr) {
        if (!m_inFollow || !arr || !m_inStep || m_visibleStep) return arr;
        auto& e = split(arr);
        if (e.deferred.empty()) return arr;
        m_followSplit.push_back(&e);
        return e.kept;
    }

    void MoveDefer::beginFollow() {
        m_inFollow = m_enabled && m_inStep && !m_visibleStep;
        m_followSplit.clear();
    }

    void MoveDefer::endFollow() {
        if (!m_inFollow) return;
        m_inFollow = false;
        // GJBaseGameLayer::processFollowActions (2.2091): per follow node, in order, if the
        // followee (main object of m_centerGroupID) exists, GD has just stored the delta in
        // m_moveX/m_moveY and added it to getGroup(tag): y if non-zero, x if non-zero and not
        // m_tempOffsetXRelated -- the same rule moveObjects uses, so the same replay applies.
        if (!m_layer->m_effectManager || m_followSplit.empty()) return;
        for (auto node : m_layer->m_effectManager->m_followActionVector) {
            if (!node || !m_layer->tryGetMainObject(node->m_centerGroupID)) continue;
            auto arr = m_layer->getGroup(node->getTag());
            if (!arr) continue;
            auto it = m_cache.find(arr);
            if (it == m_cache.end() || it->second.deferred.empty()) continue;
            record(it->second, node->m_moveX, node->m_moveY);
            m_followDeferred += it->second.deferred.size();
        }
        m_followSplit.clear();
    }

    void MoveDefer::flush() {
        if (m_pending.empty()) return;
        m_flushes++;
        // Same per-object arithmetic as moveObjects, in the original order.
        for (auto const& op : m_pending) {
            for (auto o : op.e->deferred) {
                if (op.dx != 0.0 && !o->m_tempOffsetXRelated) o->m_positionX = o->m_positionX + op.dx;
                if (op.dy != 0.0) o->m_positionY = o->m_positionY + op.dy;
                m_movesApplied++;
            }
        }
        for (auto o : m_touched) {
            o->dirtifyObjectPos();
            o->dirtifyObjectRect();
            m_layer->updateObjectSection(o);
        }
        discard();
    }

    void MoveDefer::fallback(std::string reason) {
        flush();
        m_enabled = false;
        m_fallbackReason = std::move(reason);
        log::warn("Axiom: move triggers {}", m_fallbackReason);
    }

    void MoveDefer::stepBegin(bool visible) {
        m_inStep = true;
        m_visibleStep = visible;
        if (visible) {
            flush();
            return;
        }
        // Self-check sample for this undrawn step.
        m_watchPos.clear();
        if (m_watch.empty()) return;
        for (uint32_t k = 0; k < 32 && k < m_watch.size(); k++) {
            auto o = m_watch[(m_watchCursor + k) % m_watch.size()];
            m_watchPos.push_back({o->m_positionX, o->m_positionY});
        }
    }

    void MoveDefer::stepEnd() {
        m_inStep = false;
        if (m_visibleStep || m_watchPos.empty()) return;
        for (uint32_t k = 0; k < m_watchPos.size(); k++) {
            auto o = m_watch[(m_watchCursor + k) % m_watch.size()];
            m_checks++;
            if (o->m_positionX != m_watchPos[k].first || o->m_positionY != m_watchPos[k].second) {
                fallback(fmt::format(
                    "switched to vanilla: decoration object id {} moved during an undrawn step by something other than a move trigger "
                    "(({:.3f}, {:.3f}) -> ({:.3f}, {:.3f}))",
                    o->m_objectID, m_watchPos[k].first, m_watchPos[k].second, o->m_positionX, o->m_positionY));
                break;
            }
        }
        m_watchCursor = (m_watchCursor + 32) % std::max<size_t>(1, m_watch.size());
        m_watchPos.clear();
    }

    void MoveDefer::frameEnd() {
        // A frame can end without a drawn step (time-warp change); never draw stale positions.
        flush();
    }

    std::string MoveDefer::strikes() const {
        std::string out;
        for (auto const& s : m_strikeLog) out += "\n  self-check excluded: " + s;
        return out;
    }

    std::string MoveDefer::summary(uint64_t frames) const {
        double n = frames ? double(frames) : 1.0;
        std::string state = !m_fallbackReason.empty() ? m_fallbackReason
            : (m_deferrableObjects == 0 ? std::string("nothing to optimize (no eligible decoration)")
            : (m_layer ? std::string("optimization ON") : std::string("off")));
        return fmt::format(
            "move triggers: {}\n  eligible decoration objects: {} of {} ({} groups excluded because other triggers use them)\n"
            "  {} follow moves deferred, {} object moves deferred and applied on drawn steps ({:.0f} per frame), {} flushes, {} of {} move calls used the fast path, "
            "{} self-check samples passed, {} objects excluded at runtime (touched by area/enter effects or caught by the self-check)",
            state, m_deferrableObjects, m_levelObjects, m_blockedGroupCount, m_followDeferred, m_movesApplied, m_movesApplied / n, m_flushes,
            m_deferredCalls, m_calls, m_checks, m_excludedCount) + strikes();
    }
}

using namespace axiom;

class $modify(AxiomMoveDeferLayer, GJBaseGameLayer) {
    void update(float dt) {
        GJBaseGameLayer::update(dt);
        if (MoveDefer::get().active(this)) MoveDefer::get().frameEnd();
    }
    void processMoveActionsStep(float dt, bool visible) {
        bool on = MoveDefer::get().active(this);
        if (on) MoveDefer::get().stepBegin(visible);
        GJBaseGameLayer::processMoveActionsStep(dt, visible);
        if (on) MoveDefer::get().stepEnd();
    }
#define AXIOM_PASS(sig, call, name) \
    sig { bool on = MoveDefer::get().active(this); GJBaseGameLayer::call; if (on) MoveDefer::get().afterPass(name); }
    AXIOM_PASS(void processDynamicObjectActions(int t, float dt), processDynamicObjectActions(t, dt), "dynamic move")
    AXIOM_PASS(void processTransformActions(bool v), processTransformActions(v), "scale/transform")
    AXIOM_PASS(void processRotationActions(), processRotationActions(), "rotate")
    AXIOM_PASS(void processMoveActions(), processMoveActions(), "move")
    AXIOM_PASS(void processPlayerFollowActions(float dt), processPlayerFollowActions(dt), "follow player Y")
    AXIOM_PASS(void processAdvancedFollowActions(float dt), processAdvancedFollowActions(dt), "advanced follow")
    void processFollowActions() {
        bool on = MoveDefer::get().active(this);
        if (on) MoveDefer::get().beginFollow();
        GJBaseGameLayer::processFollowActions();
        if (on) { MoveDefer::get().endFollow(); MoveDefer::get().afterPass("follow"); }
    }
    CCArray* getGroup(int id) {
        auto arr = GJBaseGameLayer::getGroup(id);
        return MoveDefer::get().active(this) ? MoveDefer::get().onFollowGroup(arr) : arr;
    }
    AXIOM_PASS(void processAreaActions(float dt, bool v), processAreaActions(dt, v), "area/enter effect")
#undef AXIOM_PASS
    void moveObjectsSilent(int group, double dx, double dy) {
        if (MoveDefer::get().active(this)) MoveDefer::get().beforeSilentMove();
        GJBaseGameLayer::moveObjectsSilent(group, dx, dy);
    }
    void moveObjects(CCArray* objects, double dx, double dy, bool lockPlayerY) {
        if (MoveDefer::get().active(this)) objects = MoveDefer::get().onMove(objects, dx, dy);
        GJBaseGameLayer::moveObjects(objects, dx, dy, lockPlayerY);
    }
};

class $modify(AxiomMoveDeferPlayLayer, PlayLayer) {
    void resetLevel() {
        MoveDefer::get().discard();
        PlayLayer::resetLevel();
    }
    void loadFromCheckpoint(CheckpointObject* checkpoint) {
        MoveDefer::get().discard();
        PlayLayer::loadFromCheckpoint(checkpoint);
    }
};
