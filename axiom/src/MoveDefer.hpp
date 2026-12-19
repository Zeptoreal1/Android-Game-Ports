#pragma once
#include <cstdint>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace cocos2d { class CCArray; }
class GJBaseGameLayer;
class GroupCommandObject2;
class GameObject;

namespace axiom {
    // Move trigger optimization, GD 2.2091.
    //
    // GD runs several physics steps per drawn frame and every move trigger moves its whole
    // group on every step (GJBaseGameLayer::moveObjects: x += dx, y += dy, dirty flags,
    // section update per object). For decoration objects that nothing reads between steps,
    // Axiom takes them out of moveObjects on undrawn steps and records each (dx, dy) in
    // order. At the start of the drawn step the recorded moves are added to those objects in
    // the same order with the same rules (x skipped for m_tempOffsetXRelated, zero components
    // not added), so the double positions are bit-identical to vanilla, then their dirty
    // flags and section are updated once.
    //
    // An object is deferred only if it is decoration, is not the main object of any of its
    // groups (so it is never a centre, follow target or camera target), and none of its
    // groups is targeted by a trigger that moves, rotates, scales or reads objects other than
    // move (rotate, follow, scale, area, keyframe, camera, shader, gradient, particles...).
    //
    // Self-check: sampled deferred objects must not move at all during undrawn steps. If one
    // does, something Axiom doesn't know about moved it; Axiom applies everything pending at
    // once and goes back to vanilla for the rest of the level, and says so in the log.
    class MoveDefer {
    public:
        static MoveDefer& get();
        void beginLevel(GJBaseGameLayer* layer, bool enabled);
        void endLevel();
        bool active(GJBaseGameLayer* l) const { return l == m_layer && m_enabled; }

        void stepBegin(bool visible);
        void stepEnd();
        void frameEnd();          // after GJBaseGameLayer::update
        void discard();
        void reset();
        void setInUpdate(bool v) { m_inUpdate = v; }           // level reset / checkpoint: pending moves are void

        // Inside moveObjects: returns the array GD should move now.
        cocos2d::CCArray* onMove(cocos2d::CCArray* arr, double dx, double dy);
        // Follow pass: getGroup() during it returns the kept part; deltas recorded after.
        void beginRotate();
        void endRotate();
        void onClaimRotation(int target, int center, float rot, float objRot);
        void onClaimMove(int group, float mx, float my);
        cocos2d::CCArray* onRotateGroup(cocos2d::CCArray* arr);
        // Scale/transform pass (processTransformActions): same idea, GD's per-object block
        // replayed exactly on the drawn step with the helper matrix captured at record time.
        void beginTransform(bool visibleFrame);
        void endTransform();
        cocos2d::CCArray* onTransformOptimizedGroup(int id, cocos2d::CCArray* arr);
        cocos2d::CCArray* onTransformGroup(cocos2d::CCArray* arr);
        void onPrepareTransform();
        void beginFollow();
        void endFollow();
        cocos2d::CCArray* onFollowGroup(cocos2d::CCArray* arr);
        std::string summary(uint64_t frames) const;
        // Objects some other system turned out to touch (e.g. area/enter effects that
        // target objects without a group ID Axiom could see at level start).
        void exclude(cocos2d::CCArray* arr, char const* who);
        void afterPass(char const* pass);
        void beforeSilentMove();
        bool defersObject(GameObject* o) const { return m_enabled && m_layer && deferrable(o); }

    private:
        // objs/cls: the source array and each object's static class (0 kept, 1 deferrable deco,
        // 2 far-candidate: a solid/hazard/slope that is deferred only while far from both players).
        struct Entry {
            cocos2d::CCArray* kept = nullptr; std::vector<GameObject*> deferred; unsigned srcCount = 0;
            std::vector<GameObject*> objs; std::vector<uint8_t> cls; uint32_t nCand = 0;
            uint32_t epoch = 0xffffffffu; bool hasFar = false;
            mutable uint32_t refs = 0; mutable double slack = 0;
        };
        enum OpKind : uint8_t { OpMove, OpRotate, OpSpin, OpTransform };
        struct Op {
            Entry const* e; double dx, dy;
            OpKind kind = OpMove;
            float a = 0, b = 0, c = 0, d = 0, tx = 0, ty = 0;  // rotate: GD's helper transform
            float cx = 0, cy = 0, mx = 0, my = 0, objRot = 0;
            uint8_t finishRelated = 0, onlyMove = 0, setScale = 0;  // transform flags
            int counter = 0;                                       // GD's step counter (stamps)
        };
        Entry& split(cocos2d::CCArray* arr);
        void record(Entry const& e, double dx, double dy);
        Entry const* rotateEntry(int target);
        void recordSpin();
        void flush();
        std::string strikes() const;
        void fallback(std::string reason);
        bool deferrable(GameObject* o) const;
        bool farCandidate(GameObject* o) const;
        bool farNow(GameObject* o);
        void classify(Entry& e);
        void push(Op const& op);
        void trip(char const* why);
        bool watchedNow(GameObject* o) const;
        // Far deferral of solids/hazards/slopes (beta.14).
        std::unordered_set<GameObject*> m_cand;
        std::unordered_set<int> m_rotScaleTargets;
        std::unordered_map<GameObject*, std::pair<uint32_t, bool>> m_farDec;
        uint32_t m_epoch = 1;
        bool m_tripPending = false, m_noFar = false, m_farAllowed = false, m_refSet = false;
        float m_ref1 = 0, m_ref2 = 0;
        uint64_t m_candObjects = 0, m_farMoves = 0, m_trips = 0, m_farEpochs = 0;
        std::string m_farOffReason;
        std::vector<std::string> m_tripLog;

        GJBaseGameLayer* m_layer = nullptr;
        bool m_enabled = false;
        bool m_inStep = false, m_visibleStep = true, m_inUpdate = false;
        std::unordered_set<GameObject*> m_mainObjects;
        std::unordered_set<int> m_blockedGroups;
        std::unordered_set<GameObject*> m_excluded;
        uint64_t m_excludedCount = 0;
        uint32_t m_strikes = 0;
        std::vector<std::string> m_strikeLog;
        std::unordered_map<cocos2d::CCArray*, Entry> m_cache;
        std::vector<Op> m_pending;
        std::vector<GameObject*> m_touched;
        std::unordered_set<GameObject*> m_touchedSet;
        // self-check
        std::vector<GameObject*> m_watch;
        std::vector<std::pair<double, double>> m_watchPos;
        uint32_t m_watchCursor = 0;
        std::string m_fallbackReason;
        uint64_t m_deferrableObjects = 0, m_levelObjects = 0, m_blockedGroupCount = 0;
        uint64_t m_calls = 0, m_deferredCalls = 0, m_movesSkipped = 0, m_movesApplied = 0, m_flushes = 0;
        uint64_t m_checks = 0, m_followDeferred = 0;
        bool m_inFollow = false, m_inRotate = false;
        struct PendingRot { int target = 0, center = 0; float rot = 0, objRot = 0; bool valid = false; } m_rot;
        uint64_t m_rotateDeferred = 0;
        bool m_inTransform = false, m_xfArmed = false, m_xfVisibleFrame = false;
        std::vector<GroupCommandObject2*> m_xfActions;
        size_t m_xfCursor = 0;
        Entry const* m_xfEntry = nullptr;
        float m_xfObjRot = 0, m_xfMx = 0, m_xfMy = 0;
        uint64_t m_transformDeferred = 0;
        std::unordered_map<int, int> m_blockers;
        std::string m_blockerText;
        void applyTransform(Op const& op, GameObject* o);
        std::vector<Entry const*> m_followSplit;
    };
}
