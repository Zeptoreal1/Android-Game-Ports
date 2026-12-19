#include "Profiler.hpp"
#include "Config.hpp"

#include <Geode/Geode.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>

using namespace geode::prelude;

namespace axiom {
    Profiler& Profiler::get() {
        static Profiler p;
        return p;
    }

    char const* zoneName(Zone z) {
        static constexpr char const* names[kZoneCount] = {
            "commands", "move step", "move", "rotate", "transform", "area", "follow", "adv follow",
            "player follow", "dynamic", "items", "enter fx",
            "collisions", "collision blocks", "camera", "particles", "shader", "colors",
        };
        int i = int(z);
        return i >= 0 && i < kZoneCount ? names[i] : "?";
    }
}

using namespace axiom;

// Pure timing wrappers: each calls the original exactly once with the original arguments
// and returns its result. Nothing about trigger evaluation order or state is touched.
#define AXIOM_ZONE(zone) \
    std::optional<Profiler::Scope> axiomScope; \
    if (Profiler::get().on()) axiomScope.emplace(Profiler::get(), zone)

class $modify(AxiomZoneLayer, GJBaseGameLayer) {
    void processCommands(float dt, bool isHalfTick, bool isLastTick) {
        AXIOM_ZONE(Zone::Commands);
        GJBaseGameLayer::processCommands(dt, isHalfTick, isLastTick);
    }
    void processMoveActionsStep(float dt, bool visibleFrame) {
        AXIOM_ZONE(Zone::MoveStep);
        GJBaseGameLayer::processMoveActionsStep(dt, visibleFrame);
    }
    void processMoveActions() {
        AXIOM_ZONE(Zone::Move);
        GJBaseGameLayer::processMoveActions();
    }
    void processRotationActions() {
        AXIOM_ZONE(Zone::Rotate);
        GJBaseGameLayer::processRotationActions();
    }
    void processTransformActions(bool visibleFrame) {
        AXIOM_ZONE(Zone::Transform);
        GJBaseGameLayer::processTransformActions(visibleFrame);
    }
    void processAreaActions(float dt, bool visibleFrame) {
        AXIOM_ZONE(Zone::Area);
        GJBaseGameLayer::processAreaActions(dt, visibleFrame);
    }
    void processFollowActions() {
        AXIOM_ZONE(Zone::Follow);
        GJBaseGameLayer::processFollowActions();
    }
    void processAdvancedFollowActions(float dt) {
        AXIOM_ZONE(Zone::AdvFollow);
        GJBaseGameLayer::processAdvancedFollowActions(dt);
    }
    void processPlayerFollowActions(float dt) {
        AXIOM_ZONE(Zone::PlayerFollow);
        GJBaseGameLayer::processPlayerFollowActions(dt);
    }
    void processDynamicObjectActions(int type, float dt) {
        AXIOM_ZONE(Zone::Dynamic);
        GJBaseGameLayer::processDynamicObjectActions(type, dt);
    }
    void processItems() {
        AXIOM_ZONE(Zone::Items);
        GJBaseGameLayer::processItems();
    }
    void updateEnterEffects(float dt) {
        AXIOM_ZONE(Zone::EnterEffects);
        GJBaseGameLayer::updateEnterEffects(dt);
    }
    int checkCollisions(PlayerObject* player, float dt, bool ignoreDamage) {
        AXIOM_ZONE(Zone::Collisions);
        return GJBaseGameLayer::checkCollisions(player, dt, ignoreDamage);
    }
    void updateCollisionBlocks() {
        AXIOM_ZONE(Zone::CollisionBlocks);
        GJBaseGameLayer::updateCollisionBlocks();
    }
    void updateCamera(float dt) {
        AXIOM_ZONE(Zone::Camera);
        GJBaseGameLayer::updateCamera(dt);
    }
    void updateParticles(float dt) {
        AXIOM_ZONE(Zone::Particles);
        GJBaseGameLayer::updateParticles(dt);
    }
    void updateShaderLayer(float dt) {
        AXIOM_ZONE(Zone::Shader);
        GJBaseGameLayer::updateShaderLayer(dt);
    }
    void updateLevelColors() {
        AXIOM_ZONE(Zone::LevelColors);
        GJBaseGameLayer::updateLevelColors();
    }
};
