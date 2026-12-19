#include "Device.hpp"
#include "Clock.hpp"
#include "WorkerPool.hpp"

#include <Geode/loader/Log.hpp>
#include <GLES2/gl2.h>
#include <dlfcn.h>
#include <fmt/format.h>
#include <fstream>
#include <map>
#include <sstream>
#include <unistd.h>

using namespace geode::prelude;

namespace axiom {
    char const* DeviceSnapshot::thermalLabel() const {
        switch (thermalStatus) {
            case -2: return "unavailable";
            case -1: return "error";
            case 0: return "none";
            case 1: return "light";
            case 2: return "moderate";
            case 3: return "severe";
            case 4: return "critical";
            case 5: return "emergency";
            case 6: return "shutdown";
            default: return "unknown";
        }
    }

    std::string DeviceSnapshot::summary() const {
        return fmt::format(
            "GPU {} / {} / {}; Mali {}; ext: timer_query {}, map_buffer_range {}, vao {}, instancing {}; "
            "CPU {}; display {:.0f} Hz (max {:.0f} Hz); thermal {} (headroom {:.2f}); RSS {:.1f} MB",
            glVendor, glRenderer, glVersion, isMali ? "yes" : "no", hasTimerQuery, hasMapBufferRange, hasVAO,
            hasInstancing, cpuTopology, displayRefresh, displayMaxRefresh, thermalLabel(), thermalHeadroom,
            rssBytes / (1024.0 * 1024.0));
    }

    Device& Device::get() {
        static auto* d = new Device();
        return *d;
    }

    static std::string glStr(GLenum e) {
        auto s = reinterpret_cast<char const*>(glGetString(e));
        return s ? s : "";
    }

    void Device::queryGL(bool force) {
        if (m_glDone && !force) return;
        m_glDone = true;
        auto ext = glStr(GL_EXTENSIONS);
        auto has = [&](char const* name) { return ext.find(name) != std::string::npos; };
        auto version = glStr(GL_VERSION);
        bool es3 = version.find("OpenGL ES 3") != std::string::npos;
        std::lock_guard lock(m_mutex);
        m_snap.glVendor = glStr(GL_VENDOR);
        m_snap.glRenderer = glStr(GL_RENDERER);
        m_snap.glVersion = version;
        m_snap.isMali = m_snap.glRenderer.find("Mali") != std::string::npos;
        m_snap.hasTimerQuery = has("GL_EXT_disjoint_timer_query");
        m_timerQuery = m_snap.hasTimerQuery;
        m_snap.hasMapBufferRange = es3 || has("GL_EXT_map_buffer_range");
        m_snap.hasVAO = es3 || has("GL_OES_vertex_array_object");
        m_snap.hasInstancing = es3 || has("GL_EXT_instanced_arrays");
        log::info("Axiom: GL {} | {} | {} | Mali: {}", m_snap.glVendor, m_snap.glRenderer, version, m_snap.isMali);
    }

    void Device::setDisplayRefresh(float current, float max) {
        std::lock_guard lock(m_mutex);
        m_snap.displayRefresh = current;
        m_snap.displayMaxRefresh = max;
    }

    void Device::maybeSample(int64_t now) {
        if (now - m_lastSample < 2'000'000'000LL) return;
        if (m_sampleQueued.exchange(true)) return;
        m_lastSample = now;
        if (!WorkerPool::get().submit([this] { sampleNow(); m_sampleQueued = false; })) {
            m_sampleQueued = false;
        }
    }

    void Device::readCpuTopology() {
        // Group cores by max frequency and ARM part number, e.g. "6x Cortex-A55 2000 MHz + 2x Cortex-A76 2200 MHz".
        std::map<int, std::string> partByCpu;
        {
            std::ifstream cpuinfo("/proc/cpuinfo");
            std::string line;
            int cpu = -1;
            while (std::getline(cpuinfo, line)) {
                if (line.rfind("processor", 0) == 0) {
                    auto p = line.find(':');
                    if (p != std::string::npos) cpu = std::atoi(line.c_str() + p + 1);
                }
                else if (line.rfind("CPU part", 0) == 0 && cpu >= 0) {
                    auto p = line.find(':');
                    if (p == std::string::npos) continue;
                    auto part = std::strtol(line.c_str() + p + 1, nullptr, 16);
                    char const* name = part == 0xd05 ? "Cortex-A55" : part == 0xd0b ? "Cortex-A76"
                        : part == 0xd03 ? "Cortex-A53" : part == 0xd41 ? "Cortex-A78" : part == 0xd46 ? "Cortex-A510"
                        : part == 0xd47 ? "Cortex-A710" : nullptr;
                    partByCpu[cpu] = name ? name : fmt::format("part 0x{:x}", part);
                }
            }
        }
        std::map<std::pair<std::string, int>, int> groups;
        long cpus = sysconf(_SC_NPROCESSORS_CONF);
        for (long i = 0; i < cpus && i < 32; i++) {
            std::ifstream f(fmt::format("/sys/devices/system/cpu/cpu{}/cpufreq/cpuinfo_max_freq", i));
            int khz = 0;
            f >> khz;
            groups[{partByCpu.count(int(i)) ? partByCpu[int(i)] : "core", khz / 1000}]++;
        }
        std::string out;
        for (auto const& [key, count] : groups) {
            if (!out.empty()) out += " + ";
            out += fmt::format("{}x {} {} MHz", count, key.first, key.second ? std::to_string(key.second) : "?");
        }
        std::lock_guard lock(m_mutex);
        m_snap.cpuTopology = out.empty() ? fmt::format("{} cores", cpus) : out;
    }

    void Device::sampleNow() {
        if (!m_cpuDone) {
            m_cpuDone = true;
            readCpuTopology();
        }

        // Thermal status through the NDK thermal API (Android 11+), loaded at runtime so
        // the mod still loads on older Android versions.
        using AcquireFn = void* (*)();
        using StatusFn = int (*)(void*);
        using HeadroomFn = float (*)(void*, int);
        static StatusFn getStatus = nullptr;
        static HeadroomFn getHeadroom = nullptr;
        if (!m_thermalTried) {
            m_thermalTried = true;
            if (auto lib = dlopen("libandroid.so", RTLD_NOW | RTLD_NOLOAD)) {
                auto acquire = reinterpret_cast<AcquireFn>(dlsym(lib, "AThermal_acquireManager"));
                getStatus = reinterpret_cast<StatusFn>(dlsym(lib, "AThermal_getCurrentThermalStatus"));
                getHeadroom = reinterpret_cast<HeadroomFn>(dlsym(lib, "AThermal_getThermalHeadroom"));
                if (acquire && getStatus) m_thermalManager = acquire();
            }
        }
        int status = -2;
        float headroom = -1;
        if (m_thermalManager && getStatus) {
            status = getStatus(m_thermalManager);
            if (getHeadroom) {
                float h = getHeadroom(m_thermalManager, 10);
                if (h == h) headroom = h; // NaN when called too often or unsupported
            }
        }

        int64_t rss = 0;
        {
            std::ifstream statm("/proc/self/statm");
            long size = 0, resident = 0;
            if (statm >> size >> resident) rss = int64_t(resident) * sysconf(_SC_PAGESIZE);
        }

        std::lock_guard lock(m_mutex);
        int prev = m_snap.thermalStatus;
        m_snap.thermalStatus = status;
        m_snap.thermalHeadroom = headroom;
        m_snap.rssBytes = rss;
        if (prev != status && prev != -2) {
            log::info("Axiom: thermal status {} -> {}", prev, status);
        }
    }

    DeviceSnapshot Device::snapshot() {
        std::lock_guard lock(m_mutex);
        return m_snap;
    }
}
