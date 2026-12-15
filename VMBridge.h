#pragma once
#include <cstdint>
#include <functional>
#include <memory>
class VirtualMachine;
std::uintptr_t ExecutableBase();
bool BindFunctions(VirtualMachine*);
void QueueTask(std::function<void()> task);

struct BodyShift {
    const char* status = "not-needed";
    std::uint32_t submitted = 0;
};
// Borrow both engine objects only for this synchronous call.
BodyShift ShiftRagdoll(void* manager, void* cell, const float (&from)[3], const float (&to)[3]);

template<class T> void Submit(T* job)
{
    QueueTask([owner = std::shared_ptr<T>(job)] { owner->Run(); });
}
