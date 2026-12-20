#pragma once
#include <atomic>
#include <cstdint>

namespace axiom {
    // Replacement for cocos2d::CCString::initWithFormatAndValist.
    //
    // The original allocates a 100 KB heap buffer (kMaxStringLen) for every formatted
    // string, formats into it, copies it and frees it. GD formats strings constantly
    // (labels, keys, object strings). This version formats into a 512-byte stack buffer and
    // only falls back to the heap, sized to the real length and capped at the same 100 KB,
    // when the text is longer. The resulting string is byte-for-byte identical, including
    // truncation at kMaxStringLen - 1 characters.
    class FastFormat {
    public:
        static FastFormat& get();
        void install();        // main thread, once
        void setEnabled(bool on);
        bool installed() const { return m_installed; }

        std::atomic<uint64_t> calls{0};
        std::atomic<uint64_t> stackHits{0};
        std::atomic<uint64_t> heapFallbacks{0};

    private:
        FastFormat() = default;
        bool m_installed = false;
        void* m_hook = nullptr; // geode::Hook*
    };
}
