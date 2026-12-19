#pragma once
#include <mutex>
#include <string>
#include <vector>

namespace axiom {
    // Buffered diagnostic output. Lines are collected from any thread and written to disk
    // by a worker, so the game thread never does file I/O for diagnostics.
    class Diagnostics {
    public:
        static Diagnostics& get();
        void init(std::string saveDir);   // main thread, at load
        void line(std::string text);       // any thread; dropped when logging is off
        void sessionReport(std::string const& label, std::string const& text); // worker thread
        void flush();                      // queues a write on a worker
        std::string const& saveDir() const { return m_saveDir; }

    private:
        Diagnostics() = default;
        void writePending(); // worker thread
        std::mutex m_mutex;
        std::vector<std::string> m_pending;
        std::string m_saveDir;
        std::mutex m_fileMutex;
    };
}
