#pragma once
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

class GJBaseGameLayer;
class GameObject;

namespace axiom {
    // Foundation of the GPU renderer's group transforms, running in shadow mode.
    //
    // At level start every grouped object gets a group-combination id (objects with the
    // same set of groups share one). Each step, after GD's own processMoveActions, the move
    // deltas GD applied are read back from GJEffectManager's move nodes and accumulated per
    // group (static and optimized arrays separately, exactly as GD applies them). A worker
    // never touches game objects: the parity check runs on the main thread, on a small sample
    // of objects once a second, predicting each object's position from its start position
    // and its groups' accumulated deltas and comparing with GD's real position.
    //
    // A mismatch means something other than a move trigger moved that object (rotate, follow,
    // area, keyframe, teleport...). Those are counted per level so the log shows how much of
    // the level the move-only path already explains, which decides what the renderer must
    // cover first. Nothing here changes game state.
    class GroupShadow {
    public:
        static GroupShadow& get();
        void beginLevel(GJBaseGameLayer* layer);  // main thread, after setup
        void endLevel();
        void rebaseline();                         // after reset / checkpoint load
        void afterMoveActions(GJBaseGameLayer* layer);
        void tick(int64_t nowNs);                  // main thread, once per frame
        bool active() const { return m_layer != nullptr; }

        struct Stats {
            uint32_t objects = 0, groupedObjects = 0, combos = 0, groups = 0;
            uint64_t moveNodes = 0, checks = 0, matches = 0, mismatches = 0;
        };
        Stats const& stats() const { return m_stats; }
        std::string summary() const;

    private:
        GroupShadow() = default;
        struct Obj {
            GameObject* obj;
            uint32_t combo;
            double startX, startY;
        };
        struct Delta { double sx = 0, sy = 0, ox = 0, oy = 0; };

        GJBaseGameLayer* m_layer = nullptr;
        std::vector<Obj> m_objs;
        std::vector<std::vector<int>> m_comboGroups;  // combo id -> sorted groups
        std::unordered_map<int, Delta> m_delta;        // group id -> accumulated deltas
        Stats m_stats;
        int64_t m_lastCheck = 0;
        uint32_t m_cursor = 0;
        uint32_t m_loggedMismatches = 0;
    };
}
