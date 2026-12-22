#include <F4SE/Impl/PCH.h>
#include <F4SE/API.h>
#include <F4SE/Interfaces.h>
#include <F4SE/Version.h>
#include <RE/B/BSAnimationGraphManager.h>
#include <RE/B/bhkWorldM.h>
#include <RE/H/hknpBSWorld.h>
#include <RE/T/TESObjectCELL.h>
#include <RE/T/TESObjectREFR.h>
#include <RE/T/TESDataHandler.h>
#include <RE/T/TESFaction.h>
#include <RE/E/ExtraDataList.h>
#include <RE/E/ExtraLock.h>
#include <RE/B/BGSTerminal.h>
#include <RE/L/LOCK_LEVEL.h>
#include <RE/E/ExtraTeleport.h>
#include <RE/D/DoorTeleportData.h>
#include <RE/R/REFR_LOCK.h>
#include <cmath>
#include <unordered_set>
#include <vector>
#include "VMBridge.h"
#include <RE/T/TESFormUtil.h>
#include <RE/T/TESQuest.h>
#include <RE/B/BGSQuestObjective.h>
#include <RE/T/TESObjectCONT.h>
#include <RE/B/BGSInventoryList.h>
#include <RE/T/TESBoundObject.h>
#include <RE/B/BGSKeyword.h>
#include <RE/B/BGSListForm.h>
#include <RE/T/TESFullName.h>
#include <RE/A/AlchemyItem.h>
#include <RE/E/EffectSetting.h>

bool ApplyLabels(std::uint32_t language)
{
    struct Labels { std::string_view storage, remote, effect, title, objective; };
    static constexpr Labels labels[] = {
        {"眼球机 · 物资仓库", "眼球机遥控器", "打开眼球机后勤菜单", "眼球机 · 区域出入口", "查看附近可切换场景的门"},
        {"Eyebot · Storage", "Eyebot Remote", "Open the Eyebot menu", "Eyebot · Entrances and exits", "Find nearby doors to other areas"},
        {"Глазобот · Хранилище", "Пульт глазобота", "Открыть меню глазобота", "Глазобот · Входы и выходы", "Найти ближайшие двери в другие локации"}
    };
    auto* data = RE::TESDataHandler::GetSingleton();
    if (!data || language >= std::size(labels)) return false;
    constexpr auto mod = "AutoLootEyebot.esp";
    auto* bin = data->LookupForm<RE::TESObjectCONT>(0x801, mod);
    auto* remote = data->LookupForm<RE::AlchemyItem>(0x808, mod);
    auto* effect = data->LookupForm<RE::EffectSetting>(0x809, mod);
    auto* quest = data->LookupForm<RE::TESQuest>(0x80A, mod);
    auto* desc = data->LookupForm<RE::AlchemyItem>(0x811 + language, mod);
    if (!bin || !remote || !effect || !quest || !desc) return false;
    for (auto* objective : quest->objectives) {
        if (!objective || objective->index != 10) continue;
        const auto& t = labels[language];
        bin->fullName = t.storage;
        remote->fullName = t.remote;
        // DESC is read lazily from the same ESP. Keep the inventory form ID unchanged.
        remote->fileOffset = desc->fileOffset;
        remote->chunkOffset = desc->chunkOffset;
        remote->descriptionText = desc->descriptionText;
        effect->magicItemDescription = t.effect;
        quest->fullName = t.title;
        objective->displayText = t.objective;
        return true;
    }
    return false;
}

// These gameplay layouts are specific to the classic executable.
static bool supported(const F4SE::QueryInterface* api)
{
    return api && !api->IsEditor() && api->RuntimeVersion() == F4SE::RUNTIME_1_10_163;
}

extern "C" __declspec(dllexport) bool F4SEPlugin_Query(const F4SE::QueryInterface* api, F4SE::PluginInfo* info)
{
    *info = { F4SE::PluginInfo::kVersion, "ALE_Batch", 20 };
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

// Called synchronously on the game thread. No borrowed pointer survives the task.
float DoorRadiusUnits(float meters)
{
    return meters * RE::bhkWorld::GetWorldScaleInverse();
}

bool GuideMatch(void* object, bool door)
{
    auto* ref = static_cast<RE::TESObjectREFR*>(object);
    if (door) {
        auto* extra = ref->extraList ? ref->extraList->GetByType<RE::ExtraTeleport>() : nullptr;
        return extra && extra->teleportData && extra->teleportData->linkedDoor;
    }
    auto* base = ref->GetObjectReference();
    if (base && base->GetFormType() == RE::ENUM_FORM_ID::kTERM) {
        auto* terminal = static_cast<RE::BGSTerminal*>(base);
        if (terminal->GetHackDifficultyLockLevel(ref) != RE::LOCK_LEVEL::kUnlocked) return true;
    }
    if (!ref->extraList || !ref->extraList->HasType<RE::ExtraLock>()) return false;
    auto* lock = ref->GetLock();
    return lock && (lock->flags & static_cast<std::uint8_t>(RE::REFR_LOCK::Flags::kLocked));
}

bool MatchesTag(void* ref, std::uint32_t tag)
{
    auto* keys = RE::TESForm::GetFormByID<RE::BGSListForm>(tag);
    if (!keys) return false;
    for (auto* item : keys->arrayOfForms) {
        auto* kw = item ? item->As<RE::BGSKeyword>() : nullptr;
        if (kw && static_cast<RE::TESObjectREFR*>(ref)->HasKeywordHelper(kw,nullptr)) return true;
    }
    return false;
}

bool CrimeToActivate(void* ref)
{
    return static_cast<RE::TESObjectREFR*>(ref)->IsCrimeToActivate();
}

// A positive Papyrus GetItemCount can come from fixed CONT entries before
// the reference has a runtime list. F4SE GetInventoryItems only reads that
// list. Use the engine's initializer (1.10.163 TESObjectREFR slot A7 in the
// pinned CommonLibF4 header) once, never reset/rebuild an existing inventory.
std::int32_t PrepareContainerInventory(std::uint32_t id)
{
    auto* ref = RE::TESForm::GetFormByID<RE::TESObjectREFR>(id);
    if (!ref || !ref->GetParentCell() || ref->IsDeleted() || ref->IsDisabled()) return -1;
    auto* object = ref->GetObjectReference();
    auto* base = object ? object->As<RE::TESObjectCONT>() : nullptr;
    if (!base) return -2;
    if (ref->inventoryList) return 0;
    if (!base->numContainerObjects || !base->containerObjects) return -3;
    for (std::uint32_t i = 0; i < base->numContainerObjects; ++i) {
        auto* entry = base->containerObjects[i];
        if (!entry || !entry->obj || entry->obj->GetFormType() == RE::ENUM_FORM_ID::kLVLI)
            return -4;  // never reroll leveled stock
    }
    ref->CreateInventoryList(static_cast<const RE::TESContainer*>(base));
    return ref->inventoryList ? 1 : -5;
}

// Keep Portable's base form rules. Ambiguous instances stay with the
// Papyrus checks, including GardenOfEden2's original-reference lookup.
// Inspect the base record, not the transient 3D state of a streamed reference.
static const char* ModelBlockReason(const RE::TESModel& model)
{
    const char* path = model.GetModel();
    if (!path || !*path) return "no-model";
    std::string_view name(path);
    if (name.size() < 4 || _stricmp(path + name.size() - 4, ".nif") != 0) return "non-nif";
    bool markerDirectory = false;
    while (!name.empty()) {
        auto slash = name.find_first_of("/\\");
        auto part = name.substr(0, slash);
        auto matches = [&](std::string_view token) {
            return part.size() == token.size() && !_strnicmp(part.data(), token.data(), token.size());
        };
        if (matches("EditorMarkers")) markerDirectory = true;
        if (matches("ContainerMarker.nif")) return "container-marker";
        if (matches("XMarker.nif") || matches("XMarkerHeading.nif")) return "x-marker";
        if (slash == std::string_view::npos) break;
        name.remove_prefix(slash + 1);
    }
    return markerDirectory ? "editor-marker" : nullptr;
}

const char* LootProtectionReason(void* object)
{
    auto* form = static_cast<RE::TESForm*>(object);
    if (!form) return "missing-base";
    if (auto* keys = form->As<RE::BGSKeywordForm>()) {
        if (keys->HasKeywordString("BobbleheadKeyword")) return "BobbleheadKeyword";
    }
    if (auto* armor = form->As<RE::TESObjectARMO>())
        return ModelBlockReason(armor->worldModel[0]) && ModelBlockReason(armor->worldModel[1]) ?
            "no-usable-armor-model" : nullptr;
    auto* model = form->As<RE::TESModel>();
    return model ? ModelBlockReason(*model) : "no-model-component";
}

bool ProtectedLoot(void* object)
{
    return LootProtectionReason(object) != nullptr;
}

static bool BatchEligible(RE::TESBoundObject* form, RE::AlchemyItem* remote)
{
    if (ProtectedLoot(form)) return false;
    using F = RE::ENUM_FORM_ID;
    switch (form->GetFormType()) {
    case F::kARMO:
        if (RE::TESFullName::GetFullName(*form).empty()) return false;
        [[fallthrough]];
    case F::kAMMO: case F::kWEAP: return form->GetPlayable(nullptr);
    case F::kALCH: return remote && form != remote;
    case F::kMISC: case F::kBOOK: case F::kKEYM: case F::kNOTE:
    case F::kOMOD: case F::kINGR: return true;
    default: return false;
    }
}

static bool NeedsInstanceCheck(const RE::ExtraDataList* extra)
{
    using E = RE::EXTRA_DATA_TYPE;
    return extra && (extra->HasType(E::kOwnership) || extra->HasType(E::kOriginalReference) ||
        extra->HasType(E::kReferenceHandle) || extra->HasType(E::kAliasInstanceArray) ||
        extra->HasType(E::kFromAlias) || extra->HasType(E::kPromotedRef) ||
        extra->HasType(E::kPlayerCrimeList));
}

// FO4 1.10.163, pinned CommonLibF4 TESObjectREFR::RemoveItem (slot 6D).
// Never retain inventory iterators or locks across engine transfers.
std::vector<std::int32_t> StoreMaterials(std::uint32_t source, std::uint32_t bin, bool theft, std::uint32_t reservedID)
{
    auto* src = RE::TESForm::GetFormByID<RE::TESObjectREFR>(source);
    auto* dst = RE::TESForm::GetFormByID<RE::TESObjectREFR>(bin);
    if (!src || !dst || src == dst || !src->GetParentCell() ||
        src->IsDeleted() || src->IsDisabled() || dst->IsDeleted()) return {0, -1, 0, 0};
    const bool body = src->Is(RE::ENUM_FORM_ID::kACHR);
    auto* base = src->GetObjectReference();
    if (!body && (!base || !base->Is(RE::ENUM_FORM_ID::kCONT))) return {0, -3, 0, 0};
    if (!body && ProtectedLoot(base)) return {0, 1, 0, 0};
    auto blocked = [&] {
        if (!theft && src->IsCrimeToActivate()) return true;
        if (body) return !src->IsDead(false);
        auto* lock = src->GetLock();
        return lock && (lock->flags & static_cast<std::uint8_t>(RE::REFR_LOCK::Flags::kLocked));
    };
    if (blocked()) return {0, 1, 0, 0};
    // A missing list can still have fixed template stock. Leave that case
    // to the existing positive-count / PrepareInventory sequence.
    if (!src->inventoryList) return {0, 0, 0, 0};
    auto* remote = RE::TESDataHandler::GetSingleton()->LookupForm<RE::AlchemyItem>(0x808, "AutoLootEyebot.esp");
    std::vector<RE::TESBoundObject*> forms;
    {
        RE::BSAutoReadLock lock(src->inventoryList->rwLock);
        for (auto& entry : src->inventoryList->data)
            if (entry.object && entry.object->GetFormID() != reservedID && BatchEligible(entry.object, remote)) forms.push_back(entry.object);
    }
    std::int32_t total = 0;
    for (auto* form : forms) {
        if (blocked()) return {total, 1, 0, 0};
        std::int32_t count = 0;
        {
            RE::BSAutoReadLock lock(src->inventoryList->rwLock);
            for (auto& entry : src->inventoryList->data) {
                if (entry.object != form) continue;
                auto* stack = entry.stackData.get();
                if (!stack || stack->nextStack || NeedsInstanceCheck(stack->extra.get()) ||
                    entry.IsQuestObject(0)) break;
                count = static_cast<std::int32_t>(stack->count);
                break;
            }
        }
        if (count <= 0) continue;
        auto stored = [&] { return dst->inventoryList ? dst->inventoryList->GetItemCount(form) : 0u; };
        const auto before = stored();
        RE::TESObjectREFR::RemoveItemData transfer(form, count);
        transfer.reason = RE::ITEM_REMOVE_REASON::kStoreContainer;
        transfer.otherContainer = dst;
        transfer.stackData.push_back(0);
        src->RemoveItem(transfer);
        const auto delta = static_cast<std::int32_t>(stored() - before);
        if (delta > 0) total += delta;
        if (delta != count) return {total, -2, static_cast<std::int32_t>(form->GetFormID()), delta};
    }
    if (total > 0 && src->inventoryList) {
        RE::BSAutoReadLock lock(src->inventoryList->rwLock);
        if (src->inventoryList->data.empty()) return {total, 2, 0, 0};
    }
    return {total, 0, 0, 0};
}

bool MerchantRefs(std::vector<void*>& refs)
{
    auto* data = RE::TESDataHandler::GetSingleton();
    if (!data) return false;
    std::unordered_set<void*> seen;
    for (auto* faction : data->GetFormArray<RE::TESFaction>()) {
        auto* box = faction ? faction->vendorData.merchantContainer : nullptr;
        if (box && seen.insert(box).second) refs.push_back(box);
    }
    return true;
}

void WarpActorModel(void* actor)
{
    // Classic 1.10.163, TESObjectREFR slot 0x50. Actor's override
    // (RVA D78200) also calls the reference warp when no controller exists.
    static_cast<RE::TESObjectREFR*>(actor)->Update3DPosition(true);
}

// Non-humanoid rigs can lack every named torso node. Read the live
// dynamic bodies, never the actor transform that MoveRefrToPosition just set.
const char* RagdollCenter(void* manager, void* cell, float (&center)[3])
{
    const auto systems = static_cast<RE::BSAnimationGraphManager*>(manager)->GetRagdolls();
    if (systems.empty()) return "no-ragdoll";
    auto* wrapper = static_cast<RE::TESObjectCELL*>(cell)->GetbhkWorld();
    RE::hkRefPtr<RE::hknpBSWorld> owner{wrapper ? wrapper->GetWorld() : nullptr};
    auto* world = owner.get();
    if (!world) return "no-physics-world";
    std::unordered_set<std::uint32_t> seen;
    RE::BSAutoReadLock lock{world->m_worldLock};
    unsigned count = 0;
    for (const auto& system : systems) {
        if (system->m_world.get() != world) return "world-changed";
        for (const auto id : system->m_bodyIds) {
            if (!seen.insert(id.m_value).second) continue;
            const auto* body = world->GetBody(id);
            if (!body || body->m_id.m_value != id.m_value) return "invalid-body";
            if (!body->m_flags.any(RE::hknpCollisionFlags::kIsDynamic) ||
                body->m_flags.any(RE::hknpCollisionFlags::kIsKeyframed)) continue;
            auto pos = body->m_transform.m_translation;
            for (int axis = 0; axis < 3; ++axis) center[axis] += pos[axis];
            ++count;
        }
    }
    if (!count) return "no-dynamic-body";
    for (auto& value : center) {
        value /= static_cast<float>(count) * RE::bhkWorld::GetWorldScale();
        if (!std::isfinite(value)) return "invalid-pose";
    }
    return nullptr;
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
