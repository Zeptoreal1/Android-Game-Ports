#include "FastFormat.hpp"

#include <Geode/cocos/cocoa/CCString.h>
#include <Geode/loader/Hook.hpp>
#include <Geode/loader/Log.hpp>
#include <Geode/loader/Mod.hpp>
#include <dlfcn.h>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>

using namespace geode::prelude;

namespace axiom {
    FastFormat& FastFormat::get() {
        static FastFormat f;
        return f;
    }

    // Same contract as the original: returns false only if allocation fails.
    static bool fastInitWithFormatAndValist(CCString* self, char const* format, va_list ap) {
        auto& ff = FastFormat::get();
        ff.calls.fetch_add(1, std::memory_order_relaxed);

        char stackBuf[512];
        va_list first;
        va_copy(first, ap);
        int required = std::vsnprintf(stackBuf, sizeof(stackBuf), format, first);
        va_end(first);

        if (required >= 0 && required < int(sizeof(stackBuf))) {
            self->m_sString = stackBuf; // C-string assign, like the original (stops at a NUL)
            ff.stackHits.fetch_add(1, std::memory_order_relaxed);
            return true;
        }

        // Long (or encoding-error) case: behave exactly like cocos2d, which formats into a
        // kMaxStringLen buffer (truncating) and assigns the C string.
        ff.heapFallbacks.fetch_add(1, std::memory_order_relaxed);
        size_t cap = kMaxStringLen;
        if (required >= 0 && size_t(required) + 1 < cap) cap = size_t(required) + 1;
        char* heap = static_cast<char*>(std::malloc(cap));
        if (!heap) return false;
        va_list second;
        va_copy(second, ap);
        std::vsnprintf(heap, cap, format, second);
        va_end(second);
        self->m_sString = heap;
        std::free(heap);
        return true;
    }

    void FastFormat::install() {
        if (m_installed) return;
        // The method is private in the cocos2d headers, so resolve its exported symbol.
        void* address = dlsym(RTLD_DEFAULT, "_ZN7cocos2d8CCString23initWithFormatAndValistEPKcSt9__va_list");
        if (!address) {
            log::warn("Axiom: CCString::initWithFormatAndValist not found, fast string formatting disabled");
            return;
        }
        auto res = Mod::get()->hook(address, &fastInitWithFormatAndValist,
            "cocos2d::CCString::initWithFormatAndValist", tulip::hook::TulipConvention::Default);
        if (!res) {
            log::warn("Axiom: fast string formatting unavailable: {}", res.unwrapErr());
            return;
        }
        m_hook = res.unwrap();
        m_installed = true;
        log::info("Axiom: fast string formatting hook installed");
    }

    void FastFormat::setEnabled(bool on) {
        if (!m_installed) {
            if (!on) return;
            install();
            if (!m_installed) return;
        }
        auto hook = static_cast<Hook*>(m_hook);
        auto res = on ? hook->enable() : hook->disable();
        if (!res) log::warn("Axiom: could not {} fast string formatting: {}", on ? "enable" : "disable", res.unwrapErr());
    }
}
