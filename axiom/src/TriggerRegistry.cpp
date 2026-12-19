#include "TriggerRegistry.hpp"
#include "Diagnostics.hpp"
#include "WorkerPool.hpp"

#include <Geode/binding/GameObject.hpp>
#include <Geode/binding/ObjectToolbox.hpp>
#include <Geode/cocos/cocoa/CCArray.h>
#include <Geode/loader/Log.hpp>
#include <Geode/utils/cocos.hpp>
#include <algorithm>
#include <fmt/format.h>
#include <fstream>
#include <unordered_map>
#include <vector>

using namespace geode::prelude;

namespace axiom {
    TriggerRegistry& TriggerRegistry::get() {
        static auto* r = new TriggerRegistry();
        return *r;
    }

    size_t TriggerRegistry::size() {
        std::lock_guard lock(m_mutex);
        return m_entries.size();
    }

    void TriggerRegistry::buildFromGame() {
        if (m_built) return;
        m_built = true;
        auto toolbox = ObjectToolbox::sharedState();
        if (!toolbox) {
            log::warn("Axiom: ObjectToolbox unavailable, trigger registry will only use observed objects");
            return;
        }
        size_t count = 0;
        {
            // save() takes m_mutex itself, so the lock must end before it is called.
            std::lock_guard lock(m_mutex);
            m_totalKeys = int(toolbox->m_allKeys.size());
            for (auto const& [id, frame] : toolbox->m_allKeys) {
                if (frame.rfind("edit_e", 0) == 0) {
                    auto& e = m_entries[id];
                    e.frame = frame;
                    e.fromToolbox = true;
                }
            }
            m_dirty = true;
            count = m_entries.size();
        }
        log::info("Axiom: trigger registry: {} trigger IDs among {} object IDs in this game build",
            count, m_totalKeys);
        save();
    }

    TriggerRegistry::Census TriggerRegistry::census(CCArray* objects) {
        Census out;
        if (!objects) return out;
        std::unordered_map<int, int> counts;
        for (auto obj : CCArrayExt<GameObject*>(objects)) {
            if (obj && obj->m_isTrigger) {
                counts[obj->m_objectID]++;
                out.triggers++;
            }
        }
        std::vector<std::pair<int, int>> sorted(counts.begin(), counts.end());
        std::sort(sorted.begin(), sorted.end(), [](auto& a, auto& b) { return a.second > b.second; });
        {
            std::lock_guard lock(m_mutex);
            for (auto const& [id, count] : sorted) {
                auto& e = m_entries[id];
                if (!e.observed) { e.observed = true; m_dirty = true; }
                out.text += fmt::format("  {} {} x{}\n", id, e.frame.empty() ? "(no trigger sprite)" : e.frame, count);
            }
        }
        if (sorted.empty()) out.text = "  none\n";
        save(); // checks m_dirty under the lock
        return out;
    }

    void TriggerRegistry::save() {
        std::string json;
        {
            std::lock_guard lock(m_mutex);
            if (!m_dirty) return;
            m_dirty = false;
            json = fmt::format("{{\n  \"game\": \"2.2091\",\n  \"objectIdsInGame\": {},\n  \"triggers\": [\n", m_totalKeys);
            bool first = true;
            for (auto const& [id, e] : m_entries) {
                json += fmt::format("{}    {{\"id\": {}, \"frame\": \"{}\", \"fromToolbox\": {}, \"seenInLevel\": {}}}",
                    first ? "" : ",\n", id, e.frame, e.fromToolbox, e.observed);
                first = false;
            }
            json += "\n  ]\n}\n";
        }
        auto dir = Diagnostics::get().saveDir();
        if (dir.empty()) return;
        WorkerPool::get().submit([dir, json = std::move(json)] {
            std::ofstream out(dir + "/trigger-registry.json");
            out << json;
        });
    }
}
