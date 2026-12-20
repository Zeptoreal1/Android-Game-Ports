#include "MoveDefer.hpp"
#include "Config.hpp"
#include <algorithm>
#include <cmath>
#include <cstddef>

#include <Geode/Geode.hpp>
#include <Geode/binding/EffectGameObject.hpp>
#include <Geode/binding/CCMoveCNode.hpp>
#include <Geode/binding/GJEffectManager.hpp>
#include <Geode/binding/GroupCommandObject2.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/binding/PlayerObject.hpp>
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
                // Only ever read the main object of their groups (checked in GD 2.2091:
                // updateStaticCameraPosToGroup, getCameraEdgeValue, positionForShaderTarget,
                // speedForShaderTarget, updateGradientLayers, processCheckpoints,
                // activatePlatformerEndTrigger use tryGetMainObject and never the group
                // arrays). Main objects are never deferred, so these can't see a stale one.
                // Camera: zoom, static, offset, rotate, guide, edge, mode, gameplay offset.
                case 1913: case 1914: case 1916: case 2015: case 2016: case 2062: case 2925: case 2901:
                // Shaders: setup, shockwave, shockline, glitch, chromatic, chromatic glitch,
                // pixelate, lens circle, radial blur, motion blur, bulge, pinch, grayscale,
                // sepia, invert colour, hue, edit colour, split screen.
                case 2904: case 2905: case 2907: case 2909: case 2910: case 2911: case 2912: case 2913:
                case 2914: case 2915: case 2916: case 2917: case 2919: case 2920: case 2921: case 2922:
                case 2923: case 2924:
                // Gradient, checkpoint, end, options, gravity, BG/MG speed.
                case 2903: case 2063: case 3600: case 2899: case 2066: case 3606: case 3612:
                    return true;
                default:
                    return false;
            }
        }
        // Far deferral (solids, hazards, slopes): an object is deferred for one frame only if it is
        // more than kFar units (plus its own size) away in x from both players. y is ignored on
        // purpose: spider orbs/pads and the spider portal search the whole column. The frame's
        // deferral stops (everything applied, rest of the frame vanilla) if a player moves more
        // than kSlack in x, or a deferred group's pending moves add up to more than kPend in x.
        constexpr double kFar = 1200.0, kSlack = 150.0, kPend = 150.0;
        template <class T> T& fld(void* o, uintptr_t off) { return *reinterpret_cast<T*>(reinterpret_cast<uintptr_t>(o) + off); }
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
        // (0x305 is GameObject::m_isActivated, i.e. "on screen right now". It used to exclude objects
        // here, which only made the result depend on what was on screen when a group first moved.
        // Undrawn steps never draw or read deco, and the drawn step flushes first, so it isn't needed.)
        if (!o->m_groups) return false;
        for (int i = 0; i < o->m_groupCount && i < 10; i++) {
            if (m_blockedGroups.count(o->m_groups->at(i))) return false;
        }
        return true;
    }

    bool MoveDefer::farCandidate(GameObject* o) const {
        if (!o || !m_farAllowed || m_mainObjects.count(o) || m_excluded.count(o)) return false;
        auto t = o->m_objectType;
        if (t != GameObjectType::Solid && t != GameObjectType::Hazard && t != GameObjectType::Slope) return false;
        if (typeinfo_cast<EffectGameObject*>(o)) return false;
        if (o->m_hasGroupParent || o->m_hasAreaParent || !o->m_groups) return false;
        for (int i = 0; i < o->m_groupCount && i < 10; i++) {
            int g = o->m_groups->at(i);
            if (m_blockedGroups.count(g) || m_rotScaleTargets.count(g)) return false;
        }
        return true;
    }

    bool MoveDefer::farNow(GameObject* o) {
        if (m_noFar || !m_farAllowed || !m_layer) return false;
        auto& d = m_farDec[o];
        if (d.first == m_epoch) return d.second;
        auto p1 = m_layer->m_player1;
        auto p2 = m_layer->m_player2;
        if (!m_refSet) {
            m_ref1 = p1 ? p1->getPositionX() : 0.f;
            m_ref2 = p2 ? p2->getPositionX() : 0.f;
            m_refSet = true;
        }
        double half = 60.0 * std::max({1.0, double(std::fabs(o->m_scaleX)), double(std::fabs(o->m_scaleY))});
        double x = o->m_positionX;
        bool far = true;
        if (p1 && std::fabs(x - double(p1->getPositionX())) <= kFar + half) far = false;
        if (p2 && std::fabs(x - double(p2->getPositionX())) <= kFar + half) far = false;
        d = {m_epoch, far};
        return far;
    }

    bool MoveDefer::watchedNow(GameObject* o) const {
        if (!m_cand.count(o)) return true;
        auto it = m_farDec.find(o);
        return it != m_farDec.end() && it->second.first == m_epoch && it->second.second;
    }

    void MoveDefer::trip(char const* why) {
        flush();
        m_epoch++;
        m_refSet = false;
        m_noFar = true;
        m_trips++;
        if (m_tripLog.size() < 3) m_tripLog.push_back(why);
    }

    void MoveDefer::push(Op const& op) {
        m_pending.push_back(op);
        op.e->refs++;
        if (op.e->hasFar && (op.kind == OpMove)) {
            op.e->slack += std::fabs(op.dx);
            // Tripped at the end of the current call/pass, so every record of that pass is
            // flushed together and no entry keeps a stale far decision.
            if (op.e->slack > kPend) m_tripPending = true;
        }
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
            if (id == 747 || id == 2902 || id == 3022 || obj->m_objectType == GameObjectType::TeleportPortal)
                m_farOffReason = "this level has teleports (player position can jump)";
            if (id == 901 || harmlessTrigger(id)) continue;
            if (auto eff = typeinfo_cast<EffectGameObject*>(obj)) {
                // Follow (1347) moves its target like a move trigger; Axiom defers that too.
                // Its followee (centre group) stays blocked. Rotate (1346) and scale (2067)
                // targets are deferred too; their centres stay blocked.
                if (eff->m_targetGroupID > 0 && id != 1347 && id != 1346 && id != 2067) m_blockedGroups.insert(eff->m_targetGroupID);
                if (eff->m_targetGroupID > 0 && (id == 1346 || id == 2067)) m_rotScaleTargets.insert(eff->m_targetGroupID);
                if (eff->m_centerGroupID > 0) m_blockedGroups.insert(eff->m_centerGroupID);
                if (eff->m_targetGroupID > 0 || eff->m_centerGroupID > 0) m_blockers[id]++;
            }
        }
        for (int g : groups) {
            if (auto m = layer->tryGetMainObject(g)) m_mainObjects.insert(m);
        }
        m_blockedGroupCount = m_blockedGroups.size();
        if (!m_blockers.empty()) {
            std::vector<std::pair<int, int>> v(m_blockers.begin(), m_blockers.end());
            std::sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.second > b.second; });
            m_blockerText.clear();
            for (size_t i = 0; i < v.size() && i < 8; i++)
                m_blockerText += fmt::format("{}{} x{}", i ? ", " : "", v[i].first, v[i].second);
        }
        m_farAllowed = m_farOffReason.empty();
        uint32_t candWatch = 0;
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (deferrable(obj)) {
                m_deferrableObjects++;
                if (m_watch.size() < 4096) m_watch.push_back(obj);
            } else if (farCandidate(obj)) {
                m_cand.insert(obj);
                if (candWatch < 2048) { m_watch.push_back(obj); candWatch++; }
            }
        }
        m_candObjects = m_cand.size();
        if (m_deferrableObjects == 0 && m_cand.empty()) m_enabled = false;
    }

    void MoveDefer::endLevel() {
        m_blockers.clear();
        m_blockerText.clear();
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
        m_cand.clear();
        m_rotScaleTargets.clear();
        m_farDec.clear();
        m_noFar = m_refSet = false;
        m_farAllowed = false;
        m_farOffReason.clear();
        m_tripLog.clear();
        m_candObjects = m_farMoves = m_trips = 0;
        m_epoch++;
        m_layer = nullptr;
        m_enabled = false;
        m_inStep = false;
        m_visibleStep = true;
        m_fallbackReason.clear();
        m_deferrableObjects = m_levelObjects = m_blockedGroupCount = 0;
        m_calls = m_deferredCalls = m_movesSkipped = m_movesApplied = m_flushes = m_checks = m_followDeferred = m_rotateDeferred = m_transformDeferred = 0;
        m_inRotate = false;
        m_rot = {};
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
                if (m_enabled && (o->m_objectType == GameObjectType::Decoration || m_cand.count(o))) changed = true;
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
            if (!watchedNow(o)) continue;  // a solid that is near a player this frame moves normally
            auto what = fmt::format(
                "decoration object id {} was moved by GD's {} pass during an undrawn step (({:.3f}, {:.3f}) -> ({:.3f}, {:.3f})), {}",
                o->m_objectID, pass, m_watchPos[k].first, m_watchPos[k].second, o->m_positionX, o->m_positionY,
                m_touchedSet.count(o) ? "it had moves pending" : "it had no moves pending");
            m_watchPos.clear();
            ++m_strikes;  // never switches the level back: only this object leaves the fast path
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

    void MoveDefer::reset() {
        // Level reset / checkpoint load: pending moves are void and players jump, so far
        // decisions start over.
        discard();
        m_tripPending = false;
        m_epoch++;
        m_refSet = false;
    }

    void MoveDefer::discard() {
        for (auto const& op : m_pending) { op.e->refs = 0; op.e->slack = 0; }
        m_pending.clear();
        m_touched.clear();
        m_touchedSet.clear();
    }

    MoveDefer::Entry& MoveDefer::split(CCArray* arr) {
        auto& e = m_cache[arr];
        unsigned count = arr->count();
        if (!e.kept || e.srcCount != count) {
            e.objs.clear();
            e.cls.clear();
            e.nCand = 0;
            for (auto o : CCArrayExt<GameObject*>(arr)) {
                if (!o) break;  // GD stops at the first null
                uint8_t c = deferrable(o) ? 1 : ((m_cand.count(o) && !m_excluded.count(o)) ? 2 : 0);
                if (c == 2) e.nCand++;
                e.objs.push_back(o);
                e.cls.push_back(c);
            }
            e.srcCount = count;
            e.epoch = 0xffffffffu;
        }
        // Far status is decided once per object per frame, so an object in several groups is
        // either deferred in all of them or in none. Pending ops always point at entries
        // classified this frame (every frame starts with a flush).
        if (e.epoch == 0xffffffffu || (e.nCand && e.epoch != m_epoch && e.refs == 0)) classify(e);
        return e;
    }

    void MoveDefer::classify(Entry& e) {
        // The old array may still be in use by a caller up the stack: let the pool free it.
        if (e.kept) e.kept->autorelease();
        e.kept = CCArray::createWithCapacity(std::max<size_t>(1, e.objs.size()));
        e.kept->retain();
        e.deferred.clear();
        e.hasFar = false;
        e.slack = 0;
        for (size_t i = 0; i < e.objs.size(); i++) {
            auto o = e.objs[i];
            bool d = e.cls[i] == 1 || (e.cls[i] == 2 && farNow(o));
            if (d) {
                e.deferred.push_back(o);
                if (e.cls[i] == 2) e.hasFar = true;
            } else {
                e.kept->addObject(o);
            }
        }
        e.epoch = m_epoch;
    }

    void MoveDefer::record(Entry const& e, double dx, double dy) {
        if (dx != 0.0 || dy != 0.0) {
            Op op{&e, dx, dy};
            op.counter = fld<int>(m_layer, 0x3b0);
            push(op);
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
        if (m_tripPending) { m_tripPending = false; trip("a far-away group's pending moves passed the limit"); }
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
        if (m_tripPending) { m_tripPending = false; trip("a far-away group's pending moves passed the limit"); }
    }

    void MoveDefer::beginRotate() {
        m_inRotate = m_enabled && m_inStep && !m_visibleStep;
        m_rot = {};
    }

    void MoveDefer::endRotate() {
        // A pending spin-only action (no centre object) is applied by GD right after the
        // claim; record it here if it wasn't consumed by a claimMoveAction.
        if (m_inRotate && m_rot.valid) recordSpin();
        m_inRotate = false;
        m_rot = {};
    }

    CCArray* MoveDefer::onRotateGroup(CCArray* arr) {
        if (!m_inRotate || !arr) return arr;
        auto& e = split(arr);
        return e.deferred.empty() ? arr : e.kept;
    }

    // processRotationActions (2.2091): objects = getGroup(target) if the static array is
    // non-empty, else getOptimizedGroup(target).
    MoveDefer::Entry const* MoveDefer::rotateEntry(int target) {
        auto stat = m_layer->getStaticGroup(target);
        bool full = stat && stat->count() != 0;
        bool was = m_inRotate;
        m_inRotate = false;  // get the real arrays
        auto arr = full ? m_layer->getGroup(target) : m_layer->getOptimizedGroup(target);
        m_inRotate = was;
        if (!arr) return nullptr;
        auto& e = split(arr);
        return e.deferred.empty() ? nullptr : &e;
    }

    void MoveDefer::recordSpin() {
        auto pend = m_rot;
        m_rot.valid = false;
        if (pend.objRot == 0.f) return;
        auto e = rotateEntry(pend.target);
        if (!e) return;
        Op op{e, 0, 0};
        op.kind = OpSpin;
        op.objRot = pend.objRot;
        push(op);
        for (auto o : e->deferred) if (m_touchedSet.insert(o).second) m_touched.push_back(o);
        m_rotateDeferred += e->deferred.size();
    }

    void MoveDefer::onClaimRotation(int target, int center, float rot, float objRot) {
        if (m_inTransform) { m_xfObjRot = objRot; return; }
        if (!m_inRotate) return;
        if (m_rot.valid) recordSpin();  // previous action had no centre
        m_rot = {target, center, rot, objRot, true};
        if (!m_layer->tryGetMainObject(center)) recordSpin();
    }

    void MoveDefer::onClaimMove(int, float mx, float my) {
        if (m_inTransform) { m_xfMx = mx; m_xfMy = my; return; }
        if (!m_inRotate || !m_rot.valid) return;
        auto pend = m_rot;
        m_rot.valid = false;
        auto center = m_layer->tryGetMainObject(pend.center);
        if (!center) return;
        auto e = rotateEntry(pend.target);
        if (!e) return;
        static CCNode* helper = [] { auto n = CCNode::create(); n->retain(); return n; }();
        CCPoint c = center->getUnmodifiedPosition();
        helper->setPosition(c);
        helper->setScaleX(1.f);
        helper->setScaleY(1.f);
        helper->setSkewX(0.f);
        helper->setSkewY(0.f);
        helper->setRotation(pend.rot);
        CCAffineTransform t = helper->nodeToParentTransform();
        Op op{e, 0, 0};
        op.kind = OpRotate;
        op.a = t.a; op.b = t.b; op.c = t.c; op.d = t.d; op.tx = t.tx; op.ty = t.ty;
        op.cx = c.x; op.cy = c.y; op.mx = mx; op.my = my; op.objRot = pend.objRot;
        op.counter = fld<int>(m_layer, 0x3b0);
        push(op);
        for (auto o : e->deferred) if (m_touchedSet.insert(o).second) m_touched.push_back(o);
        m_rotateDeferred += e->deferred.size();
    }

    // ---- scale / transform (GJBaseGameLayer::processTransformActions, 2.2091) ----
    // GD copies m_effectManager->m_transformActionVector and, per action: tryGetMainObject(centre),
    // getStaticGroup, getOptimizedGroup (always), getGroup (if the static array is non-empty).
    // With a centre object it then calls claimRotationAction, claimMoveAction, sets up four
    // helper nodes, prepareTransformParent(true), and uses nodeToWorldTransform of the node at
    // 0x810 as the parent matrix M for every object. Without a centre it only scales, with
    // factors Axiom doesn't capture, so those actions are never deferred.
    static_assert(offsetof(GameObject, m_isActivated) == 0x305);
    static_assert(offsetof(GroupCommandObject2, m_targetGroupID) == 0x28);
    static_assert(offsetof(GroupCommandObject2, m_centerGroupID) == 0x2c);
    static_assert(offsetof(GroupCommandObject2, m_finishRelated) == 0x72);
    static_assert(offsetof(GJEffectManager, m_transformActionVector) == 0x550);
    static_assert(offsetof(GJBaseGameLayer, m_effectManager) == 0x868);

    void MoveDefer::beginTransform(bool visibleFrame) {
        m_inTransform = m_enabled && m_inStep && !m_visibleStep && m_layer->m_effectManager;
        m_xfActions.clear();
        m_xfCursor = 0;
        m_xfArmed = false;
        m_xfEntry = nullptr;
        m_xfVisibleFrame = visibleFrame;
        if (m_inTransform) m_xfActions = m_layer->m_effectManager->m_transformActionVector;
    }

    void MoveDefer::endTransform() {
        m_inTransform = false;
        m_xfArmed = false;
        m_xfEntry = nullptr;
    }

    CCArray* MoveDefer::onTransformOptimizedGroup(int id, CCArray* arr) {
        if (!m_inTransform) return arr;
        // One getOptimizedGroup(target) per action, in order; ignore any other caller.
        if (m_xfCursor >= m_xfActions.size() || !m_xfActions[m_xfCursor] || m_xfActions[m_xfCursor]->m_targetGroupID != id) return arr;
        m_xfArmed = false;
        m_xfEntry = nullptr;
        size_t i = m_xfCursor++;
        if (!arr) return arr;
        auto act = m_xfActions[i];
        if (!act || !m_layer->tryGetMainObject(act->m_centerGroupID)) return arr;
        m_xfArmed = true;
        m_xfObjRot = m_xfMx = m_xfMy = 0;
        auto& e = split(arr);
        if (e.deferred.empty()) return arr;
        m_xfEntry = &e;
        return e.kept;
    }

    CCArray* MoveDefer::onTransformGroup(CCArray* arr) {
        if (!m_inTransform || !m_xfArmed || !arr) return arr;
        // Static array non-empty: GD replaces the optimized array with getGroup(target).
        auto& e = split(arr);
        m_xfEntry = e.deferred.empty() ? nullptr : &e;
        return e.deferred.empty() ? arr : e.kept;
    }

    void MoveDefer::onPrepareTransform() {
        if (!m_inTransform || !m_xfArmed) return;
        m_xfArmed = false;
        auto e = m_xfEntry;
        m_xfEntry = nullptr;
        size_t i = m_xfCursor - 1;
        if (!e || i >= m_xfActions.size()) return;
        auto act = m_xfActions[i];
        auto center = m_layer->tryGetMainObject(act->m_centerGroupID);
        auto node810 = fld<CCNode*>(m_layer, 0x810);
        if (!center || !node810) return;
        CCAffineTransform m = node810->nodeToWorldTransform();
        CCPoint c = center->getUnmodifiedPosition();
        Op op{e, 0, 0};
        op.kind = OpTransform;
        op.a = m.a; op.b = m.b; op.c = m.c; op.d = m.d; op.tx = m.tx; op.ty = m.ty;
        op.cx = c.x; op.cy = c.y; op.mx = m_xfMx; op.my = m_xfMy; op.objRot = m_xfObjRot;
        op.finishRelated = fld<uint8_t>(act, 0x72);
        op.onlyMove = fld<uint8_t>(act, 0x120);
        op.setScale = op.finishRelated ? 1 : uint8_t(m_xfVisibleFrame || fld<uint8_t>(act, 0x200));
        op.counter = fld<int>(m_layer, 0x3b0);
        push(op);
        for (auto o : e->deferred) if (m_touchedSet.insert(o).second) m_touched.push_back(o);
        m_transformDeferred += e->deferred.size();
    }

    // GD's per-object block (0x9c09e0..0x9c0d40), same float/double steps and fused ops.
    void MoveDefer::applyTransform(Op const& op, GameObject* o) {
        double offX = fld<float>(o, 0x29c), offY = fld<float>(o, 0x2a0);
        double bx = o->m_positionX - offX, by = o->m_positionY - offY;
        fld<uint8_t>(o, 0x50b) = op.finishRelated;
        if (!fld<uint8_t>(o, 0x50a)) {
            if (fld<int>(o, 0x4dc) != op.counter) {
                fld<float>(o, 0x3e0) = fld<float>(o, 0x484);
                fld<float>(o, 0x3dc) = fld<float>(o, 0x480);
                fld<int>(o, 0x4dc) = op.counter;
                o->dirtifyObjectRect();
            }
            if (fld<int>(o, 0x4d4) != op.counter) {
                fld<float>(o, 0x4c8) = float(o->m_positionX);
                fld<float>(o, 0x4cc) = float(o->m_positionY);
                fld<int>(o, 0x4d4) = op.counter;
                o->dirtifyObjectRect();
            }
        }
        fld<uint8_t>(o, 0x348) = 1;
        fld<uint8_t>(o, 0x34a) = 1;
        auto node = fld<CCNode*>(m_layer, 0x818);
        node->setPosition(CCPoint(float(bx - double(op.cx)), float(by - double(op.cy))));
        node->setScaleX(fld<float>(o, 0x480) - fld<float>(o, 0x2bc));
        node->setScaleY(fld<float>(o, 0x484) - fld<float>(o, 0x2c0));
        float rx = (fld<float>(o, 0x3cc) + fld<float>(o, 0x2a4)) - fld<float>(o, 0x2a8);
        float ry = (fld<float>(o, 0x3d0) + fld<float>(o, 0x2ac)) - fld<float>(o, 0x2b0);
        node->setRotationX(rx);
        node->setRotationY(ry);
        CCAffineTransform t = node->nodeToParentTransform();
        CCAffineTransform M{op.a, op.b, op.c, op.d, op.tx, op.ty};
        CCAffineTransform r = CCAffineTransformConcat(t, M);
        double nx = (double(r.tx + op.mx) - bx) + o->m_positionX;
        double ny = (double(r.ty + op.my) - by) + o->m_positionY;
        if (nx > 1e7) nx = 1e7; else if (nx < -1e7) nx = -1e7;
        if (ny > 1e7) ny = 1e7; else if (ny < -1e7) ny = -1e7;
        o->m_positionX = nx;
        o->m_positionY = ny;
        if (op.onlyMove) {
            if (op.objRot != 0.f) o->fastRotateObject(op.objRot);
            return;
        }
        float sx = sqrtf(std::fmaf(r.a, r.a, r.b * r.b));
        float sy = sqrtf(std::fmaf(r.c, r.c, r.d * r.d));
        float angX = -float(std::fma(double(atan2f(r.d, r.c)), 57.29577951308232, -90.0));
        float angY = -float(double(atan2f(r.b, r.a)) * 57.29577951308232);
        fld<float>(o, 0x2a4) = float(double(fld<float>(o, 0x2a4)) + (double(angX) - double(rx)));
        fld<float>(o, 0x2ac) = float(double(fld<float>(o, 0x2ac)) + (double(angY) - double(ry)));
        o->setRRotation(0.f);
        if (o->m_objectType != GameObjectType::Decoration && !fld<uint8_t>(o, 0x2e8)) o->calculateOrientedBox();
        o->addToCustomScaleX((sx - fld<float>(o, 0x480)) + fld<float>(o, 0x2bc));
        o->addToCustomScaleY((sy - fld<float>(o, 0x484)) + fld<float>(o, 0x2c0));
        if (op.setScale) o->setRScale(1.f);
    }

    void MoveDefer::flush() {
        if (m_pending.empty()) return;
        m_flushes++;
        // Same per-object arithmetic as moveObjects, in the original order.
        for (auto const& op : m_pending) {
            if (op.kind == OpMove) {
                for (auto o : op.e->deferred) {
                    // moveObjects / processFollowActions: last position + stamp on the first move of a step.
                    if (!fld<uint8_t>(o, 0x50a) && fld<int>(o, 0x4d4) != op.counter) {
                        fld<float>(o, 0x4c8) = float(o->m_positionX);
                        fld<float>(o, 0x4cc) = float(o->m_positionY);
                        fld<int>(o, 0x4d4) = op.counter;
                        o->dirtifyObjectRect();
                    }
                    if (op.e->hasFar && o->m_objectType != GameObjectType::Decoration) m_farMoves++;
                    if (op.dx != 0.0 && !o->m_tempOffsetXRelated) o->m_positionX = o->m_positionX + op.dx;
                    if (op.dy != 0.0) o->m_positionY = o->m_positionY + op.dy;
                    m_movesApplied++;
                }
                continue;
            }
            if (op.kind == OpTransform) {
                for (auto o : op.e->deferred) { applyTransform(op, o); m_movesApplied++; }
                continue;
            }
            CCAffineTransform t{op.a, op.b, op.c, op.d, op.tx, op.ty};
            for (auto o : op.e->deferred) {
                if (op.kind == OpRotate) {
                    // Same arithmetic as processRotationActions' per-object loop. (GD also writes
                    // 0x50b there; only processFollowActions reads it, for followees, which are
                    // main objects and never deferred.)
                    if (!fld<uint8_t>(o, 0x50a) && fld<int>(o, 0x4d4) != op.counter) {
                        fld<float>(o, 0x4c8) = float(o->m_positionX);
                        fld<float>(o, 0x4cc) = float(o->m_positionY);
                        fld<int>(o, 0x4d4) = op.counter;
                        o->dirtifyObjectRect();
                    }
                    *reinterpret_cast<uint8_t*>(reinterpret_cast<uintptr_t>(o) + 0x348) = 1;
                    *reinterpret_cast<uint8_t*>(reinterpret_cast<uintptr_t>(o) + 0x34a) = 1;
                    double x = o->m_positionX, y = o->m_positionY;
                    CCPoint local(float((x - o->m_positionXOffset) - op.cx), float((y - o->m_positionYOffset) - op.cy));
                    CCPoint r = CCPointApplyAffineTransform(local, t);
                    o->m_positionX = x + (double(r.x + op.mx) - x) + o->m_positionXOffset;
                    o->m_positionY = y + (double(r.y + op.my) - y) + o->m_positionYOffset;
                }
                if (op.objRot != 0.f && *reinterpret_cast<uint8_t*>(reinterpret_cast<uintptr_t>(o) + 0x364)) {
                    o->m_rotationXOffset += op.objRot;
                    o->m_rotationYOffset += op.objRot;
                    o->addRotation(op.objRot);
                    if (fld<int>(o, 0x398) != 7) {
                        if (op.kind == OpSpin) { fld<uint8_t>(o, 0x360) = 1; fld<uint8_t>(o, 0x361) = 1; }
                        if (!fld<uint8_t>(o, 0x2e8)) o->calculateOrientedBox();
                    }
                }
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
        // Only defer inside a normal frame. Start-position loading (loadUpToPosition) runs
        // thousands of undrawn steps outside update(); deferring there would pile them up.
        if (!m_inUpdate) visible = true;
        m_inStep = true;
        m_visibleStep = visible;
        if (visible) {
            flush();
            m_epoch++;
            m_refSet = false;
            m_noFar = false;
            return;
        }
        if (m_refSet && !m_noFar && m_layer) {
            auto p1 = m_layer->m_player1;
            auto p2 = m_layer->m_player2;
            if ((p1 && std::fabs(double(p1->getPositionX()) - m_ref1) > kSlack) ||
                (p2 && std::fabs(double(p2->getPositionX()) - m_ref2) > kSlack))
                trip("a player moved too far within one frame");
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
            if (!watchedNow(o)) continue;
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
        m_epoch++;
        m_refSet = false;
        m_noFar = false;
    }

    std::string MoveDefer::strikes() const {
        std::string out;
        for (auto const& s : m_strikeLog) out += "\n  self-check excluded: " + s;
        return out;
    }

    std::string MoveDefer::summary(uint64_t frames) const {
        double n = frames ? double(frames) : 1.0;
        std::string state = !m_fallbackReason.empty() ? m_fallbackReason
            : (m_deferrableObjects == 0 && m_candObjects == 0 ? std::string("nothing to optimize (no eligible objects)")
            : (m_layer ? std::string("optimization ON") : std::string("off")));
        return fmt::format(
            "move triggers: {}\n  eligible decoration objects: {} of {} ({} groups excluded because other triggers use them)\n"
            "  {} scale, {} rotate and {} follow object updates deferred, {} object moves deferred and applied on drawn steps ({:.0f} per frame), {} flushes, {} of {} move calls used the fast path, "
            "{} self-check samples passed, {} objects excluded at runtime (touched by area/enter effects or caught by the self-check)",
            state, m_deferrableObjects, m_levelObjects, m_blockedGroupCount, m_transformDeferred, m_rotateDeferred, m_followDeferred, m_movesApplied, m_movesApplied / n, m_flushes,
            m_deferredCalls, m_calls, m_checks, m_excludedCount) + strikes()
            + fmt::format("\n  far-away solids, spikes and slopes: {} can be deferred while more than {:.0f} units from both players{}; {} of their moves deferred ({:.0f} per frame), {} frames stopped early{}",
                m_candObjects, kFar, m_farOffReason.empty() ? std::string() : " (off: " + m_farOffReason + ")", m_farMoves, m_farMoves / n, m_trips,
                m_tripLog.empty() ? std::string() : " (first: " + m_tripLog.front() + ")")
            + (m_blockerText.empty() ? std::string() : "\n  triggers whose groups stay on GD's normal path (they move or read every object in their groups), id x count: " + m_blockerText);
    }
}

using namespace axiom;

class $modify(AxiomMoveDeferLayer, GJBaseGameLayer) {
    void update(float dt) {
        bool on = MoveDefer::get().active(this);
        if (on) MoveDefer::get().setInUpdate(true);
        GJBaseGameLayer::update(dt);
        if (on) { MoveDefer::get().setInUpdate(false); MoveDefer::get().frameEnd(); }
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
    void processTransformActions(bool v) {
        bool on = MoveDefer::get().active(this);
        if (on) MoveDefer::get().beginTransform(v);
        GJBaseGameLayer::processTransformActions(v);
        if (on) { MoveDefer::get().endTransform(); MoveDefer::get().afterPass("scale/transform"); }
    }
    void prepareTransformParent(bool rotateNode) {
        GJBaseGameLayer::prepareTransformParent(rotateNode);
        if (rotateNode && MoveDefer::get().active(this)) MoveDefer::get().onPrepareTransform();
    }
    void processRotationActions() {
        bool on = MoveDefer::get().active(this);
        if (on) MoveDefer::get().beginRotate();
        GJBaseGameLayer::processRotationActions();
        if (on) { MoveDefer::get().endRotate(); MoveDefer::get().afterPass("rotate"); }
    }
    void claimRotationAction(int target, int center, float& rot, float& objRot, bool a, bool b) {
        GJBaseGameLayer::claimRotationAction(target, center, rot, objRot, a, b);
        if (MoveDefer::get().active(this)) MoveDefer::get().onClaimRotation(target, center, rot, objRot);
    }
    CCPoint claimMoveAction(int group, bool ignoreStatic) {
        CCPoint m = GJBaseGameLayer::claimMoveAction(group, ignoreStatic);
        if (MoveDefer::get().active(this)) MoveDefer::get().onClaimMove(group, m.x, m.y);
        return m;
    }
    CCArray* getOptimizedGroup(int id) {
        auto arr = GJBaseGameLayer::getOptimizedGroup(id);
        if (!MoveDefer::get().active(this)) return arr;
        return MoveDefer::get().onTransformOptimizedGroup(id, MoveDefer::get().onRotateGroup(arr));
    }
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
        if (!MoveDefer::get().active(this)) return arr;
        return MoveDefer::get().onTransformGroup(MoveDefer::get().onRotateGroup(MoveDefer::get().onFollowGroup(arr)));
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
        MoveDefer::get().reset();
        PlayLayer::resetLevel();
    }
    void loadFromCheckpoint(CheckpointObject* checkpoint) {
        MoveDefer::get().reset();
        PlayLayer::loadFromCheckpoint(checkpoint);
    }
};
