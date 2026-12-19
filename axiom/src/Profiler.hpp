#pragma once
#include "Clock.hpp"
#include <array>
#include <optional>
#include <cstdint>

namespace axiom {
    // Per-frame CPU zones inside GJBaseGameLayer. Main thread only.
    //
    // Each zone records inclusive time (a zone that calls another zone also contains it).
    // On top of that, `triggerTopNs` sums trigger zones only while no other trigger zone is
    // already running, so it is the total trigger cost with nothing counted twice, whatever
    // the call nesting inside GD turns out to be.
    enum class Zone : int {
        Commands, MoveStep, Move, Rotate, Transform, Area, Follow, AdvFollow, PlayerFollow,
        Dynamic, Items, EnterEffects,  // trigger work (12)
        Collisions, CollisionBlocks, Camera, Particles, Shader, LevelColors,
        Count
    };
    constexpr int kZoneCount = int(Zone::Count);
    constexpr int kTriggerZones = 12;
    char const* zoneName(Zone z);
    inline bool isTriggerZone(Zone z) { return int(z) < kTriggerZones; }

    struct ZoneFrame {
        std::array<int64_t, kZoneCount> ns{};
        std::array<uint32_t, kZoneCount> calls{};
        int64_t triggerTopNs = 0;
    };

    class Profiler {
    public:
        static Profiler& get();
        bool on() const { return m_on; }
        void setOn(bool on) { m_on = on; }
        void beginFrame() { m_last = m_cur; m_cur = {}; m_triggerDepth = 0; }
        ZoneFrame const& lastFrame() const { return m_last; }
        ZoneFrame const& current() const { return m_cur; }

        struct Scope {
            Profiler& p; Zone z; int64_t start; bool top;
            Scope(Profiler& p, Zone z) : p(p), z(z), start(nowNs()), top(false) {
                if (isTriggerZone(z)) top = p.m_triggerDepth++ == 0;
            }
            ~Scope() {
                int64_t dt = nowNs() - start;
                p.m_cur.ns[int(z)] += dt;
                p.m_cur.calls[int(z)]++;
                if (isTriggerZone(z)) {
                    p.m_triggerDepth--;
                    if (top) p.m_cur.triggerTopNs += dt;
                }
            }
        };

    private:
        Profiler() = default;
        bool m_on = true;
        int m_triggerDepth = 0;
        ZoneFrame m_cur, m_last;
    };
}
