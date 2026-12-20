#pragma once
// Exact, conservative quad culling for cocos2d sprite batches.
//
// This header has no Geode or GL dependency so it can be unit-tested on its own
// (see tests/). A quad is dropped only when it provably produces no fragments:
//  * all four vertex positions identical  -> zero area under any affine transform
//    (GD collapses hidden objects this way);
//  * (only when the caller has checked the blend state, see BatchRender) all four vertex
//    colours are exactly 0 (r = g = b = a = 0): with blending on, an ADD equation, a source
//    factor of ONE or SRC_ALPHA and a destination factor of ONE or ONE_MINUS_SRC_ALPHA, every
//    fragment adds exactly 0 and keeps the destination, and no depth/stencil test is on;
//  * after the exact MVP the batch's vertex shader uses, all four vertices lie beyond the
//    same clip edge (x < -1, x > 1, y < -1 or y > 1) by more than a small margin.
// A triangle whose vertices are all outside one clip half-space has no visible fragment,
// so dropping it cannot change any pixel. Anything uncertain (NaN, w <= 0) is kept.

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#define AXIOM_HAS_NEON 1
#else
#define AXIOM_HAS_NEON 0
#endif

namespace axiom::cull {
    // Mirrors cocos2d::ccV3F_C4B_T2F: 3 floats position, 4 bytes colour, 2 floats uv.
    struct Vertex {
        float x, y, z;
        uint8_t r, g, b, a;
        float u, v;
    };
    // Mirrors cocos2d::ccV3F_C4B_T2F_Quad (corner order tl, bl, tr, br).
    struct Quad {
        Vertex tl, bl, tr, br;
    };
    static_assert(sizeof(Vertex) == 24, "vertex layout must match ccV3F_C4B_T2F");
    static_assert(sizeof(Quad) == 96, "quad layout must match ccV3F_C4B_T2F_Quad");

    // NDC margin: ~2.7 px on a 1080 px axis. Far larger than float rounding differences
    // between this code and the GPU, so a dropped quad is outside by a safe distance.
    inline constexpr float kMargin = 0.005f;
    inline constexpr uint32_t kMaxQuads = 16383; // GLushort indices: 4 * 16383 < 65536

    struct Options {
        bool dropHidden = true;
        bool dropOffscreen = true;
        bool dropTransparent = false;
    };

    // Column-major 4x4 (OpenGL / kazmath order): clip = M * (x, y, z, 1).
    inline bool isAffine(float const* m) {
        return m[3] == 0.f && m[7] == 0.f && m[11] == 0.f && m[15] == 1.f;
    }

    inline void writeQuadIndices(uint16_t* out, uint32_t local) {
        uint16_t base = static_cast<uint16_t>(local * 4);
        out[0] = base;
        out[1] = static_cast<uint16_t>(base + 1);
        out[2] = static_cast<uint16_t>(base + 2);
        out[3] = static_cast<uint16_t>(base + 3);
        out[4] = static_cast<uint16_t>(base + 2);
        out[5] = static_cast<uint16_t>(base + 1);
    }

    // Reference implementation. Returns true if the quad must be kept.
    inline bool keepQuadScalar(Quad const& q, float const* m, bool affine, Options opt) {
        Vertex const* v[4] = {&q.tl, &q.bl, &q.tr, &q.br};
        if (opt.dropHidden) {
            bool same = true;
            for (int i = 1; i < 4; i++) {
                if (!(v[i]->x == v[0]->x && v[i]->y == v[0]->y && v[i]->z == v[0]->z)) { same = false; break; }
            }
            if (same) return false;
        }
        if (opt.dropTransparent) {
            uint32_t c[4];
            for (int i = 0; i < 4; i++) std::memcpy(&c[i], &v[i]->r, 4);
            if ((c[0] | c[1] | c[2] | c[3]) == 0) return false;
        }
        if (!opt.dropOffscreen) return true;
        float minX = 0, maxX = 0, minY = 0, maxY = 0;
        for (int i = 0; i < 4; i++) {
            float x = v[i]->x, y = v[i]->y, z = v[i]->z;
            float cx = m[0] * x + m[4] * y + m[8] * z + m[12];
            float cy = m[1] * x + m[5] * y + m[9] * z + m[13];
            if (!affine) {
                float cw = m[3] * x + m[7] * y + m[11] * z + m[15];
                if (!(cw > 1e-6f)) return true; // crosses or behind the eye plane: keep
                cx /= cw;
                cy /= cw;
            }
            if (!std::isfinite(cx) || !std::isfinite(cy)) return true;
            if (i == 0) { minX = maxX = cx; minY = maxY = cy; }
            else {
                minX = std::fmin(minX, cx); maxX = std::fmax(maxX, cx);
                minY = std::fmin(minY, cy); maxY = std::fmax(maxY, cy);
            }
        }
        float lo = -1.f - kMargin, hi = 1.f + kMargin;
        bool outside = maxX < lo || minX > hi || maxY < lo || minY > hi;
        return !outside;
    }

    inline uint32_t scanScalar(Quad const* quads, uint32_t first, uint32_t count, float const* m,
                               Options opt, uint16_t* out) {
        bool affine = isAffine(m);
        uint32_t kept = 0;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t local = first + i;
            if (keepQuadScalar(quads[local], m, affine, opt)) {
                writeQuadIndices(out + kept * 6, local);
                kept++;
            }
        }
        return kept;
    }

#if AXIOM_HAS_NEON
    // NEON path for the common affine case (GD's 2D camera, including rotation and zoom).
    // One quad per iteration: the four corners are processed as one float32x4 per axis.
    inline uint32_t scanNeonAffine(Quad const* quads, uint32_t first, uint32_t count, float const* m,
                                   Options opt, uint16_t* out) {
        float32x4_t const lo = vdupq_n_f32(-1.f - kMargin);
        float32x4_t const hi = vdupq_n_f32(1.f + kMargin);
        uint32_t kept = 0;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t local = first + i;
            float const* f = reinterpret_cast<float const*>(&quads[local]);
            // 24 floats: per vertex [x y z rgba u v]
            float32x4_t f0 = vld1q_f32(f + 0);  // x0 y0 z0 c0
            float32x4_t f1 = vld1q_f32(f + 4);  // u0 v0 x1 y1
            float32x4_t f2 = vld1q_f32(f + 8);  // z1 c1 u1 v1
            float32x4_t f3 = vld1q_f32(f + 12); // x2 y2 z2 c2
            float32x4_t f4 = vld1q_f32(f + 16); // u2 v2 x3 y3
            float32x4_t f5 = vld1q_f32(f + 20); // z3 c3 u3 v3
            float32x4_t t0 = vcombine_f32(vget_low_f32(f0), vget_high_f32(f1)); // x0 y0 x1 y1
            float32x4_t t1 = vcombine_f32(vget_low_f32(f3), vget_high_f32(f4)); // x2 y2 x3 y3
            float32x4_t xs = vuzp1q_f32(t0, t1);
            float32x4_t ys = vuzp2q_f32(t0, t1);
            float32x4_t u0 = vcombine_f32(vget_high_f32(f0), vget_low_f32(f2)); // z0 c0 z1 c1
            float32x4_t u1 = vcombine_f32(vget_high_f32(f3), vget_low_f32(f5)); // z2 c2 z3 c3
            float32x4_t zs = vuzp1q_f32(u0, u1);

            bool keep = true;
            if (opt.dropHidden) {
                uint32x4_t sx = vceqq_f32(xs, vdupq_laneq_f32(xs, 0));
                uint32x4_t sy = vceqq_f32(ys, vdupq_laneq_f32(ys, 0));
                uint32x4_t sz = vceqq_f32(zs, vdupq_laneq_f32(zs, 0));
                if (vminvq_u32(vandq_u32(vandq_u32(sx, sy), sz)) == 0xffffffffu) keep = false;
            }
            if (keep && opt.dropTransparent) {
                uint32x4_t cs = vreinterpretq_u32_f32(vuzp2q_f32(u0, u1));  // c0 c1 c2 c3
                if (vmaxvq_u32(cs) == 0) keep = false;
            }
            if (keep && opt.dropOffscreen) {
                float32x4_t cx = vdupq_n_f32(m[12]);
                cx = vmlaq_n_f32(cx, xs, m[0]);
                cx = vmlaq_n_f32(cx, ys, m[4]);
                cx = vmlaq_n_f32(cx, zs, m[8]);
                float32x4_t cy = vdupq_n_f32(m[13]);
                cy = vmlaq_n_f32(cy, xs, m[1]);
                cy = vmlaq_n_f32(cy, ys, m[5]);
                cy = vmlaq_n_f32(cy, zs, m[9]);
                // A lane is "beyond" an edge only if the comparison is true; NaN compares
                // false everywhere, so a NaN corner keeps the quad.
                uint32x4_t left = vcltq_f32(cx, lo), right = vcgtq_f32(cx, hi);
                uint32x4_t below = vcltq_f32(cy, lo), above = vcgtq_f32(cy, hi);
                bool outside = vminvq_u32(left) == 0xffffffffu || vminvq_u32(right) == 0xffffffffu
                    || vminvq_u32(below) == 0xffffffffu || vminvq_u32(above) == 0xffffffffu;
                if (outside) keep = false;
            }
            // Branch-free write: always store, advance only when kept.
            writeQuadIndices(out + kept * 6, local);
            kept += keep ? 1u : 0u;
        }
        return kept;
    }
#endif

    // Scans quads [first, first + count) of `quads`, writing 6 indices per kept quad (local to
    // quads[0]) into `out`, which must hold 6 * count + 6 entries. Returns the kept count.
    inline uint32_t scan(Quad const* quads, uint32_t first, uint32_t count, float const* m,
                         Options opt, uint16_t* out) {
#if AXIOM_HAS_NEON
        if (isAffine(m)) return scanNeonAffine(quads, first, count, m, opt, out);
#endif
        return scanScalar(quads, first, count, m, opt, out);
    }
}
