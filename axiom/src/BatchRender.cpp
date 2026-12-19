#include "BatchRender.hpp"
#include "BatchCull.hpp"
#include "Clock.hpp"
#include "Config.hpp"
#include "WorkerPool.hpp"

#include <Geode/cocos/shaders/CCGLProgram.h>
#include <Geode/cocos/shaders/CCShaderCache.h>
#include <Geode/cocos/shaders/ccGLStateCache.h>
#include <Geode/cocos/textures/CCTexture2D.h>
#include <Geode/cocos/textures/CCTextureAtlas.h>
#include <Geode/loader/Log.hpp>
#include <GLES2/gl2.h>
#include <cstddef>
#include <cstring>
#include <dlfcn.h>
#include <vector>

using namespace geode::prelude;

namespace axiom {
    static_assert(sizeof(ccV3F_C4B_T2F) == sizeof(cull::Vertex), "vertex layout");
    static_assert(sizeof(ccV3F_C4B_T2F_Quad) == sizeof(cull::Quad), "quad layout");
    static_assert(offsetof(ccV3F_C4B_T2F, colors) == 12 && offsetof(ccV3F_C4B_T2F, texCoords) == 16, "vertex offsets");

    BatchRender& BatchRender::get() {
        static BatchRender b;
        return b;
    }

    static unsigned int* drawCounterPtr() {
        static unsigned int* p = reinterpret_cast<unsigned int*>(dlsym(RTLD_DEFAULT, "g_uNumberOfDraws"));
        return p;
    }

    bool BatchRender::engaged() const {
        auto& cfg = Config::get();
        if (!cfg.enabled || cfg.compatibility) return false;
        int mode = cfg.renderMode;
        return mode == 2 || (mode == 1 && m_autoActive);
    }

    void BatchRender::beginFrame() {
        m_last = m_cur;
        m_cur = {};
        // Programs can be rebuilt (context loss, shader reload); re-resolve every frame.
        auto cache = CCShaderCache::sharedShaderCache();
        char const* keys[2] = {kCCShader_PositionTextureColor, kCCShader_PositionTextureColorAlphaTest};
        for (int i = 0; i < 2; i++) {
            auto program = cache ? cache->programForKey(keys[i]) : nullptr;
            int id = program ? int(program->getProgram()) : 0;
            if (id != m_passthrough[i]) {
                m_passthrough[i] = id;
                m_mvpLoc[i] = id ? glGetUniformLocation(GLuint(id), kCCUniformMVPMatrix_s) : -1;
            }
        }
    }

    BatchRender::Counters BatchRender::lastFrame() const { return m_last; }

    char const* BatchRender::controllerState() const {
        int mode = Config::get().renderMode;
        if (mode == 0) return "off";
        if (mode == 2) return "on";
        if (m_probing) return "auto: probing";
        return m_autoActive ? "auto: on" : "auto: off (no gain)";
    }

    void BatchRender::tickController(int64_t now) {
        if (!m_windowStart) {
            m_windowStart = now;
            m_autoActive = true; // start by measuring
            m_probing = true;
        }
        // Scan cost only counts batches that were scanned; quads/kept over all batches.
        m_winQuads += m_cur.quads;
        m_winKept += m_cur.keptQuads;
        m_winScanNs += m_cur.scanNs;
        m_winFrames++;
        if (now - m_windowStart < 2'000'000'000LL) return;

        if (m_autoActive) {
            double culledFrac = m_winQuads ? 1.0 - double(m_winKept) / double(m_winQuads) : 0.0;
            double scanMsPerFrame = m_winFrames ? double(m_winScanNs) / 1e6 / m_winFrames : 0.0;
            // Every dropped quad saves vertex work for 4 vertices and its fragments; a scan
            // costs a few ns per quad. Treat a window as poor when under 2% of quads are
            // dropped or when scanning costs over 0.5 ms per frame while dropping under 10%.
            bool poor = culledFrac < 0.02 || (scanMsPerFrame > 0.5 && culledFrac < 0.10);
            m_poorWindows = poor ? m_poorWindows + 1 : 0;
            if (m_poorWindows >= 2 || (m_probing && poor)) {
                m_autoActive = false;
                m_offSince = now;
                m_poorWindows = 0;
            }
            m_probing = false;
        }
        else if (now - m_offSince >= 10'000'000'000LL) {
            m_autoActive = true;
            m_probing = true;
        }
        m_windowStart = now;
        m_winQuads = m_winKept = m_winScanNs = 0;
        m_winFrames = 0;
    }

    void BatchRender::onContextLost() {
        m_streamReady = false;
        m_passthrough[0] = m_passthrough[1] = 0;
        m_mvpLoc[0] = m_mvpLoc[1] = -1;
    }

    bool BatchRender::isPassthroughProgram(int program, int& loc) {
        for (int i = 0; i < 2; i++) {
            if (program && program == m_passthrough[i] && m_mvpLoc[i] >= 0) {
                loc = m_mvpLoc[i];
                return true;
            }
        }
        return false;
    }

    unsigned BatchRender::nextStreamBuffer() {
        if (!m_streamReady) {
            glGenBuffers(4, m_stream);
            m_streamReady = m_stream[0] != 0;
        }
        if (!m_streamReady) return 0;
        m_streamIndex = (m_streamIndex + 1) % 4;
        return m_stream[m_streamIndex];
    }

    uint32_t BatchRender::scanParallel(void const* quadsRaw, uint32_t start, uint32_t n, float const* mvp,
                                       bool dropHidden, bool dropOffscreen, uint16_t* out, bool& usedParallel) {
        auto quads = static_cast<cull::Quad const*>(quadsRaw) + start;
        cull::Options opt{dropHidden, dropOffscreen};
        usedParallel = false;

        int pmode = Config::get().parallelMode; // 0 off, 1 auto, 2 on
        constexpr uint32_t kChunk = 2048;
        bool large = n >= 2 * kChunk;
        bool tryParallel = false;
        if (large && pmode == 2) tryParallel = true;
        else if (large && pmode == 1) {
            // Probe the parallel path on 1 of 16 large batches, otherwise use whichever
            // path has the lower measured cost per quad.
            m_largeScans++;
            if (m_parallelNsPerQuad == 0 || (m_largeScans % 16) == 0) tryParallel = true;
            else tryParallel = m_parallelNsPerQuad < m_serialNsPerQuad * 0.9;
        }

        int64_t t0 = nowNs();
        uint32_t kept = 0;
        if (tryParallel && WorkerPool::get().activeWorkers() > 0) {
            int chunks = int((n + kChunk - 1) / kChunk);
            uint32_t counts[cull::kMaxQuads / kChunk + 2] = {};
            // Each chunk writes into its own disjoint region of `out`; workers only read the
            // quad array, which nothing modifies while the main thread is inside this draw.
            WorkerPool::get().parallelFor(chunks, [&](int c) {
                uint32_t first = uint32_t(c) * kChunk;
                uint32_t count = std::min(kChunk, n - first);
                counts[c] = cull::scan(quads, first, count, mvp, opt, out + size_t(first) * 6);
            });
            for (int c = 0; c < chunks; c++) {
                uint16_t* src = out + size_t(c) * kChunk * 6;
                if (src != out + size_t(kept) * 6) std::memmove(out + size_t(kept) * 6, src, size_t(counts[c]) * 6 * sizeof(uint16_t));
                kept += counts[c];
            }
            usedParallel = true;
        }
        else {
            kept = cull::scan(quads, 0, n, mvp, opt, out);
        }
        int64_t dt = nowNs() - t0;
        if (large) {
            double perQuad = double(dt) / double(n);
            double& avg = usedParallel ? m_parallelNsPerQuad : m_serialNsPerQuad;
            avg = avg == 0 ? perQuad : avg * 0.9 + perQuad * 0.1;
        }
        m_cur.scanNs += uint64_t(dt);
        return kept;
    }

    // CCTextureAtlas keeps its quads, texture and capacity protected, and the public
    // getQuads() marks the atlas dirty (forcing a re-upload), so read the fields directly.
    struct AtlasAccess : CCTextureAtlas {
        static ccV3F_C4B_T2F_Quad* quads(CCTextureAtlas* a) { return static_cast<AtlasAccess*>(a)->m_pQuads; }
        static CCTexture2D* texture(CCTextureAtlas* a) { return static_cast<AtlasAccess*>(a)->m_pTexture; }
        static unsigned capacity(CCTextureAtlas* a) { return static_cast<AtlasAccess*>(a)->m_uCapacity; }
    };

    bool BatchRender::draw(CCTextureAtlas* atlas, unsigned int n, unsigned int start) {
        m_cur.batches++;
        m_cur.quads += n;
        bool dirty = atlas && atlas->isDirty();
        if (!engaged() || !atlas || n == 0) {
            if (dirty) m_cur.uploadBytes += uint64_t(n) * sizeof(ccV3F_C4B_T2F_Quad);
            m_cur.keptQuads += n;
            return false;
        }

        auto quads = AtlasAccess::quads(atlas);
        auto texture = AtlasAccess::texture(atlas);
        unsigned capacity = AtlasAccess::capacity(atlas);
        GLuint vbo = atlas->m_pBuffersVBO[0];
        auto fallback = [&] {
            if (dirty) m_cur.uploadBytes += uint64_t(n) * sizeof(ccV3F_C4B_T2F_Quad);
            m_cur.keptQuads += n;
            return false;
        };
        if (!quads || !texture || !vbo || n > cull::kMaxQuads || start > capacity || n > capacity - start) return fallback();

        GLint program = 0;
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        int loc = -1;
        if (!isPassthroughProgram(program, loc)) return fallback();
        float mvp[16];
        glGetUniformfv(GLuint(program), loc, mvp);

        thread_local std::vector<uint16_t> indices; // reused scratch, sized once
        if (indices.size() < size_t(cull::kMaxQuads) * 6 + 6) indices.resize(size_t(cull::kMaxQuads) * 6 + 6);

        bool usedParallel = false;
        uint32_t kept = scanParallel(quads, start, n, mvp, true, Config::get().spatialCulling.load(),
            indices.data(), usedParallel);
        m_cur.scanned++;
        if (usedParallel) m_cur.parallelScans++;

        // Streaming indices only pays off when a meaningful share of the batch is dropped.
        if (kept > n - n / 8) return fallback();

        GLuint stream = kept > 0 ? nextStreamBuffer() : 0;
        if (kept > 0 && !stream) return fallback(); // no stream buffer: original path

        // --- identical to stock CCTextureAtlas::drawNumberOfQuads (non-VAO) from here,
        //     except the element source ---
        ccGLBindTexture2D(texture->getName());
        glBindBuffer(GL_ARRAY_BUFFER, vbo);
        if (atlas->m_bDirty) {
            glBufferSubData(GL_ARRAY_BUFFER, GLintptr(sizeof(quads[0]) * start), GLsizeiptr(sizeof(quads[0]) * n), &quads[start]);
            atlas->m_bDirty = false;
            m_cur.uploadBytes += uint64_t(n) * sizeof(quads[0]);
        }
        ccGLEnableVertexAttribs(kCCVertexAttribFlag_PosColorTex);
        size_t base = sizeof(quads[0]) * start; // indices are local to quad `start`
        constexpr GLsizei kVertSize = sizeof(quads[0].bl);
        glVertexAttribPointer(kCCVertexAttrib_Position, 3, GL_FLOAT, GL_FALSE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, vertices)));
        glVertexAttribPointer(kCCVertexAttrib_Color, 4, GL_UNSIGNED_BYTE, GL_TRUE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, colors)));
        glVertexAttribPointer(kCCVertexAttrib_TexCoords, 2, GL_FLOAT, GL_FALSE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, texCoords)));

        if (kept > 0) {
            GLsizeiptr bytes = GLsizeiptr(kept) * 6 * sizeof(GLushort);
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, stream);
            // Orphan then fill: the driver hands out fresh storage instead of stalling on a
            // buffer the tile-based GPU may still be reading from an earlier draw.
            glBufferData(GL_ELEMENT_ARRAY_BUFFER, bytes, nullptr, GL_STREAM_DRAW);
            glBufferSubData(GL_ELEMENT_ARRAY_BUFFER, 0, bytes, indices.data());
            glDrawElements(GL_TRIANGLES, GLsizei(kept * 6), GL_UNSIGNED_SHORT, nullptr);
            m_cur.uploadBytes += uint64_t(bytes);
        }
        glBindBuffer(GL_ARRAY_BUFFER, 0);
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
        if (auto counter = drawCounterPtr()) *counter += 1; // CC_INCREMENT_GL_DRAWS(1)

        m_cur.culledDraws++;
        m_cur.keptQuads += kept;
        return true;
    }
}

#include <Geode/modify/CCTextureAtlas.hpp>

class $modify(AxiomAtlas, cocos2d::CCTextureAtlas) {
    void drawNumberOfQuads(unsigned int n, unsigned int start) {
        if (axiom::BatchRender::get().draw(this, n, start)) return;
        CCTextureAtlas::drawNumberOfQuads(n, start);
    }
};
