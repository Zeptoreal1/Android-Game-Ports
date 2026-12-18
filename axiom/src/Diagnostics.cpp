#include "Diagnostics.hpp"
#include "Config.hpp"
#include "WorkerPool.hpp"

#include <Geode/loader/Log.hpp>
#include <cctype>
#include <ctime>
#include <fmt/format.h>
#include <fstream>
#include <sys/stat.h>

using namespace geode::prelude;

namespace axiom {
    Diagnostics& Diagnostics::get() {
        static auto* d = new Diagnostics();
        return *d;
    }

    void Diagnostics::init(std::string saveDir) {
        m_saveDir = std::move(saveDir);
        mkdir(m_saveDir.c_str(), 0755);
        mkdir((m_saveDir + "/sessions").c_str(), 0755);
    }

    static std::string timestamp(char const* format) {
        std::time_t t = std::time(nullptr);
        std::tm tm{};
        localtime_r(&t, &tm);
        char buf[64];
        std::strftime(buf, sizeof(buf), format, &tm);
        return buf;
    }

    void Diagnostics::line(std::string text) {
        if (!Config::get().logging) return;
        std::lock_guard lock(m_mutex);
        if (m_pending.size() > 4096) return; // bounded; never grow without limit
        m_pending.push_back(timestamp("%H:%M:%S ") + text);
    }

    void Diagnostics::flush() {
        {
            std::lock_guard lock(m_mutex);
            if (m_pending.empty()) return;
        }
        WorkerPool::get().submit([this] { writePending(); });
    }

    void Diagnostics::writePending() {
        std::vector<std::string> lines;
        {
            std::lock_guard lock(m_mutex);
            lines.swap(m_pending);
        }
        if (lines.empty() || m_saveDir.empty()) return;
        std::lock_guard fileLock(m_fileMutex);
        auto path = m_saveDir + "/diagnostics.log";
        struct stat st{};
        if (stat(path.c_str(), &st) == 0 && st.st_size > 2 * 1024 * 1024) {
            std::rename(path.c_str(), (m_saveDir + "/diagnostics.old.log").c_str());
        }
        std::ofstream out(path, std::ios::app);
        for (auto const& l : lines) out << l << '\n';
    }

    void Diagnostics::sessionReport(std::string const& label, std::string const& text) {
        if (!Config::get().logging || m_saveDir.empty()) return;
        std::string safe;
        for (char c : label) {
            safe += (std::isalnum(static_cast<unsigned char>(c)) || c == '-') ? c : '_';
            if (safe.size() >= 40) break;
        }
        std::lock_guard fileLock(m_fileMutex);
        auto path = fmt::format("{}/sessions/{}-{}.txt", m_saveDir, timestamp("%Y%m%d-%H%M%S"), safe);
        std::ofstream out(path);
        out << text;
        log::info("Axiom: session report written to {}", path);
    }
}
