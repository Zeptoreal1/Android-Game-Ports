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
        m_frameNo++;
        m_tot.frames++;
        m_tot.batches += m_cur.batches; m_tot.quads += m_cur.quads; m_tot.kept += m_cur.keptQuads;
        m_tot.uploads += m_cur.uploads; m_tot.hits += m_cur.cacheHits; m_tot.orphans += m_cur.orphanUploads;
        m_tot.bytes += m_cur.uploadBytes; m_tot.scanNs += m_cur.scanNs; m_tot.culled += m_cur.culledDraws;
        m_tot.parallel += m_cur.parallelScans;
        m_tot.skipped += m_cur.scanSkipped;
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

    void BatchRender::resetTotals() { m_tot = {}; }

    std::string BatchRender::summary() const {
        double f = m_tot.frames ? double(m_tot.frames) : 1.0;
        return fmt::format(
            "rendering: culling {}; per frame {:.1f} batches, {:.0f} quads, {:.1f}% left out (no visible pixels), {:.1f} batches drawn through Axiom's culling path, "
            "{:.1f} uploads of which {:.1f} skipped by the batch cache (quads unchanged) and {:.1f} into fresh buffer storage, {:.2f} MB uploaded, "
            "cull scan {:.3f} ms ({:.1f} scans split across worker threads, {:.1f} scans skipped on batches culling can't shorten)",
            controllerState(), m_tot.batches / f, m_tot.quads / f, m_tot.quads ? 100.0 * double(m_tot.quads - m_tot.kept) / double(m_tot.quads) : 0.0,
            m_tot.culled / f, (m_tot.uploads + m_tot.hits) / f, m_tot.hits / f, m_tot.orphans / f, m_tot.bytes / f / 1e6, m_tot.scanNs / f / 1e6, m_tot.parallel / f, m_tot.skipped / f);
    }

    void BatchRender::forget(CCTextureAtlas* atlas) {
        m_cullSkip.erase(atlas);
        auto it = m_shadow.find(atlas);
        if (it == m_shadow.end()) return;
        m_shadowBytes -= it->second.bytes.size();
        m_shadow.erase(it);
    }

    // Uploads quads [start, start+n) of a dirty atlas into its vertex buffer, bound to
    // GL_ARRAY_BUFFER. Returns true if bytes went to the GPU.
    //  * Batch cache: when the upload is the atlas's whole content (start 0, n = total quads)
    //    and the bytes equal what Axiom uploaded last time into this same buffer, nothing is
    //    sent. GD marks batches dirty on many frames where no quad changed.
    //  * Fresh storage: for a whole-content upload the buffer is re-specified first
    //    (glBufferData with no data), so a Mali driver doesn't have to copy or wait for a
    //    buffer the GPU may still be reading from an earlier frame. Bytes past n are never
    //    drawn before GD marks the atlas dirty again (adding quads marks it dirty).
    bool BatchRender::upload(CCTextureAtlas* atlas, void const* quads, unsigned start, unsigned n, unsigned capacity, unsigned vbo) {
        constexpr size_t kQuad = sizeof(ccV3F_C4B_T2F_Quad);
        size_t bytes = size_t(n) * kQuad;
        auto src = static_cast<unsigned char const*>(quads) + size_t(start) * kQuad;
        bool whole = start == 0 && n == atlas->getTotalQuads() && n > 0;
        if (!whole) {
            forget(atlas);
            glBufferSubData(GL_ARRAY_BUFFER, GLintptr(size_t(start) * kQuad), GLsizeiptr(bytes), src);
            m_cur.uploads++;
            m_cur.uploadBytes += bytes;
            return true;
        }
        auto it = m_shadow.find(atlas);
        Shadow* sh = it != m_shadow.end() ? &it->second : nullptr;
        if (sh && (sh->vbo != vbo || sh->capacity != capacity)) { forget(atlas); sh = nullptr; }
        bool compare = m_cacheAllowed && sh && sh->n == n && m_frameNo >= sh->skipUntil;
        if (compare && std::memcmp(sh->bytes.data(), src, bytes) == 0) {
            sh->misses = 0;
            m_cur.cacheHits++;
            return false;
        }
        glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(size_t(capacity) * kQuad), nullptr, GL_DYNAMIC_DRAW);
        glBufferSubData(GL_ARRAY_BUFFER, 0, GLsizeiptr(bytes), src);
        m_cur.uploads++;
        m_cur.orphanUploads++;
        m_cur.uploadBytes += bytes;
        // Keep the copy unless this atlas changes every frame (then comparing is wasted work:
        // retry after 120 frames). Total copies are capped at 24 MB.
        if (!m_cacheAllowed) return true;
        if (!sh) {
            if (m_shadowBytes + bytes > (24u << 20)) return true;
            sh = &m_shadow[atlas];
            sh->vbo = vbo;
            sh->capacity = capacity;
        }
        if (compare && ++sh->misses >= 8) { sh->misses = 0; sh->skipUntil = m_frameNo + 120; }
        m_shadowBytes -= sh->bytes.size();
        sh->bytes.assign(src, src + bytes);
        m_shadowBytes += bytes;
        sh->n = n;
        return true;
    }

    void BatchRender::onContextLost() {
        m_shadow.clear();
        m_cullSkip.clear();
        m_shadowBytes = 0;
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

    // True when a fragment with colour (0,0,0,0) leaves the framebuffer exactly as it was:
    // blending on, ADD for colour and alpha, source factor ONE or SRC_ALPHA (so the source
    // term is 0), destination factor ONE or ONE_MINUS_SRC_ALPHA (so it is dst * 1), and no
    // depth or stencil test that could still write.
    bool BatchRender::blendKeepsDestForZero() {
        if (!glIsEnabled(GL_BLEND) || glIsEnabled(GL_DEPTH_TEST) || glIsEnabled(GL_STENCIL_TEST)) return false;
        GLint v[6] = {};
        glGetIntegerv(GL_BLEND_EQUATION_RGB, &v[0]);
        glGetIntegerv(GL_BLEND_EQUATION_ALPHA, &v[1]);
        glGetIntegerv(GL_BLEND_SRC_RGB, &v[2]);
        glGetIntegerv(GL_BLEND_SRC_ALPHA, &v[3]);
        glGetIntegerv(GL_BLEND_DST_RGB, &v[4]);
        glGetIntegerv(GL_BLEND_DST_ALPHA, &v[5]);
        auto srcOk = [](GLint f) { return f == GL_ONE || f == GL_SRC_ALPHA; };
        auto dstOk = [](GLint f) { return f == GL_ONE || f == GL_ONE_MINUS_SRC_ALPHA; };
        return v[0] == GL_FUNC_ADD && v[1] == GL_FUNC_ADD && srcOk(v[2]) && srcOk(v[3]) && dstOk(v[4]) && dstOk(v[5]);
    }

    uint32_t BatchRender::scanParallel(void const* quadsRaw, uint32_t start, uint32_t n, float const* mvp,
                                       bool dropHidden, bool dropOffscreen, bool dropTransparent, uint16_t* out, bool& usedParallel) {
        auto quads = static_cast<cull::Quad const*>(quadsRaw) + start;
        cull::Options opt{dropHidden, dropOffscreen, dropTransparent};
        usedParallel = false;

        int pmode = Config::get().parallelMode; // 0 off, 1 auto, 2 on
        constexpr uint32_t kChunk = 1024;  // smaller chunks: 4+ workers get work from 2k-quad batches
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
        auto fallback = [&] {
            if (dirty) {
                // GD's own upload: Axiom's copy of this buffer is no longer what the GPU has.
                forget(atlas);
                m_cur.uploads++;
                m_cur.uploadBytes += uint64_t(n) * sizeof(ccV3F_C4B_T2F_Quad);
            }
            m_cur.keptQuads += n;
            return false;
        };
        auto& cfg = Config::get();
        if (!cfg.enabled || cfg.compatibility || cfg.renderMode == 0 || !atlas || n == 0) return fallback();

        auto quads = AtlasAccess::quads(atlas);
        auto texture = AtlasAccess::texture(atlas);
        unsigned capacity = AtlasAccess::capacity(atlas);
        GLuint vbo = atlas->m_pBuffersVBO[0];
        GLuint ibo = atlas->m_pBuffersVBO[1];
        if (!quads || !texture || !vbo || !ibo || n > cull::kMaxQuads || start > capacity || n > capacity - start) return fallback();

        GLint program = 0;
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        int loc = -1;
        if (!isPassthroughProgram(program, loc)) return fallback();

        // Culling: only while it pays (Auto controller) or when forced on.
        thread_local std::vector<uint16_t> indices; // reused scratch, sized once
        uint32_t kept = n;
        // Per batch: a batch that culling keeps failing to shorten (16 scans in a row dropping
        // under 1/8) isn't scanned for the next 60 frames, so its scan cost goes away.
        auto& skip = m_cullSkip[atlas];
        bool scanThis = engaged() && m_frameNo >= skip.skipUntil;
        if (engaged() && !scanThis) m_cur.scanSkipped++;
        if (scanThis) {
            float mvp[16];
            glGetUniformfv(GLuint(program), loc, mvp);
            if (indices.size() < size_t(cull::kMaxQuads) * 6 + 6) indices.resize(size_t(cull::kMaxQuads) * 6 + 6);
            bool usedParallel = false;
            bool transparentOk = blendKeepsDestForZero();
            kept = scanParallel(quads, start, n, mvp, true, cfg.spatialCulling.load(), transparentOk, indices.data(), usedParallel);
            m_cur.scanned++;
            if (usedParallel) m_cur.parallelScans++;
            if (kept > n - n / 8) {
                if (++skip.poor >= 16) { skip.poor = 0; skip.skipUntil = m_frameNo + 60; }
            }
            else skip.poor = 0;
        }
        // Streaming indices only pays off when a meaningful share of the batch is dropped;
        // otherwise draw everything from the atlas's own index buffer, like GD does.
        bool stream = kept <= n - n / 8;
        GLuint streamBuf = 0;
        if (stream && kept > 0) {
            streamBuf = nextStreamBuffer();
            if (!streamBuf) { stream = false; kept = n; }
        }
        if (!stream) kept = n;

        // --- same state and order as stock CCTextureAtlas::drawNumberOfQuads (non-VAO),
        //     except the upload (batch cache / fresh storage) and, when culling, the elements ---
        ccGLBindTexture2D(texture->getName());
        glBindBuffer(GL_ARRAY_BUFFER, vbo);
        if (atlas->m_bDirty) {
            upload(atlas, quads, start, n, capacity, vbo);
            atlas->m_bDirty = false;
        }
        ccGLEnableVertexAttribs(kCCVertexAttribFlag_PosColorTex);
        // Culled indices are local to quad `start`; the full index buffer is absolute.
        size_t base = stream ? sizeof(quads[0]) * start : 0;
        constexpr GLsizei kVertSize = sizeof(quads[0].bl);
        glVertexAttribPointer(kCCVertexAttrib_Position, 3, GL_FLOAT, GL_FALSE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, vertices)));
        glVertexAttribPointer(kCCVertexAttrib_Color, 4, GL_UNSIGNED_BYTE, GL_TRUE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, colors)));
        glVertexAttribPointer(kCCVertexAttrib_TexCoords, 2, GL_FLOAT, GL_FALSE, kVertSize,
            reinterpret_cast<GLvoid*>(base + offsetof(ccV3F_C4B_T2F, texCoords)));

        if (!stream) {
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo);
            glDrawElements(GL_TRIANGLES, GLsizei(n * 6), GL_UNSIGNED_SHORT,
                reinterpret_cast<GLvoid*>(size_t(start) * 6 * sizeof(GLushort)));
        }
        else if (kept > 0) {
            GLsizeiptr bytes = GLsizeiptr(kept) * 6 * sizeof(GLushort);
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, streamBuf);
            // Orphan then fill: fresh storage instead of stalling on a buffer the tile-based
            // GPU may still be reading from an earlier draw.
            glBufferData(GL_ELEMENT_ARRAY_BUFFER, bytes, nullptr, GL_STREAM_DRAW);
            glBufferSubData(GL_ELEMENT_ARRAY_BUFFER, 0, bytes, indices.data());
            glDrawElements(GL_TRIANGLES, GLsizei(kept * 6), GL_UNSIGNED_SHORT, nullptr);
            m_cur.uploadBytes += uint64_t(bytes);
        }
        glBindBuffer(GL_ARRAY_BUFFER, 0);
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
        if (auto counter = drawCounterPtr()) *counter += 1; // CC_INCREMENT_GL_DRAWS(1)

        if (stream) m_cur.culledDraws++;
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
    // Re-creates the GPU buffers from scratch; mapBuffers/setupVBO (private) are hooked below.
    bool resizeCapacity(unsigned int n) { axiom::BatchRender::get().forget(this); return CCTextureAtlas::resizeCapacity(n); }
};

// CCTextureAtlas::mapBuffers and setupVBO refill an atlas's GPU buffers from scratch (init,
// resume from background). They are private in the headers, so resolve their symbols.
namespace {
    void* g_mapBuffers = nullptr;
    void* g_setupVBO = nullptr;
    void axiomMapBuffers(cocos2d::CCTextureAtlas* self) {
        axiom::BatchRender::get().forget(self);
        reinterpret_cast<void (*)(cocos2d::CCTextureAtlas*)>(g_mapBuffers)(self);
    }
    void axiomSetupVBO(cocos2d::CCTextureAtlas* self) {
        axiom::BatchRender::get().forget(self);
        reinterpret_cast<void (*)(cocos2d::CCTextureAtlas*)>(g_setupVBO)(self);
    }
}

$execute {
    g_mapBuffers = dlsym(RTLD_DEFAULT, "_ZN7cocos2d14CCTextureAtlas10mapBuffersEv");
    g_setupVBO = dlsym(RTLD_DEFAULT, "_ZN7cocos2d14CCTextureAtlas8setupVBOEv");
    bool ok = g_mapBuffers && g_setupVBO;
    if (ok) ok = bool(Mod::get()->hook(g_mapBuffers, &axiomMapBuffers, "cocos2d::CCTextureAtlas::mapBuffers", tulip::hook::TulipConvention::Default));
    if (ok) ok = bool(Mod::get()->hook(g_setupVBO, &axiomSetupVBO, "cocos2d::CCTextureAtlas::setupVBO", tulip::hook::TulipConvention::Default));
    // Without these hooks a cached copy could go stale after a buffer rebuild: no batch cache then.
    axiom::BatchRender::get().setCacheAllowed(ok);
    if (!ok) log::warn("Axiom: atlas buffer hooks unavailable, batch cache disabled");
}
