#pragma once
#include <string>

namespace axiom {
    // Refresh-rate aware frame pacing for Android.
    //
    // GD's Android renderer caps frames through CCApplication::setAnimationInterval, which
    // forwards to the Java Cocos2dxRenderer. On a 90 Hz panel that cap, not the hardware,
    // is what usually limits the game to 60 FPS. Axiom:
    //  1. reads the display's current and highest supported refresh rate (JNI, android.view.Display);
    //  2. sets the cap a few percent above the target so VSync, not a sleep, paces frames;
    //  3. on Android 11+ calls Surface.setFrameRate(target) on the game's surface so the
    //     system can switch the panel to a matching mode.
    // Every JNI step checks for exceptions and falls back to the unchanged game path.
    class FramePacing {
    public:
        static FramePacing& get();
        void apply(char const* reason); // main thread
        int targetFps() const { return m_targetFps; }
        float displayRefresh() const { return m_current; }
        float displayMaxRefresh() const { return m_max; }

    private:
        FramePacing() = default;
        bool detectRefresh();
        bool setSurfaceFrameRate(float fps);

        double m_originalInterval = 0;
        bool m_changed = false;
        int m_targetFps = 60;
        float m_current = 0, m_max = 0;
        bool m_detected = false;
    };
}
