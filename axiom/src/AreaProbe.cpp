#include "AreaProbe.hpp"
#include "Clock.hpp"

#include <Geode/Geode.hpp>
#include <Geode/binding/GameObject.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>

using namespace geode::prelude;

namespace axiom {
    AreaProbe& AreaProbe::get() {
        static AreaProbe p;
        return p;
    }

    void AreaProbe::reset() { m_stats = {}; }

    std::string AreaProbe::summary(uint64_t frames) const {
        static constexpr char const* names[kKinds] = {"move", "rotate", "scale", "fade", "tint"};
        std::string out = "area trigger probe (per frame):";
        bool any = false;
        double n = frames ? double(frames) : 1.0;
        for (int k = 0; k < kKinds; k++) {
            auto const& s = m_stats[k];
            if (!s.calls) continue;
            any = true;
            out += fmt::format(
                "\n  area {}: {:.3f} ms, {:.1f} calls, {:.0f} objects iterated, {:.0f} in range ({:.0f} decoration, {:.1f}%)",
                names[k], s.ns / n / 1e6, s.calls / n, s.iterated / n, s.inRange / n, s.inRangeDeco / n,
                s.inRange ? 100.0 * double(s.inRangeDeco) / double(s.inRange) : 0.0);
        }
        if (!any) out += " no area group actions ran";
        return out;
    }
}

using namespace axiom;

namespace {
    // Same section test as GJBaseGameLayer::processAreaMoveGroupAction (2.2091): objects with
    // the "always process" flag at 0x305 are taken regardless; others need section x in
    // [xMin, xMax] and section y in [yMin, yMax]. Fade and tint take no range: all count.
    void count(CCArray* arr, bool ranged, int xMin, int xMax, int yMin, int yMax,
               uint64_t& iterated, uint64_t& inRange, uint64_t& deco) {
        if (!arr) return;
        for (auto o : CCArrayExt<GameObject*>(arr)) {
            if (!o) break;
            iterated++;
            bool always = *reinterpret_cast<uint8_t const*>(reinterpret_cast<uintptr_t>(o) + 0x305) != 0;
            if (ranged && !always) {
                int sx = *reinterpret_cast<int const*>(reinterpret_cast<uintptr_t>(o) + 0x274);
                int sy = *reinterpret_cast<int const*>(reinterpret_cast<uintptr_t>(o) + 0x278);
                if (sx > xMax || sx < xMin || sy > yMax || sy < yMin) continue;
            }
            inRange++;
            if (o->m_objectType == GameObjectType::Decoration) deco++;
        }
    }

    struct Probe {
        AreaProbe::Kind k; CCArray* arr; bool ranged; int a, b, c, d; int64_t t0; bool on;
        Probe(AreaProbe::Kind k, CCArray* arr, bool ranged, int a = 0, int b = 0, int c = 0, int d = 0)
            : k(k), arr(arr), ranged(ranged), a(a), b(b), c(c), d(d), on(AreaProbe::get().on()) {
            t0 = on ? nowNs() : 0;
        }
        ~Probe() {
            if (!on) return;
            int64_t dt = nowNs() - t0;
            uint64_t it = 0, in = 0, deco = 0;
            count(arr, ranged, a, b, c, d, it, in, deco);
            AreaProbe::get().add(k, it, in, deco, dt);
        }
    };
}

class $modify(AxiomAreaProbe, GJBaseGameLayer) {
    void processAreaMoveGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int xMin, int xMax,
                                    int yMin, int yMax, int start, bool targetGroups, bool reset) {
        Probe p(AreaProbe::Move, objs, true, xMin, xMax, yMin, yMax);
        GJBaseGameLayer::processAreaMoveGroupAction(objs, inst, pos, xMin, xMax, yMin, yMax, start, targetGroups, reset);
    }
    void processAreaRotateGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int xMin, int xMax,
                                      int yMin, int yMax, int start, bool targetGroups, bool reset) {
        Probe p(AreaProbe::Rotate, objs, true, xMin, xMax, yMin, yMax);
        GJBaseGameLayer::processAreaRotateGroupAction(objs, inst, pos, xMin, xMax, yMin, yMax, start, targetGroups, reset);
    }
    void processAreaTransformGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, int xMin, int xMax,
                                         int yMin, int yMax, int start, bool targetGroups, bool reset) {
        Probe p(AreaProbe::Transform, objs, true, xMin, xMax, yMin, yMax);
        GJBaseGameLayer::processAreaTransformGroupAction(objs, inst, pos, xMin, xMax, yMin, yMax, start, targetGroups, reset);
    }
    void processAreaFadeGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, bool targetGroups) {
        Probe p(AreaProbe::Fade, objs, false);
        GJBaseGameLayer::processAreaFadeGroupAction(objs, inst, pos, targetGroups);
    }
    void processAreaTintGroupAction(CCArray* objs, EnterEffectInstance* inst, CCPoint pos, bool targetGroups) {
        Probe p(AreaProbe::Tint, objs, false);
        GJBaseGameLayer::processAreaTintGroupAction(objs, inst, pos, targetGroups);
    }
};
