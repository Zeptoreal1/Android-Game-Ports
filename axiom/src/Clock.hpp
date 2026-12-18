#pragma once
#include <cstdint>
#include <time.h>

namespace axiom {
    // Monotonic clock in nanoseconds. Uses the vDSO on Android, so it costs tens of ns.
    inline int64_t nowNs() {
        timespec ts;
        clock_gettime(CLOCK_MONOTONIC, &ts);
        return int64_t(ts.tv_sec) * 1'000'000'000LL + ts.tv_nsec;
    }
    inline double nsToMs(int64_t ns) { return double(ns) / 1'000'000.0; }
}
