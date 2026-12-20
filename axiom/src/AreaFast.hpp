#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <map>
#include <vector>

namespace cocos2d { class CCArray; }
class GJBaseGameLayer;
class GameObject;
class EnterEffectInstance;

namespace axiom {
    // Area trigger optimization (area move, rotate, scale, fade, tint), GD 2.2091.
    //
    // What GD does (read from the 2.2091 binary): every physics step, each area group action
    // walks its target group; for every object in range it first removes the area offset it
    // gave that object earlier this frame, then recomputes the offset from scratch from the
    // object's un-offset position, the area centre and the trigger's settings. Objects not
    // processed in a step get their offset removed at the end of processAreaActions. So the
    // offset an object shows after a step depends only on that step's inputs, not on earlier
    // steps.
    //
    // GD runs 4-6 physics steps per drawn frame (20+ when a level lags). For decoration
    // objects nothing reads the intermediate steps' positions: they don't collide, and Axiom
    // excludes any object that can be a centre, follow target or camera target (the main
    // object of any of its groups). So on steps that won't be drawn, those objects are left
    // out of area group actions; on the drawn step GD processes them as normal and they end
    // up where vanilla puts them. Not bit-identical: vanilla adds and removes the float offset
    // on the double position every step, so the last bits of the double can differ (about
    // 1e-11 units at x = 100000, far below a pixel).
    //
    // Falls back to vanilla automatically (per call) for anything that keeps state across
    // steps: the per-object ease state (EnterEffectObject flag 0x7b5) and target-group mode.
    class AreaFast {
    public:
        enum Kind : uint8_t { Move, Rotate, Transform, Fade, Tint, kKinds };
        static AreaFast& get();
        void beginLevel(GJBaseGameLayer* layer, bool enabled, bool probe);
        void endLevel();
        bool active(GJBaseGameLayer* l) const { return l == m_layer; }

        void setInUpdate(bool v) { m_inUpdate = v; }
        void setStep(bool visible) {
            if (!m_inUpdate) visible = true;  // start-position loading: keep GD's path
            m_visibleStep = visible; m_inStep = true;
            if (visible) m_sawVisible = true;
        }
        void frameBegin() { m_sawVisible = false; m_filteredThisFrame = false; }
        void frameEnd();
        void endStep() { m_inStep = false; }

        // Returns the array GD should process this call.
        cocos2d::CCArray* filter(Kind k, cocos2d::CCArray* arr, bool statefulCall);
        void hide(cocos2d::CCArray* arr);
        void unhide(Kind k);
        void fixEaseState(cocos2d::CCArray* arr, EnterEffectInstance* inst, int start);
        void record(Kind k, cocos2d::CCArray* passed, cocos2d::CCArray* original, int64_t ns);
        std::string summary(uint64_t frames) const;

    public:
        struct Entry { cocos2d::CCArray* filtered = nullptr; unsigned srcCount = 0; unsigned removed = 0;
                       std::vector<std::pair<GameObject*, uint32_t>> deferredIdx; };
        Entry& entry(cocos2d::CCArray* arr);
    private:
        std::vector<std::pair<GameObject*, int>> m_hidden;
        std::map<std::pair<void*, int>, int> m_lastDrawnEase;
        GJBaseGameLayer* m_layer = nullptr;
        bool m_enabled = false, m_probe = false;
        bool m_visibleStep = true, m_inStep = false;
        bool m_sawVisible = false, m_filteredThisFrame = false, m_inUpdate = false;
        uint32_t m_missedFrames = 0;
        std::string m_fallbackReason;
        std::unordered_set<GameObject*> m_mainObjects;
        std::unordered_set<cocos2d::CCArray*> m_seen;
        std::unordered_map<cocos2d::CCArray*, Entry> m_cache;
        struct Stats {
            uint64_t calls = 0, deferredCalls = 0, statefulCalls = 0;
            uint64_t objectsPassed = 0, objectsSkipped = 0;
            int64_t ns = 0;
        };
        std::array<Stats, kKinds> m_stats{};
        uint64_t m_deferrableObjects = 0, m_levelObjects = 0;
    };
}
