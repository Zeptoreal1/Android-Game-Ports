#include "GroupShadow.hpp"
#include "Config.hpp"
#include "Diagnostics.hpp"
#include "MoveDefer.hpp"

#include <Geode/Geode.hpp>
#include <Geode/binding/CCMoveCNode.hpp>
#include <Geode/binding/GJEffectManager.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <map>
#include <unordered_set>

using namespace geode::prelude;

namespace axiom {
    namespace {
        constexpr uint32_t kBatch = 64;
        constexpr int64_t kBatchNs = 2'000'000'000LL;

        // CCNode used only to build the same affine transform GD's rotation helper node
        // builds (position = centre, rotation = angle, scale 1, skew 0, zero anchor), so the
        // float maths is GD's own cocos code rather than a re-derivation.
        CCNode* rotationHelper() {
            static CCNode* node = [] {
                auto n = CCNode::create();
                n->retain();
                return n;
            }();
            return node;
        }
    }

    char const* GroupShadow::familyName(Family f) {
        switch (f) {
            case DynamicPre: return "dynamic (pre)";
            case Transform: return "transform/scale";
            case Rotate: return "rotate";
            case DynamicPost: return "dynamic (post)";
            case Move: return "move";
            case PlayerFollow: return "follow player Y";
            case AdvancedFollow: return "advanced follow";
            case Follow: return "follow";
            case Area: return "area";
            case Outside: return "outside the move step (spawn/keyframe/teleport/reset...)";
            default: return "?";
        }
    }

    GroupShadow& GroupShadow::get() {
        static GroupShadow g;
        return g;
    }

    void GroupShadow::beginLevel(GJBaseGameLayer* layer) {
        endLevel();
        if (!layer || !layer->m_objects) return;
        m_layer = layer;
        std::map<std::vector<int>, uint32_t> comboIds;
        std::unordered_set<int> groupSet;
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (!obj) continue;
            m_objects++;
            if (!obj->m_groups || obj->m_groupCount <= 0) continue;
            std::vector<int> groups;
            for (int i = 0; i < obj->m_groupCount && i < 10; i++) {
                int g = obj->m_groups->at(i);
                if (g > 0) groups.push_back(g);
            }
            if (groups.empty()) continue;
            std::sort(groups.begin(), groups.end());
            groups.erase(std::unique(groups.begin(), groups.end()), groups.end());
            comboIds.try_emplace(groups, uint32_t(comboIds.size()));
            groupSet.insert(groups.begin(), groups.end());
            m_grouped.push_back(obj);
        }
        m_combos = uint32_t(comboIds.size());
        m_groups = uint32_t(groupSet.size());
        log::info("Axiom: group shadow: {} objects, {} grouped, {} groups, {} group combinations",
            m_objects, m_grouped.size(), m_groups, m_combos);
    }

    void GroupShadow::endLevel() {
        if (m_layer && m_batches) {
            auto s = summary();
            Diagnostics::get().line(s);
            log::info("{}", s);
        }
        m_layer = nullptr;
        m_grouped.clear();
        m_samples.clear();
        m_member.clear();
        m_stats = {};
        m_objects = m_combos = m_groups = 0;
        m_cursor = 0;
        m_batchStart = 0;
        m_inRotate = false;
        m_pending = {};
        m_logged = 0;
        m_batches = 0;
        m_pickMaxNs = m_pickTotalNs = 0;
    }

    void GroupShadow::rebaseline() {
        // Reset/checkpoint moves everything back; start a fresh batch from the new positions.
        m_samples.clear();
        m_member.clear();
        m_batchStart = 0;
    }

    void GroupShadow::pickBatch() {
        m_samples.clear();
        m_member.clear();
        if (m_grouped.empty()) return;
        std::unordered_map<GameObject*, uint16_t> index;
        for (uint32_t k = 0; k < kBatch && k < m_grouped.size(); k++) {
            auto obj = m_grouped[m_cursor++ % m_grouped.size()];
            if (index.count(obj)) break;
            // Objects on Axiom's deferred move path are checked by MoveDefer's own self-check.
            if (MoveDefer::get().defersObject(obj)) continue;
            index[obj] = uint16_t(m_samples.size());
            Sample s;
            s.obj = obj;
            s.snapX = obj->m_positionX;
            s.snapY = obj->m_positionY;
            m_samples.push_back(s);
        }
        // Membership exactly as GD sees it: the static, optimized and full group arrays.
        auto collect = [&](CCArray* arr, std::vector<uint16_t>& out) {
            if (!arr) return;
            for (auto o : CCArrayExt<GameObject*>(arr)) {
                auto it = index.find(o);
                if (it != index.end()) out.push_back(it->second);
            }
        };
        for (auto& s : m_samples) {
            for (int i = 0; i < s.obj->m_groupCount && i < 10; i++) {
                int g = s.obj->m_groups->at(i);
                if (g <= 0 || m_member.count(g)) continue;
                auto& m = m_member[g];
                collect(m_layer->getStaticGroup(g), m.stat);
                collect(m_layer->getOptimizedGroup(g), m.opt);
                collect(m_layer->getGroup(g), m.full);
            }
        }
        m_batches++;
    }

    void GroupShadow::tick(int64_t now) {
        if (!m_layer) return;
        if (m_samples.empty() || now - m_batchStart >= kBatchNs) {
            m_batchStart = now;
            auto t0 = std::chrono::steady_clock::now();
            pickBatch();
            int64_t dt = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t0).count();
            m_pickTotalNs += dt;
            m_pickMaxNs = std::max(m_pickMaxNs, dt);
        }
    }

    void GroupShadow::stepBegin() {
        if (m_samples.empty()) return;
        // Anything that moved a sample since the end of the last step happened outside GD's
        // per-step position passes.
        beforePass(Outside);  // snapshot is the previous stepEnd's; compare first
    }

    void GroupShadow::stepEnd() {
        for (auto& s : m_samples) {
            s.snapX = s.obj->m_positionX;
            s.snapY = s.obj->m_positionY;
        }
    }

    void GroupShadow::beforePass(Family f) {
        if (f == Outside) {
            afterPass(Outside);
            return;
        }
        for (auto& s : m_samples) {
            s.snapX = s.obj->m_positionX;
            s.snapY = s.obj->m_positionY;
            s.hasPred = false;
        }
        if (f == Rotate) {
            m_inRotate = true;
            m_pending = {};
        }
    }

    void GroupShadow::afterPass(Family f) {
        if (f == Rotate) {
            m_inRotate = false;
            m_pending = {};
        }
        auto& st = m_stats[f];
        bool modelled = f == Move || f == Rotate || f == Follow;
        for (auto& s : m_samples) {
            double ax = s.obj->m_positionX, ay = s.obj->m_positionY;
            bool moved = ax != s.snapX || ay != s.snapY;
            if (modelled && s.hasPred) {
                if (moved) st.moved++;
                st.predicted++;
                double ex = std::fabs(ax - s.predX), ey = std::fabs(ay - s.predY);
                if (ex == 0 && ey == 0) st.exact++;
                else if (ex <= 1e-3 && ey <= 1e-3) st.close++;
                else {
                    st.wrong++;
                    report(f, s, ax, ay, "prediction wrong");
                }
            } else if (moved) {
                st.moved++;
                if (modelled) {
                    st.unpredicted++;
                    report(f, s, ax, ay, "moved without a prediction");
                }
            }
            s.hasPred = false;
        }
    }

    void GroupShadow::report(Family f, Sample const& s, double ax, double ay, char const* what) {
        if (m_logged >= 30 || !Config::get().logging) return;
        m_logged++;
        std::string groups;
        for (int i = 0; i < s.obj->m_groupCount && i < 10; i++) groups += fmt::format("{} ", s.obj->m_groups->at(i));
        Diagnostics::get().line(fmt::format(
            "group shadow: {} ({}): object id {} type {} was ({:.4f}, {:.4f}) now ({:.4f}, {:.4f}) predicted ({:.4f}, {:.4f}) groups {}",
            familyName(f), what, s.obj->m_objectID, int(s.obj->m_objectType), s.snapX, s.snapY, ax, ay,
            s.hasPred ? s.predX : s.snapX, s.hasPred ? s.predY : s.snapY, groups));
    }

    void GroupShadow::predictMoves() {
        if (!m_layer->m_effectManager) return;
        // Same walk, order and conditions as GJBaseGameLayer::processMoveActions and
        // moveObjects (2.2091): per node, static array first, then optimized; x is skipped
        // for objects with m_tempOffsetXRelated; zero components are not added.
        auto apply = [&](std::vector<uint16_t> const& idx, double dx, double dy) {
            for (auto i : idx) {
                auto& s = m_samples[i];
                if (!s.hasPred) { s.predX = s.snapX; s.predY = s.snapY; s.hasPred = true; }
                if (dx != 0.0 && !s.obj->m_tempOffsetXRelated) s.predX += dx;
                if (dy != 0.0) s.predY += dy;
            }
        };
        for (auto node : m_layer->m_effectManager->m_moveActionVector) {
            if (!node || node->m_unk0d0) continue;
            int group = node->getTag();
            auto it = m_member.find(group);
            if (it == m_member.end()) continue;
            bool force = node->m_unk078;
            if (m_layer->getStaticGroup(group) && (node->m_moveX != 0.0 || node->m_moveY != 0.0 || force))
                apply(it->second.stat, node->m_moveX, node->m_moveY);
            if (m_layer->getOptimizedGroup(group) &&
                (node->m_optimizedMoveX != 0.0 || node->m_optimizedMoveY != 0.0 || force))
                apply(it->second.opt, node->m_optimizedMoveX, node->m_optimizedMoveY);
        }
    }

    void GroupShadow::predictFollow() {
        if (!m_layer->m_effectManager) return;
        // GJBaseGameLayer::processFollowActions (2.2091): for each follow node whose followee
        // (m_centerGroupID's main object) exists, GD stores the followee's per-frame delta
        // times the mods in m_moveX/m_moveY and adds it to every object of getGroup(tag):
        // y if non-zero, x if non-zero and the object is not m_tempOffsetXRelated.
        for (auto node : m_layer->m_effectManager->m_followActionVector) {
            if (!node) continue;
            auto it = m_member.find(node->getTag());
            if (it == m_member.end() || it->second.full.empty()) continue;
            if (!m_layer->tryGetMainObject(node->m_centerGroupID)) continue;
            double dx = node->m_moveX, dy = node->m_moveY;
            for (auto i : it->second.full) {
                auto& s = m_samples[i];
                if (!s.hasPred) { s.predX = s.snapX; s.predY = s.snapY; s.hasPred = true; }
                if (dy != 0.0) s.predY += dy;
                if (dx != 0.0 && !s.obj->m_tempOffsetXRelated) s.predX += dx;
            }
        }
    }

    void GroupShadow::onClaimRotation(int target, int center, float rot, float) {
        if (!m_inRotate) return;
        m_pending = {target, center, rot, true};
        // Without a centre object GD only spins the objects in place; positions are unchanged,
        // which the pass comparison already checks (no prediction = must not move).
    }

    void GroupShadow::onClaimMove(int group, float mx, float my) {
        if (!m_inRotate || !m_pending.valid) return;
        if (group != m_pending.target && m_logged < 30 && Config::get().logging) {
            m_logged++;
            Diagnostics::get().line(fmt::format("group shadow: rotate claimed the move of group {} for target {} centre {}", group, m_pending.target, m_pending.center));
        }
        auto pend = m_pending;
        m_pending.valid = false;
        auto it = m_member.find(pend.target);
        if (it == m_member.end()) return;
        auto center = m_layer->tryGetMainObject(pend.center);
        if (!center) return;
        // processRotationActions (2.2091): static array non-empty -> full group, else optimized.
        auto stat = m_layer->getStaticGroup(pend.target);
        bool useFull = stat && stat->count() != 0;
        auto const& idx = useFull ? it->second.full : it->second.opt;
        if (idx.empty()) return;
        CCPoint c = center->getUnmodifiedPosition();
        auto node = rotationHelper();
        node->setPosition(c);
        node->setScaleX(1.f);
        node->setScaleY(1.f);
        node->setSkewX(0.f);
        node->setSkewY(0.f);
        node->setRotation(pend.rot);
        CCAffineTransform t = node->nodeToParentTransform();
        for (auto i : idx) {
            auto& s = m_samples[i];
            GameObject* o = s.obj;
            // Live position: an earlier action in this pass may already have moved it.
            double x = o->m_positionX, y = o->m_positionY;
            CCPoint local(float((x - o->m_positionXOffset) - c.x), float((y - o->m_positionYOffset) - c.y));
            CCPoint r = CCPointApplyAffineTransform(local, t);
            s.predX = x + (double(r.x + mx) - x) + o->m_positionXOffset;
            s.predY = y + (double(r.y + my) - y) + o->m_positionYOffset;
            s.hasPred = true;
        }
    }

    std::string GroupShadow::summary() const {
        std::string out = fmt::format(
            "group shadow summary: {} objects, {} grouped, {} groups, {} combinations ({:.1f} objects per combination), {} sample batches (batch setup avg {:.3f} ms, max {:.3f} ms)",
            m_objects, m_grouped.size(), m_groups, m_combos,
            m_combos ? double(m_grouped.size()) / m_combos : 0.0, m_batches,
            m_batches ? m_pickTotalNs / double(m_batches) / 1e6 : 0.0, m_pickMaxNs / 1e6);
        for (int f = 0; f < kFamilies; f++) {
            auto const& s = m_stats[f];
            if (!s.moved && !s.predicted) continue;
            out += fmt::format("\n  {}: {} sample moves", familyName(Family(f)), s.moved);
            if (f == Move || f == Rotate || f == Follow) {
                out += fmt::format(", {} predicted: {} exact, {} within 0.001, {} wrong, {} unpredicted moves",
                    s.predicted, s.exact, s.close, s.wrong, s.unpredicted);
            } else {
                out += " (not modelled yet)";
            }
        }
        return out;
    }
}

using namespace axiom;

namespace {
    struct PassGuard {
        GroupShadow::Family f;
        bool on;
        PassGuard(GJBaseGameLayer* l, GroupShadow::Family fam) : f(fam), on(GroupShadow::get().tracking(l)) {
            if (on) GroupShadow::get().beforePass(f);
        }
        ~PassGuard() {
            if (on) GroupShadow::get().afterPass(f);
        }
    };
}

class $modify(AxiomShadowLayer, GJBaseGameLayer) {
    void processMoveActionsStep(float dt, bool visible) {
        bool on = GroupShadow::get().tracking(this);
        if (on) GroupShadow::get().stepBegin();
        GJBaseGameLayer::processMoveActionsStep(dt, visible);
        if (on) GroupShadow::get().stepEnd();
    }
    void processDynamicObjectActions(int type, float dt) {
        PassGuard g(this, type == 1 ? GroupShadow::DynamicPre : GroupShadow::DynamicPost);
        GJBaseGameLayer::processDynamicObjectActions(type, dt);
    }
    void processTransformActions(bool visible) {
        PassGuard g(this, GroupShadow::Transform);
        GJBaseGameLayer::processTransformActions(visible);
    }
    void processRotationActions() {
        PassGuard g(this, GroupShadow::Rotate);
        GJBaseGameLayer::processRotationActions();
    }
    void processMoveActions() {
        PassGuard g(this, GroupShadow::Move);
        GJBaseGameLayer::processMoveActions();
        if (g.on) GroupShadow::get().predictMoves();
    }
    void processPlayerFollowActions(float dt) {
        PassGuard g(this, GroupShadow::PlayerFollow);
        GJBaseGameLayer::processPlayerFollowActions(dt);
    }
    void processAdvancedFollowActions(float dt) {
        PassGuard g(this, GroupShadow::AdvancedFollow);
        GJBaseGameLayer::processAdvancedFollowActions(dt);
    }
    void processFollowActions() {
        PassGuard g(this, GroupShadow::Follow);
        GJBaseGameLayer::processFollowActions();
        if (g.on) GroupShadow::get().predictFollow();
    }
    void processAreaActions(float dt, bool visible) {
        PassGuard g(this, GroupShadow::Area);
        GJBaseGameLayer::processAreaActions(dt, visible);
    }
    void claimRotationAction(int target, int center, float& rot, float& objRot, bool ignoreStatic, bool unused) {
        GJBaseGameLayer::claimRotationAction(target, center, rot, objRot, ignoreStatic, unused);
        if (GroupShadow::get().tracking(this)) GroupShadow::get().onClaimRotation(target, center, rot, objRot);
    }
    CCPoint claimMoveAction(int group, bool ignoreStatic) {
        CCPoint m = GJBaseGameLayer::claimMoveAction(group, ignoreStatic);
        if (GroupShadow::get().tracking(this)) GroupShadow::get().onClaimMove(group, m.x, m.y);
        return m;
    }
};

class $modify(AxiomShadowPlayLayer, PlayLayer) {
    void resetLevel() {
        PlayLayer::resetLevel();
        GroupShadow::get().rebaseline();
    }
    void loadFromCheckpoint(CheckpointObject* checkpoint) {
        PlayLayer::loadFromCheckpoint(checkpoint);
        GroupShadow::get().rebaseline();
    }
};
