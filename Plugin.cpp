#include <F4SE/Impl/PCH.h>
#include <F4SE/API.h>
#include <F4SE/Interfaces.h>
#include <F4SE/Version.h>
#include <RE/B/BSAnimationGraphManager.h>
#include <RE/B/bhkWorldM.h>
#include <RE/H/hknpBSWorld.h>
#include <RE/T/TESObjectCELL.h>
#include <cmath>
#include <unordered_set>
#include <vector>
#include "VMBridge.h"

// These gameplay layouts are specific to the classic executable.
static bool supported(const F4SE::QueryInterface* api)
{
    return api && !api->IsEditor() && api->RuntimeVersion() == F4SE::RUNTIME_1_10_163;
}

extern "C" __declspec(dllexport) bool F4SEPlugin_Query(const F4SE::QueryInterface* api, F4SE::PluginInfo* info)
{
    *info = { F4SE::PluginInfo::kVersion, "ALE_Batch", 6 };
    return supported(api);
}

bool StartPlugin();

extern "C" __declspec(dllexport) bool F4SEPlugin_Load(const F4SE::LoadInterface* api)
{
    if (!supported(api)) return false;
    F4SE::Init(api, F4SE::InitInfo{ .log = false, .hook = false });
    return StartPlugin();
}


std::uintptr_t ExecutableBase()
{
    return REX::FModule::GetExecutingModule().GetBaseAddress();
}

void QueueTask(std::function<void()> task)
{
    F4SE::GetTaskInterface()->AddTask(std::move(task));
}

BodyShift ShiftRagdoll(void* manager, void* cell, const float (&from)[3], const float (&to)[3])
{
    // Same lifetime and lock order as CommonLibF4 Actor::IsInRagdollState.
    // GetRagdolls releases the graph lock before we acquire the world lock.
    const auto systems = static_cast<RE::BSAnimationGraphManager*>(manager)->GetRagdolls();
    if (systems.empty()) return {"no-ragdoll"};
    // Address Library 1326073 matches the cell lookup used during graph rebind.
    auto* wrapper = static_cast<RE::TESObjectCELL*>(cell)->GetbhkWorld();
    RE::hkRefPtr<RE::hknpBSWorld> owner{wrapper ? wrapper->GetWorld() : nullptr};
    auto* world = owner.get();
    if (!world) return {"no-physics-world"};

    struct Target {
        std::uint32_t id;
        RE::hkTransformf transform;
    };
    std::vector<Target> targets;
    std::unordered_set<std::uint32_t> seen;
    constexpr float scale = RE::bhkWorld::GetWorldScale();
    RE::BSAutoWriteLock lock{world->m_worldLock};
    bool dynamic = false;
    bool atSource = false;
    for (const auto& system : systems) {
        if (system->m_world.get() != owner.get()) return {"world-changed"};
        for (const auto id : system->m_bodyIds) {
            if (!seen.insert(id.m_value).second) continue;
            const auto* body = world->GetBody(id);
            if (!body || body->m_id.m_value != id.m_value) return {"invalid-body"};
            if (!body->m_flags.any(RE::hknpCollisionFlags::kIsDynamic)) return {"static-body"};
            dynamic |= !body->m_flags.any(RE::hknpCollisionFlags::kIsKeyframed);
            auto pose = body->m_transform;
            float start2 = 0, goal2 = 0;
            for (int axis = 0; axis < 3; ++axis) {
                float& p = pose.m_translation[axis];
                const float a = p - from[axis] * scale;
                const float b = p - to[axis] * scale;
                start2 += a * a;
                goal2 += b * b;
                p += (to[axis] - from[axis]) * scale;
                if (!std::isfinite(p)) return {"invalid-pose"};
            }
            // A graph that already arrived must not receive the displacement twice.
            if (start2 < goal2 && start2 <= (100 * scale) * (100 * scale)) atSource = true;
            targets.push_back({id.m_value, pose});
        }
    }
    if (!dynamic) return {"no-dynamic-body"};
    if (!atSource) return {"physics-not-at-source"};

    // Classic 1.10.163 only. Address Library 178085 (bhkNPCollisionObject::
    // SetTransform), RVA 01D80350, calls 01D6CED0 at 01D803B2 with the NP
    // world, body ID by value, aligned transform and mode 1. Use the engine
    // dispatcher so deferred physics updates follow the game's command path.
    using SetTransform = void (*)(RE::hknpWorld*, std::uint32_t, const RE::hkTransformf*, std::uint32_t);
    static const auto setTransform = reinterpret_cast<SetTransform>(ExecutableBase() + 0x01D6CED0);
    for (const auto& target : targets) setTransform(owner.get(), target.id, &target.transform, 1);
    return {"submitted", static_cast<std::uint32_t>(targets.size())};
}

// OG's SDK calls this same VM pointer VirtualMachine. Keep its typed
// NativeFunction bindings and latent result ownership on the SDK side.
static bool RegisterVM(RE::BSScript::IVirtualMachine* vm)
{
    return BindFunctions(reinterpret_cast<VirtualMachine*>(vm));
}

bool StartPlugin()
{
    const auto papyrus = F4SE::GetPapyrusInterface();
    return F4SE::GetTaskInterface() && papyrus && papyrus->Register(RegisterVM);
}
