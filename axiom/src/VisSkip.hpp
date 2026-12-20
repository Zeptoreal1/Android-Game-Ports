#pragma once
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

class PlayLayer;
class GameObject;

namespace axiom {
    // Object visibility pass, GD 2.2091 (PlayLayer::updateVisibility).
    //
    // Every frame GD walks every on-screen object (the visible list at PlayLayer+0x31a0, count
    // +0x31b8) and re-applies its channel colours and opacity, the screen-edge fade and the
    // enter effect. GD's own setters already return early when nothing changed, so for an
    // object that is fully inside the fade window, idle in its enter effect, not animated, not
    // moved and whose colour channels didn't change, the whole loop body writes nothing. Axiom
    // takes those objects out of the list for the loop (and puts the list back right after it,
    // before updateEnterEffects), so GD spends no time on them.
    //
    // Kept exact by construction:
    //  * GD fills a per-frame colour cache per channel from the first object that uses the
    //    channel; that first object is never skipped, so every other object sees the same colour.
    //  * Channel colours/opacities are compared against GD's own cache from the last frame.
    //  * The fade/enter maths is GD's (getRelativeModNew, width 70, same float steps).
    //  * PlayLayer+0x37bc (last processed real position) is set to what GD would leave.
    // Self-check: one frame in 32 nothing is skipped; objects that would have been skipped are
    // compared before/after GD's loop (colour, opacity, position, colour-holder opacities). Any
    // change means Axiom's model missed something: that object is never skipped again, logged.
    class VisSkip {
    public:
        static VisSkip& get();
        void beginLevel(PlayLayer* layer, bool enabled);
        void endLevel();
        bool active(PlayLayer* l) const { return m_enabled && l == m_layer; }

        void beginVisibility();   // PlayLayer::updateVisibility entry
        void afterColors();       // GJEffectManager::processColors, inside updateVisibility
        void beforeEnterEffects();// GJBaseGameLayer::updateEnterEffects, right after the loop
        void endVisibility();     // PlayLayer::updateVisibility exit
        std::string summary(uint64_t frames) const;

    private:
        struct Snap {
            double x = 0, y = 0;
            float groupOpacity = 0;
            uint8_t rgb1[3] = {}, rgb2[3] = {};
            float op1 = -1, op2 = -1;
            uint32_t frame = 0;   // frame it was last processed by GD in a skippable state
            bool ok = false;
        };
        struct Out { uint8_t bytes[8]; float px, py, h1, h2; };
        bool staticOk(GameObject* o) const;
        bool fadeIdle(GameObject* o, float camX, float half, float width) const;
        Out capture(GameObject* o) const;
        void restore();

        PlayLayer* m_layer = nullptr;
        bool m_enabled = false, m_inVis = false, m_compacted = false, m_validate = false;
        uint32_t m_frame = 0;
        std::unordered_map<GameObject*, Snap> m_snap;
        std::unordered_map<GameObject*, bool> m_never;
        std::vector<GameObject*> m_full, m_kept, m_skipped;
        std::vector<std::pair<GameObject*, Out>> m_check;
        std::vector<uint8_t> m_chanSeen;
        uint8_t m_chanRgb[1101 * 3] = {};
        float m_chanOp[1101] = {};
        uint64_t m_frames = 0, m_visible = 0, m_skippedTotal = 0, m_checks = 0, m_mismatch = 0;
        std::vector<std::string> m_mismatchLog;
    };
}
