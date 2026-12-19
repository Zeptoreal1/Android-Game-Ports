#include "GpuTimer.hpp"
#include "Device.hpp"

#include <Geode/loader/Log.hpp>
#include <GLES2/gl2.h>
#include <dlfcn.h>

using namespace geode::prelude;

namespace axiom {
    namespace {
        constexpr GLenum kTimeElapsed = 0x88BF;      // GL_TIME_ELAPSED_EXT
        constexpr GLenum kQueryResult = 0x8866;      // GL_QUERY_RESULT_EXT
        constexpr GLenum kQueryAvailable = 0x8867;   // GL_QUERY_RESULT_AVAILABLE_EXT
        constexpr GLenum kGpuDisjoint = 0x8FBB;      // GL_GPU_DISJOINT_EXT

        using GenQueries = void (*)(GLsizei, GLuint*);
        using BeginQuery = void (*)(GLenum, GLuint);
        using EndQuery = void (*)(GLenum);
        using GetQueryObjectuiv = void (*)(GLuint, GLenum, GLuint*);
        using GetQueryObjectui64v = void (*)(GLuint, GLenum, uint64_t*);

        GenQueries pGen = nullptr;
        BeginQuery pBegin = nullptr;
        EndQuery pEnd = nullptr;
        GetQueryObjectuiv pGetU = nullptr;
        GetQueryObjectui64v pGetU64 = nullptr;
    }

    GpuTimer& GpuTimer::get() {
        static GpuTimer t;
        return t;
    }

    GpuTimer& GpuTimer::level() {
        static GpuTimer t;
        return t;
    }

    bool GpuTimer::init() {
        m_tried = true;
        if (!Device::get().hasTimerQuery()) return false;
        using GetProc = void* (*)(char const*);
        void* egl = dlopen("libEGL.so", RTLD_NOW | RTLD_NOLOAD);
        if (!egl) egl = dlopen("libEGL.so", RTLD_NOW);
        auto getProc = egl ? reinterpret_cast<GetProc>(dlsym(egl, "eglGetProcAddress")) : nullptr;
        if (!getProc) return false;
        pGen = reinterpret_cast<GenQueries>(getProc("glGenQueriesEXT"));
        pBegin = reinterpret_cast<BeginQuery>(getProc("glBeginQueryEXT"));
        pEnd = reinterpret_cast<EndQuery>(getProc("glEndQueryEXT"));
        pGetU = reinterpret_cast<GetQueryObjectuiv>(getProc("glGetQueryObjectuivEXT"));
        pGetU64 = reinterpret_cast<GetQueryObjectui64v>(getProc("glGetQueryObjectui64vEXT"));
        if (!pGen || !pBegin || !pEnd || !pGetU || !pGetU64) return false;
        pGen(kRing, m_queries);
        glGetError(); // clear any error from the probe
        for (auto q : m_queries) if (!q) return false;
        log::info("Axiom: GPU timer queries available");
        return true;
    }

    void GpuTimer::reset() {
        m_tried = false;
        m_supported = false;
        m_active = false;
        for (auto& p : m_pending) p = false;
        m_lastMs = -1.f;
    }

    void GpuTimer::begin() {
        if (!m_tried) m_supported = init();
        if (!m_supported || m_active) return;

        // Collect any finished result first (oldest pending slot), without blocking.
        for (int k = 1; k <= kRing; k++) {
            int slot = (m_index + k) % kRing;
            if (!m_pending[slot]) continue;
            GLuint available = 0;
            pGetU(m_queries[slot], kQueryAvailable, &available);
            if (!available) continue;
            uint64_t ns = 0;
            pGetU64(m_queries[slot], kQueryResult, &ns);
            m_pending[slot] = false;
            GLint disjoint = 0;
            glGetIntegerv(kGpuDisjoint, &disjoint);
            if (!disjoint && ns > 0 && ns < 1'000'000'000ULL) m_lastMs = float(double(ns) / 1e6);
        }

        if (m_pending[m_index]) return; // ring full: skip timing this frame
        pBegin(kTimeElapsed, m_queries[m_index]);
        m_active = true;
    }

    void GpuTimer::end() {
        if (!m_active) return;
        pEnd(kTimeElapsed);
        m_pending[m_index] = true;
        m_index = (m_index + 1) % kRing;
        m_active = false;
    }
}
