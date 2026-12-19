// Unit tests for src/BatchCull.hpp. Build natively (scalar path) and for aarch64 under
// qemu (NEON path): see tests/run-tests.sh.
#include "../src/BatchCull.hpp"
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

using namespace axiom::cull;

static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; if (g_fail < 20) { std::printf("FAIL %s:%d: ", __FILE__, __LINE__); std::printf(__VA_ARGS__); std::printf("\n"); } } } while (0)

// Column-major multiply r = a * b
static void mul(float* r, float const* a, float const* b) {
    float t[16];
    for (int c = 0; c < 4; c++) for (int rr = 0; rr < 4; rr++) {
        float s = 0; for (int k = 0; k < 4; k++) s += a[k * 4 + rr] * b[c * 4 + k];
        t[c * 4 + rr] = s;
    }
    std::memcpy(r, t, sizeof t);
}

static void ortho(float* m, float w, float h) {
    // cocos2d 2D projection: glOrtho(0, w, 0, h, -1024, 1024)
    std::memset(m, 0, 64);
    m[0] = 2.f / w; m[5] = 2.f / h; m[10] = -2.f / 2048.f; m[12] = -1.f; m[13] = -1.f; m[15] = 1.f;
}

static void modelview(float* m, float angle, float scale, float tx, float ty, bool flipX) {
    std::memset(m, 0, 64);
    float c = std::cos(angle) * scale, s = std::sin(angle) * scale;
    m[0] = flipX ? -c : c; m[1] = s; m[4] = -s; m[5] = c; m[10] = 1; m[12] = tx; m[13] = ty; m[15] = 1;
}

// Ground truth in double: is the quad provably outside one clip edge (no fragment)?
static bool trulyOutside(Quad const& q, float const* m, double slack) {
    Vertex const* v[4] = {&q.tl, &q.bl, &q.tr, &q.br};
    double minX = 1e300, maxX = -1e300, minY = 1e300, maxY = -1e300;
    for (auto p : v) {
        double x = p->x, y = p->y, z = p->z;
        double cx = m[0] * x + m[4] * y + m[8] * z + m[12];
        double cy = m[1] * x + m[5] * y + m[9] * z + m[13];
        double cw = m[3] * x + m[7] * y + m[11] * z + m[15];
        if (!(cw > 0) || !std::isfinite(cx) || !std::isfinite(cy)) return false;
        cx /= cw; cy /= cw;
        minX = std::min(minX, cx); maxX = std::max(maxX, cx);
        minY = std::min(minY, cy); maxY = std::max(maxY, cy);
    }
    return maxX < -1 - slack || minX > 1 + slack || maxY < -1 - slack || minY > 1 + slack;
}

static bool hidden(Quad const& q) {
    Vertex const* v[4] = {&q.tl, &q.bl, &q.tr, &q.br};
    for (int i = 1; i < 4; i++) if (!(v[i]->x == v[0]->x && v[i]->y == v[0]->y && v[i]->z == v[0]->z)) return false;
    return true;
}

static Quad makeQuad(std::mt19937& rng, float range) {
    std::uniform_real_distribution<float> pos(-range, range), size(0.5f, 400.f), ang(0, 6.2831853f);
    std::uniform_int_distribution<int> kind(0, 99);
    Quad q{};
    int k = kind(rng);
    float cx = pos(rng), cy = pos(rng);
    if (k < 8) { // GD hidden object: all corners collapsed
        q.tl.x = q.bl.x = q.tr.x = q.br.x = (k < 4) ? 0.f : cx;
        q.tl.y = q.bl.y = q.tr.y = q.br.y = (k < 4) ? 0.f : cy;
    } else if (k < 10) { // NaN corner must always be kept
        q.tl.x = cx; q.tl.y = std::nanf(""); q.bl = q.tr = q.br = q.tl; q.bl.x += 1;
    } else {
        float w = size(rng), h = size(rng), a = ang(rng);
        float c = std::cos(a), s = std::sin(a);
        auto corner = [&](float dx, float dy, Vertex& v) { v.x = cx + dx * c - dy * s; v.y = cy + dx * s + dy * c; v.z = (k % 7 == 0) ? 3.f : 0.f; };
        corner(-w / 2, h / 2, q.tl); corner(-w / 2, -h / 2, q.bl); corner(w / 2, h / 2, q.tr); corner(w / 2, -h / 2, q.br);
    }
    q.tl.u = 0.1f; q.br.v = 0.9f;
    if (k < 10 || k >= 20) q.tl.a = 255;  // 10..19: fully transparent (all colours 0)
    if (k >= 20 && k < 25) { q.br.a = 0; q.tl.a = 0; q.bl.r = 1; }  // one non-zero byte: visible
    return q;
}

static void runCase(std::mt19937& rng, float const* mvp, uint32_t n, float range, Options opt, size_t& dropped, size_t& total) {
    std::vector<Quad> quads(n + 7);
    for (auto& q : quads) q = makeQuad(rng, range);
    uint32_t first = 7; // non-zero offset like drawNumberOfQuads(n, start)
    std::vector<uint16_t> a(6 * n + 6), b(6 * n + 6);
    uint32_t ka = scanScalar(quads.data(), first, n, mvp, opt, a.data());
    uint32_t kb = scan(quads.data(), first, n, mvp, opt, b.data());

    // 1. Safety: every dropped quad is hidden (when allowed) or truly outside in double.
    std::vector<char> keptA(n + first + 1, 0), keptB(n + first + 1, 0);
    for (uint32_t i = 0; i < ka; i++) {
        uint16_t base = a[i * 6];
        CHECK(base % 4 == 0, "index base");
        CHECK(a[i * 6 + 1] == base + 1 && a[i * 6 + 2] == base + 2 && a[i * 6 + 3] == base + 3 && a[i * 6 + 4] == base + 2 && a[i * 6 + 5] == base + 1, "index pattern");
        if (i) CHECK(a[i * 6] > a[(i - 1) * 6], "order preserved");
        keptA[base / 4] = 1;
    }
    for (uint32_t i = 0; i < kb; i++) keptB[b[i * 6] / 4] = 1;
    for (uint32_t i = first; i < first + n; i++) {
        Quad const& q = quads[i];
        for (int which = 0; which < 2; which++) {
            bool kept = which ? keptB[i] : keptA[i];
            if (!kept) {
                uint32_t cz = 0;
                for (Vertex const* v : {&q.tl, &q.bl, &q.tr, &q.br}) cz |= uint32_t(v->r) | v->g | v->b | v->a;
                bool ok = (opt.dropTransparent && cz == 0) || (opt.dropHidden && hidden(q)) || (opt.dropOffscreen && trulyOutside(q, mvp, kMargin * 0.5));
                CHECK(ok, "%s dropped a quad that may be visible (quad %u)", which ? "fast path" : "scalar", i);
            }
        }
        // 2. Scalar and fast path agree except for quads within float noise of the margin.
        if (keptA[i] != keptB[i]) {
            bool nearEdge = !trulyOutside(q, mvp, kMargin + 1e-4) && trulyOutside(q, mvp, kMargin - 1e-4);
            CHECK(nearEdge, "paths disagree away from the margin (quad %u)", i);
        }
    }
    dropped += n - kb;
    total += n;
}

int main() {
    std::mt19937 rng(12345);
    size_t dropped = 0, total = 0;
    float proj[16], mv[16], mvp[16];
    for (int iter = 0; iter < 400; iter++) {
        std::uniform_real_distribution<float> ang(-3.2f, 3.2f), zoom(0.3f, 3.f), t(-3000, 3000);
        ortho(proj, 1920, 1080);
        modelview(mv, iter % 3 == 0 ? 0.f : ang(rng), zoom(rng), t(rng), t(rng), iter % 5 == 0);
        mul(mvp, proj, mv);
        Options opt{iter % 4 != 1, iter % 4 != 2, iter % 3 == 0};
        runCase(rng, mvp, 1 + (iter * 97) % kMaxQuads, 6000.f, opt, dropped, total);
    }
    // Non-affine (perspective) matrix goes through the scalar path and keeps w <= 0 quads.
    for (int iter = 0; iter < 40; iter++) {
        ortho(proj, 1920, 1080);
        float persp[16] = {1,0,0,0, 0,1,0,0, 0,0,1,0.0004f, 0,0,0,1};
        mul(proj, proj, persp);
        modelview(mv, 0.3f * iter, 1.f, 100, 50, false);
        mul(mvp, proj, mv);
        runCase(rng, mvp, 3000, 6000.f, Options{}, dropped, total);
    }
    // Degenerate: empty scan.
    uint16_t dummy[6];
    CHECK(scan(nullptr, 0, 0, mvp, Options{}, dummy) == 0, "empty scan");

    std::printf("%s path, %zu quads scanned, %zu dropped (%.1f%%), %d failures\n",
        AXIOM_HAS_NEON ? "NEON" : "scalar", total, dropped, 100.0 * double(dropped) / double(total), g_fail);
    return g_fail ? 1 : 0;
}
