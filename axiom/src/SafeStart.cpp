#include "SafeStart.hpp"
#include "Clock.hpp"

#include <Geode/loader/Log.hpp>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>

using namespace geode::prelude;

namespace axiom {
    namespace {
        constexpr char const* kBuild = "v0.3.0-beta.16";
        constexpr SafeFeature kOrder[] = {SafeRender, SafeGpuTimer, SafeFastFormat, SafeProfiler, SafePacing, SafeTriggers};
        char const* featureName(SafeFeature f) {
            switch (f) {
                case SafeRender: return "Rendering optimization";
                case SafeGpuTimer: return "GPU timer";
                case SafeFastFormat: return "Memory optimization";
                case SafeProfiler: return "Trigger profiler";
                case SafePacing: return "Frame pacing";
                case SafeTriggers: return "Trigger optimization";
                default: return "?";
            }
        }
    }

    SafeStart& SafeStart::get() {
        static SafeStart s;
        return s;
    }

    std::string SafeStart::describeDisabled() const {
        std::string out;
        for (auto f : kOrder) {
            if (m_disabled & f) out += (out.empty() ? "" : ", ") + std::string(featureName(f));
        }
        return out.empty() ? "none" : out;
    }

    void SafeStart::write() {
        if (m_path.empty()) return;
        char buf[64];
        int len = std::snprintf(buf, sizeof(buf), "%d %u %s\n", m_armed ? 1 : 0, m_disabled, kBuild);
        int fd = ::open(m_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
        if (fd < 0) return;
        if (len > 0) (void)!::write(fd, buf, size_t(len));
        ::fsync(fd); // must survive the process being killed right after
        ::close(fd);
    }

    void SafeStart::load(std::string const& saveDir) {
        m_path = saveDir + "/safe-start.txt";
        int armed = 0;
        unsigned disabled = 0;
        char build[32] = {};
        if (FILE* f = std::fopen(m_path.c_str(), "r")) {
            if (std::fscanf(f, "%d %u %31s", &armed, &disabled, build) < 2) { armed = 0; disabled = 0; }
            std::fclose(f);
        }
        // A freeze recorded by another Axiom version says nothing about this one.
        if (std::strcmp(build, kBuild) != 0) {
            if (armed || disabled) log::info("Axiom: freeze recovery state from {} cleared for {}", build[0] ? build : "an older build", kBuild);
            armed = 0;
            disabled = 0;
        }
        m_disabled = disabled & SafeAll;
        if (armed) {
            // First freeze: every optimization that changes rendering or replaces game code
            // goes off at once, so one freeze is enough to get a working game back. Second
            // freeze: frame pacing too. After that only measurement is left.
            constexpr uint32_t kFirst = SafeRender | SafeGpuTimer | SafeFastFormat | SafeProfiler | SafeTriggers;
            uint32_t before = m_disabled;
            if ((m_disabled & kFirst) != kFirst) m_disabled |= kFirst;
            else m_disabled |= SafePacing;
            if (m_disabled != before) {
                m_notice = fmt::format("Axiom: the last level froze or crashed, so these are now off: {}", describeDisabled());
            }
            else {
                m_notice = "Axiom: the last level froze again with every optimization off. Try disabling Axiom to check another mod.";
            }
            log::warn("{} (off: {})", m_notice, describeDisabled());
        }
        else if (m_disabled) {
            log::info("Axiom: features off after an earlier freeze: {}", describeDisabled());
        }
        m_armed = false;
        write();
    }

    void SafeStart::arm() {
        m_armedAt = nowNs();
        if (m_armed) return;
        m_armed = true;
        write();
    }

    void SafeStart::disarm() {
        if (!m_armed) return;
        m_armed = false;
        write();
    }

    void SafeStart::tick(int64_t now, bool inLevel) {
        if (m_armed && inLevel && now - m_armedAt > 20'000'000'000LL) disarm();
    }

    void SafeStart::clear() {
        m_disabled = 0;
        write();
        log::info("Axiom: freeze recovery reset, all features allowed again");
    }

    std::string SafeStart::takeNotice() {
        return std::move(m_notice);
    }
}
