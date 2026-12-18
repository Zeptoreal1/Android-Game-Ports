#pragma once
#include <map>
#include <mutex>
#include <string>

namespace cocos2d { class CCArray; }

namespace axiom {
    // Trigger compatibility registry built from the running game itself rather than a
    // hand-written list:
    //  * every object ID GD 2.2091 knows comes from ObjectToolbox::m_allKeys, and IDs whose
    //    editor sprite is a trigger button ("edit_e...") are recorded with that sprite name;
    //  * every object a loaded level marks as a trigger (GameObject::m_isTrigger) is added
    //    too, so trigger IDs with other sprite names are still captured.
    // Axiom never changes, skips, merges or reorders trigger execution; the registry exists
    // so diagnostics can say which triggers a level uses and so the audit list is complete.
    class TriggerRegistry {
    public:
        static TriggerRegistry& get();
        void buildFromGame();                       // main thread, once
        struct Census { int triggers = 0; std::string text; };
        Census census(cocos2d::CCArray* objects);   // main thread, at level load
        size_t size();

    private:
        TriggerRegistry() = default;
        void save(); // queues a write on a worker
        struct Entry { std::string frame; bool fromToolbox = false; bool observed = false; };
        std::mutex m_mutex;
        std::map<int, Entry> m_entries;
        int m_totalKeys = 0;
        bool m_built = false;
        bool m_dirty = false;
    };
}
