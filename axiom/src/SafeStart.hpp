#pragma once
#include <cstdint>
#include <string>

namespace axiom {
    // Automatic freeze and crash recovery.
    //
    // Entering a level "arms" a tiny marker file, written synchronously. It is disarmed after
    // 20 s of frames in the level, when the level is left, or when the app goes to the
    // background. If the game starts and finds the marker still armed, the last level run
    // froze or crashed: all optimizations go off (a second freeze also turns off frame
    // pacing) and stay off until the "retry" setting is used.
    enum SafeFeature : uint32_t {
        SafeRender = 1u << 0,     // batch culling + parallel scan
        SafeGpuTimer = 1u << 1,
        SafeFastFormat = 1u << 2,
        SafeProfiler = 1u << 3,
        SafePacing = 1u << 4,
        SafeTriggers = 1u << 5,   // area + move trigger fast paths
        SafeAll = 0x3F,
    };

    class SafeStart {
    public:
        static SafeStart& get();
        void load(std::string const& saveDir); // at mod load, before settings are applied
        void arm();      // main thread: entering a level
        void disarm();   // main thread: level is running fine / left / backgrounded
        void tick(int64_t nowNs, bool inLevel); // main thread, once per frame
        void clear();    // forget disabled features (setting button)
        uint32_t disabled() const { return m_disabled; }
        bool off(SafeFeature f) const { return (m_disabled & f) != 0; }
        std::string describeDisabled() const;
        std::string takeNotice(); // non-empty once after a recovery

    private:
        SafeStart() = default;
        void write();
        std::string m_path;
        uint32_t m_disabled = 0;
        bool m_armed = false;
        int64_t m_armedAt = 0;
        std::string m_notice;
    };
}
