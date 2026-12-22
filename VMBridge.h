#pragma once
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>
float DoorRadiusUnits(float meters);
bool GuideMatch(void* ref, bool door);
bool MatchesTag(void*, std::uint32_t);
bool CrimeToActivate(void* ref);
bool ProtectedLoot(void* object);
const char* LootProtectionReason(void* object);
bool MerchantRefs(std::vector<void*>& refs);
class VirtualMachine;
std::uintptr_t ExecutableBase();
bool BindFunctions(VirtualMachine*);
void QueueTask(std::function<void()> task);
void WarpActorModel(void* actor);

struct BodyShift {
    const char* status = "not-needed";
    std::uint32_t submitted = 0;
};
// Borrow both engine objects only for this synchronous call.
const char* RagdollCenter(void* manager, void* cell, float (&center)[3]);
BodyShift ShiftRagdoll(void* manager, void* cell, const float (&from)[3], const float (&to)[3]);

template<class T> void Submit(T* job)
{
    QueueTask([owner = std::shared_ptr<T>(job)] { owner->Run(); });
}

std::vector<std::int32_t> StoreMaterials(std::uint32_t body, std::uint32_t bin, bool theft, std::uint32_t reservedID);
bool ApplyLabels(std::uint32_t language);

std::int32_t PrepareContainerInventory(std::uint32_t id);
