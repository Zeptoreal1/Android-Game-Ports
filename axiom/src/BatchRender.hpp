#pragma once
#include <atomic>
#include <cstdint>

namespace cocos2d { class CCTextureAtlas; }

namespace axiom {
    // Culling draw path for cocos2d::CCTextureAtlas::drawNumberOfQuads (every sprite batch,
    // bitmap-font label and atlas node goes through it).
    //
    // It reproduces the stock non-VAO Android implementation exactly (same texture bind, same
    // dirty vertex upload of the same byte range, same attribute layout, same draw-call
    // counter, buffers unbound afterwards) and changes one thing: the element list. Quads
    // that provably produce no pixels (see BatchCull.hpp) are left out, and the remaining
    // indices, in the original order, are streamed through an orphaned element buffer.
    // Draw order, blending and every visible quad are unchanged.
    //
    // It only engages for the two stock pass-through programs (position-texture-colour and
    // its alpha-test variant), reading the exact CC_MVPMatrix uniform the GPU will use.
    // Any other program, a too-large or malformed atlas, or a missing uniform falls back to
    // the original function untouched.
    class BatchRender {
    public:
        static BatchRender& get();

        // Returns true if it drew the batch itself. Main thread, GL context current.
        bool draw(cocos2d::CCTextureAtlas* atlas, unsigned int n, unsigned int start);
        void beginFrame();        // main thread, start of drawScene
        void onContextLost();     // main thread, on resume

        struct Counters {
            uint32_t batches = 0;        // drawNumberOfQuads calls
            uint32_t scanned = 0;        // batches scanned
            uint32_t culledDraws = 0;    // batches drawn through the culling path
            uint64_t quads = 0;          // quads submitted by the game
            uint64_t keptQuads = 0;      // quads actually drawn (culling path + passthrough)
            uint64_t scanNs = 0;         // CPU time spent scanning
            uint64_t uploadBytes = 0;    // vertex + streamed index bytes uploaded
            uint32_t parallelScans = 0;
        };
        Counters lastFrame() const;
        Counters const& current() const { return m_cur; }

        // Adaptive controller for the "Auto" setting. Main thread, once per frame after the
        // scene was drawn. Uses 2 s windows: culling stays on while it removes quads at a
        // cost that is worth it, turns off after two poor windows in a row, and is probed
        // again for one window every 10 s while off.
        void tickController(int64_t nowNs);
        char const* controllerState() const;

        // Controller decision for the "Auto" setting.
        void setAutoActive(bool on) { m_autoActive = on; }
        bool autoActive() const { return m_autoActive; }
        bool engaged() const;

    private:
        BatchRender() = default;
        bool isPassthroughProgram(int program, int& mvpLocation);
        unsigned nextStreamBuffer();
        uint32_t scanParallel(void const* quads, uint32_t start, uint32_t n, float const* mvp,
                              bool dropHidden, bool dropOffscreen, uint16_t* out, bool& usedParallel);

        Counters m_cur, m_last;
        std::atomic<bool> m_autoActive{false};

        int m_passthrough[2] = {0, 0};
        int m_mvpLoc[2] = {-1, -1};
        unsigned m_stream[4] = {};
        int m_streamIndex = 0;
        bool m_streamReady = false;

        // Adaptive single vs multi-threaded scan (ns per quad, exponentially averaged).
        double m_serialNsPerQuad = 0, m_parallelNsPerQuad = 0;
        uint32_t m_largeScans = 0;

        int64_t m_windowStart = 0, m_offSince = 0;
        uint64_t m_winQuads = 0, m_winKept = 0, m_winScanNs = 0, m_winScannedQuads = 0;
        uint32_t m_winFrames = 0;
        int m_poorWindows = 0;
        bool m_probing = false;
    };
}
