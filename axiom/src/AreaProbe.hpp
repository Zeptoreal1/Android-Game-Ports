#pragma once
#include <array>
#include <cstdint>
#include <string>

namespace axiom {
    // Diagnostic-only probe of GD's area triggers (Diagnostic logging on, real levels).
    // Times each area group action and counts how many objects each call iterates, how many
    // fall inside the section range GD actually processes (2.2091 skips the rest without
    // touching them), and how many of those are decoration (no collision). The decoration
    // share is what a once-per-frame deferred path could save. Changes no game state.
    class AreaProbe {
    public:
        enum Kind : uint8_t { Move, Rotate, Transform, Fade, Tint, kKinds };
        static AreaProbe& get();
        void reset();
        bool on() const { return m_on; }
        void setOn(bool on) { m_on = on; }
        struct Stats { uint64_t calls = 0, iterated = 0, inRange = 0, inRangeDeco = 0; int64_t ns = 0; };
        void add(Kind k, uint64_t iterated, uint64_t inRange, uint64_t deco, int64_t ns) {
            auto& s = m_stats[k];
            s.calls++; s.iterated += iterated; s.inRange += inRange; s.inRangeDeco += deco; s.ns += ns;
        }
        std::string summary(uint64_t frames) const;
    private:
        bool m_on = false;
        std::array<Stats, kKinds> m_stats{};
    };
}
