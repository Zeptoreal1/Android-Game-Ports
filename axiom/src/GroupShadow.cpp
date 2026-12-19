#include "GroupShadow.hpp"
#include "Config.hpp"
#include "Diagnostics.hpp"

#include <Geode/Geode.hpp>
#include <Geode/binding/CCMoveCNode.hpp>
#include <Geode/binding/GJEffectManager.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>
#include <algorithm>
#include <cmath>
#include <map>

using namespace geode::prelude;

namespace axiom {
    GroupShadow& GroupShadow::get() {
        static GroupShadow g;
        return g;
    }

    static bool arrayContains(CCArray* arr, GameObject* obj) {
        if (!arr) return false;
        for (auto o : CCArrayExt<GameObject*>(arr)) {
            if (o == obj) return true;
        }
        return false;
    }

    void GroupShadow::beginLevel(GJBaseGameLayer* layer) {
        endLevel();
        if (!layer || !layer->m_objects) return;
        m_layer = layer;
        std::map<std::vector<int>, uint32_t> comboIds;
        for (auto obj : CCArrayExt<GameObject*>(layer->m_objects)) {
            if (!obj) continue;
            m_stats.objects++;
            if (!obj->m_groups || obj->m_groupCount <= 0) continue;
            std::vector<int> groups;
            for (int i = 0; i < obj->m_groupCount && i < 10; i++) {
                int g = obj->m_groups->at(i);
                if (g > 0) groups.push_back(g);
            }
            if (groups.empty()) continue;
            std::sort(groups.begin(), groups.end());
            groups.erase(std::unique(groups.begin(), groups.end()), groups.end());
            auto [it, inserted] = comboIds.try_emplace(groups, uint32_t(m_comboGroups.size()));
            if (inserted) m_comboGroups.push_back(groups);
            m_objs.push_back({obj, it->second, obj->m_positionX, obj->m_positionY});
            for (int g : groups) m_delta.try_emplace(g);
        }
        m_stats.groupedObjects = uint32_t(m_objs.size());
        m_stats.combos = uint32_t(m_comboGroups.size());
        m_stats.groups = uint32_t(m_delta.size());
        log::info("Axiom: group shadow: {} objects, {} grouped, {} groups, {} group combinations",
            m_stats.objects, m_stats.groupedObjects, m_stats.groups, m_stats.combos);
    }

    void GroupShadow::endLevel() {
        if (m_layer && m_stats.checks) {
            Diagnostics::get().line(summary());
            log::info("{}", summary());
        }
        m_layer = nullptr;
        m_objs.clear();
        m_comboGroups.clear();
        m_delta.clear();
        m_stats = {};
        m_cursor = 0;
        m_loggedMismatches = 0;
    }

    void GroupShadow::rebaseline() {
        if (!m_layer) return;
        for (auto& o : m_objs) {
            o.startX = o.obj->m_positionX;
            o.startY = o.obj->m_positionY;
        }
        for (auto& [g, d] : m_delta) d = {};
    }

    void GroupShadow::afterMoveActions(GJBaseGameLayer* layer) {
        if (layer != m_layer || !layer->m_effectManager) return;
        // Same walk and the same conditions as GJBaseGameLayer::processMoveActions (2.2091).
        for (auto node : layer->m_effectManager->m_moveActionVector) {
            if (!node || node->m_unk0d0) continue;
            m_stats.moveNodes++;
            int group = node->getTag();
            auto it = m_delta.find(group);
            if (it == m_delta.end()) continue;
            bool force = node->m_unk078;
            if (layer->getStaticGroup(group) && (node->m_moveX != 0.0 || node->m_moveY != 0.0 || force)) {
                it->second.sx += node->m_moveX;
                it->second.sy += node->m_moveY;
            }
            if (layer->getOptimizedGroup(group) &&
                (node->m_optimizedMoveX != 0.0 || node->m_optimizedMoveY != 0.0 || force)) {
                it->second.ox += node->m_optimizedMoveX;
                it->second.oy += node->m_optimizedMoveY;
            }
        }
    }

    void GroupShadow::tick(int64_t now) {
        if (!m_layer || m_objs.empty()) return;
        if (now - m_lastCheck < 1'000'000'000LL) return;
        m_lastCheck = now;
        constexpr uint32_t kSample = 64;
        for (uint32_t k = 0; k < kSample && k < m_objs.size(); k++) {
            auto& o = m_objs[m_cursor++ % m_objs.size()];
            double px = o.startX, py = o.startY;
            for (int g : m_comboGroups[o.combo]) {
                auto const& d = m_delta[g];
                if (d.sx != 0 || d.sy != 0) {
                    if (arrayContains(m_layer->getStaticGroup(g), o.obj)) { px += d.sx; py += d.sy; }
                }
                if (d.ox != 0 || d.oy != 0) {
                    if (arrayContains(m_layer->getOptimizedGroup(g), o.obj)) { px += d.ox; py += d.oy; }
                }
            }
            double ax = o.obj->m_positionX, ay = o.obj->m_positionY;
            m_stats.checks++;
            // GD adds the same doubles in a different order (per group, every step), so allow
            // rounding drift; anything larger is a different trigger moving the object.
            if (std::fabs(ax - px) <= 1e-3 && std::fabs(ay - py) <= 1e-3) {
                m_stats.matches++;
                continue;
            }
            m_stats.mismatches++;
            if (m_loggedMismatches < 20 && Config::get().logging) {
                m_loggedMismatches++;
                std::string groups;
                for (int g : m_comboGroups[o.combo]) groups += fmt::format("{} ", g);
                Diagnostics::get().line(fmt::format(
                    "group shadow: object id {} (type {}) at ({:.2f}, {:.2f}), move-only prediction ({:.2f}, {:.2f}), groups {}",
                    o.obj->m_objectID, int(o.obj->m_objectType), ax, ay, px, py, groups));
            }
            // Re-anchor so one non-move transform is counted once, not every second.
            o.startX += ax - px;
            o.startY += ay - py;
        }
    }

    std::string GroupShadow::summary() const {
        double pct = m_stats.checks ? 100.0 * double(m_stats.matches) / double(m_stats.checks) : 0.0;
        return fmt::format(
            "group shadow summary: {} objects, {} grouped, {} groups, {} combinations ({:.1f} objects per combination), "
            "{} move nodes, {} checks, {:.1f}% explained by move triggers alone",
            m_stats.objects, m_stats.groupedObjects, m_stats.groups, m_stats.combos,
            m_stats.combos ? double(m_stats.groupedObjects) / m_stats.combos : 0.0,
            m_stats.moveNodes, m_stats.checks, pct);
    }
}

using namespace axiom;

class $modify(AxiomShadowLayer, GJBaseGameLayer) {
    void processMoveActions() {
        GJBaseGameLayer::processMoveActions();
        if (GroupShadow::get().active()) GroupShadow::get().afterMoveActions(this);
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
