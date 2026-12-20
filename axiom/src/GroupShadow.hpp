#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

class GJBaseGameLayer;
class GameObject;

namespace axiom {
    // Foundation of the GPU renderer's group transforms, running in shadow mode.
    // Nothing here changes game state.
    //
    // At level start every grouped object gets a group-combination id (objects with the same
    // set of groups share one; the renderer will keep one transform per combination).
    //
    // Parity check: a batch of 64 sampled objects is followed for one second, then the next
    // batch. Each of GD's per-step position passes (processMoveActionsStep in 2.2091 calls
    // dynamic, transform, rotation, dynamic, move, player follow, advanced follow, follow,
    // area, in that order) is wrapped: sample positions are snapshotted before the pass and
    // compared after it, so every position change is attributed to the trigger family that
    // made it. For the families Axiom models (move, rotate) the new position is also predicted
    // from GD's own action data with GD's own arithmetic, and the prediction is compared with
    // GD's result. A family counts as reproducible only if its predictions match exactly,
    // which is the bar for moving that family to the GPU path later.
    class GroupShadow {
    public:
        enum Family : uint8_t {
            DynamicPre, Transform, Rotate, DynamicPost, Move, PlayerFollow, AdvancedFollow,
            Follow, Area, Outside, kFamilies
        };
        static char const* familyName(Family f);

        static GroupShadow& get();
        void beginLevel(GJBaseGameLayer* layer);  // main thread, after setup
        void endLevel();
        void rebaseline();                         // after reset / checkpoint load
        bool active() const { return m_layer != nullptr; }
        bool tracking(GJBaseGameLayer* layer) const { return layer == m_layer && !m_samples.empty(); }

        // Pass wrappers, main thread only.
        void beforePass(Family f);
        void afterPass(Family f);
        void stepBegin();
        void stepEnd();
        void predictMoves();                            // inside the Move pass, after GD's walk
        void predictFollow();                           // inside the Follow pass, after GD's walk
        void onClaimRotation(int target, int center, float rot, float objRot);
        void onClaimMove(int group, float mx, float my); // inside the Rotate pass
        void tick(int64_t nowNs);                        // once per frame: rotates sample batches

        struct FamilyStats {
            uint64_t moved = 0;      // sample position changes made by this pass
            uint64_t predicted = 0;  // of those, predicted by Axiom's model
            uint64_t exact = 0;      // prediction bit-identical
            uint64_t close = 0;      // within 1e-3 units (float rounding)
            uint64_t wrong = 0;      // off by more
            uint64_t unpredicted = 0;// moved but the model expected no change
        };
        std::string summary() const;

    private:
        GroupShadow() = default;
        struct Sample {
            GameObject* obj = nullptr;
            double snapX = 0, snapY = 0;   // before the current pass
            double predX = 0, predY = 0;   // model's expectation for the current pass
            bool hasPred = false;
        };
        struct Membership { std::vector<uint16_t> stat, opt, full; };

        void pickBatch();
        void report(Family f, Sample const& s, double ax, double ay, char const* what);

        GJBaseGameLayer* m_layer = nullptr;
        std::vector<GameObject*> m_grouped;
        uint32_t m_objects = 0, m_combos = 0, m_groups = 0;
        uint32_t m_cursor = 0;
        int64_t m_batchStart = 0;
        std::vector<Sample> m_samples;
        std::unordered_map<int, Membership> m_member;  // group -> sample indices per array
        std::array<FamilyStats, kFamilies> m_stats{};
        bool m_inRotate = false;
        struct PendingRot { int target, center; float rot; bool valid = false; } m_pending;
        uint32_t m_logged = 0;
        uint64_t m_batches = 0;
        int64_t m_pickMaxNs = 0, m_pickTotalNs = 0;
    };
}
