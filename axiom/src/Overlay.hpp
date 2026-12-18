#pragma once
#include <cstdint>

namespace cocos2d { class CCLabelBMFont; }

namespace axiom {
    // Optional text overlay (off by default). Updated four times a second from already
    // aggregated numbers, so it does no per-frame statistics work itself.
    class Overlay {
    public:
        static Overlay& get();
        void update(int64_t nowNs, int totalObjects, int triggerObjects); // main thread
        void refreshVisibility();                                         // main thread

    private:
        Overlay() = default;
        void ensureLabel();
        void destroy();
        cocos2d::CCLabelBMFont* m_label = nullptr;
        int64_t m_lastUpdate = 0;
    };
}
