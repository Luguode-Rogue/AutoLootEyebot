#include "f4se_common/f4se_version.h"
#include "f4se/PluginAPI.h"
#include "f4se/GameThreads.h"
#include "f4se/GameReferences.h"
#include "f4se/GameHandle.h"
#include "f4se/NiNodes.h"
#include "f4se/PapyrusNativeFunctions.h"
#include <unordered_set>
#include <cmath>
#include <cstdio>
#include <algorithm>

using Refs = VMArray<TESObjectREFR*>;
using Cells = VMArray<TESObjectCELL*>;
using Actors = VMArray<Actor*>;
static F4SETaskInterface* tasks;
static bool lootType(UInt32 kind) {
    switch (kind) {
    case kFormType_NPC_: case kFormType_CONT: case kFormType_FLOR:
    case kFormType_WEAP: case kFormType_ARMO: case kFormType_AMMO:
    case kFormType_BOOK: case kFormType_NOTE: case kFormType_KEYM:
    case kFormType_ALCH: case kFormType_MISC: case kFormType_OMOD:
    case kFormType_INGR: return true;
    default: return false;
    }
}

static bool liveRef(TESObjectREFR* ref) {
    return ref && !(ref->flags & (TESForm::kFlag_IsDeleted | TESForm::kFlag_IsDisabled));
}
static bool dead(TESObjectREFR* ref) {
    Condition test{};
    test.compareValue = 1.0f;
    test.functionId = Condition::kFunction_GetDead;
    test.unk14 = 0xffffffff;
    test.refHandle = *g_invalidRefHandle;
    Condition* head = &test;
    return EvaluationConditions(&head, ref, ref);
}

using Points = VMArray<float>;
using Indexes = VMArray<SInt32>;
struct Sample {
    NiPoint3 ref{0,0,0}, root{0,0,0}, body{0,0,0};
    UInt32 cell=0;
    int kind=0; // 0 absent, 1 root only, 2 skeleton
};
struct Entry {
    UInt32 id=0;
    float refDistance=0, bodyDistance=-1;
    NiPoint3 goal{0,0,0};
    Sample before, immediate, first;
    bool kept=false;
    bool detached=false, bound=false, added=false, rebound=false;
    const char* physics="kept";
};
// Only numeric evidence survives between main-thread tasks. The VM owns references.
struct Snapshot {
    UInt32 batch=0, area=0;
    float corpseRadius=0;
    NiPoint3 center{0,0,0};
    std::vector<Entry> rows;
};
static Snapshot report;
static Sample readPose(TESObjectREFR* ref) {
    Sample s;
    if(!liveRef(ref) || ref->formType!=kFormType_ACHR) return s;
    s.ref=ref->pos;
    s.cell=ref->parentCell ? ref->parentCell->formID : 0;
    auto root=ref->GetObjectRootNode();
    if(!root) return s;
    s.kind=1;
    s.body=s.root=root->m_worldTransform.pos;
    for(auto node:{"Pelvis","Spine1","Spine","NPC Pelvis [Pelv]"}) {
        BSAutoFixedString key(node);
        auto part=root->GetObjectByName(&key);
        if(part) {
            s.body=part->m_worldTransform.pos;
            s.kind=2;
            break;
        }
    }
    return s;
}
// FO4 1.10.163 ObjectReference ragdoll task (01401420). Its graph
// getter returns an owned pointer. Keep it alive across the synchronous move.
struct GraphLease {
    void* ptr=nullptr;
    explicit GraphLease(TESObjectREFR* ref) {
        auto holder=&ref->animGraphHolder;
        using Get=bool(*)(void*,void**);
        auto table=*reinterpret_cast<void***>(holder);
        valid=reinterpret_cast<Get>(table[4])(holder,&ptr) && ptr;
    }
    bool valid=false;
    GraphLease(const GraphLease&)=delete;
    ~GraphLease() {
        if(ptr && !InterlockedDecrement(reinterpret_cast<volatile LONG*>(static_cast<char*>(ptr)+8))) {
            using Destroy=void(*)(void*,unsigned);
            reinterpret_cast<Destroy>((*reinterpret_cast<void***>(ptr))[0])(ptr,1);
        }
    }
};
// A previous reference-only move may have left the root at the new point
// and the skeleton hundreds of units away. Translate the pose from its torso.
static void shiftPose(NiAVObject* obj,const NiPoint3& delta) {
    auto& p=obj->m_worldTransform.pos;
    p.x+=delta.x; p.y+=delta.y; p.z+=delta.z;
    obj->m_previousWorld.pos=p;
    if(auto node=obj->GetAsNiNode()) {
        auto& children=node->m_children;
        for(UInt16 i=0;i<children.m_emptyRunStart;++i)
            if(auto child=children.m_data[i]) shiftPose(child,delta);
    }
}
static void transport(TESObjectREFR* ref,TESObjectCELL* here,Entry& row) {
    using World=void*(*)(TESObjectCELL*);
    struct Binding { void* world; bool visited; };
    static RelocAddr<World> world(0x003B49A0);
    static RelocAddr<void(*)(void*,bool*)> removeGraph(0x00DD5310);
    static RelocAddr<void(*)(void*,Binding*)> bindGraph(0x00D643B0);
    static RelocAddr<void(*)(void*,bool*)> addGraph(0x00D64280);
    auto move=[&]() {
        NiPoint3 rot=ref->rot, point=row.goal;
        UInt32 handle=*g_invalidRefHandle;
        MoveRefrToPosition(ref,&handle,here,here->worldSpace,&point,&rot);
    };
    if(!row.before.kind) { row.physics="no-model"; move(); return; }
    auto source=ref->parentCell;
    auto destination=world(here);
    if(!source || !destination || !world(source)) { row.physics="no-world"; return; }
    GraphLease original(ref);
    if(!original.valid) { row.physics="no-graph"; return; }
    removeGraph(original.ptr,&row.detached);
    if(!row.detached) { row.physics="not-detached"; return; }
    move();
    // Never leave a removed graph outside physics across frames.
    GraphLease current(ref);
    auto graph=current.valid?current.ptr:original.ptr;
    auto cell=ref->parentCell;
    Binding b{cell?world(cell):nullptr,false};
    bool missingWorld=!b.world;
    if(missingWorld) b.world=destination;
    if(current.valid && !missingWorld) {
        auto pose=readPose(ref);
        auto root=ref->GetObjectRootNode();
        if(root && pose.kind) {
            NiPoint3 delta(row.goal.x-pose.body.x,row.goal.y-pose.body.y,row.goal.z-pose.body.z);
            shiftPose(root,delta);
            root->m_worldTransform.pos=root->m_previousWorld.pos=row.goal;
        }
    }
    bindGraph(graph,&b);
    row.bound=b.visited;
    addGraph(graph,&row.added);
    row.physics=missingWorld?"lost-world":!current.valid?"lost-graph":!row.bound?"bind-failed":
        !row.added?"add-failed":"rebound";
    row.rebound=!missingWorld && current.valid && row.bound && row.added;
}
static bool withinReach(const NiPoint3& p,const NiPoint3& center) {
    float dz=p.z-center.z;
    return std::hypot(p.x-center.x,p.y-center.y)<=240.f && dz>=-48.f && dz<=100.f;
}
static void writeSample(FILE* f,const char* label,const Sample& s) {
    fprintf(f," %s(cell=%08X kind=%d ref=%.1f,%.1f,%.1f root=%.1f,%.1f,%.1f body=%.1f,%.1f,%.1f)",
        label,s.cell,s.kind,s.ref.x,s.ref.y,s.ref.z,s.root.x,s.root.y,s.root.z,s.body.x,s.body.y,s.body.z);
}
// VM arrays retain handles, never borrowed reference pointers, across the task boundary.
struct Gather final : ITaskDelegate {
    UInt32 stack;
    Cells grid;
    Actors extra;
    UInt32 area;
    bool scanOnly = false;
    float x=0, y=0, sx=0, sy=0;
    UInt32 batch=0;
    Points fixed;
    Gather(UInt32 s, Cells& c, Actors& a, UInt32 origin, UInt32 seq, Points& coords)
        : stack(s), grid(c), extra(a), area(origin),batch(seq),fixed(coords) {}
    Gather(UInt32 s, Cells& c, UInt32 origin, float px, float py, float startX, float startY)
        : stack(s), grid(c), area(origin), scanOnly(true), x(px), y(py), sx(startX), sy(startY) {}
    void neighbours(TESObjectCELL* here, Refs& result) {
        if (here->formID != area || !here->worldSpace || (here->flags & TESObjectCELL::kFlag_IsInterior)) return;
        const float vx=sx-x, vy=sy-y, square=vx*vx+vy*vy;
        for(UInt32 i=0;i<grid.Length();++i) {
            TESObjectCELL* cell=nullptr;
            grid.Get(&cell,i);
            if(!cell || cell==here || cell->worldSpace!=here->worldSpace ||
               (cell->flags & TESObjectCELL::kFlag_IsInterior) || !cell->objectList.entries) continue;
            for(UInt32 j=0;j<cell->objectList.count;++j) {
                auto ref=cell->objectList[j];
                if(!liveRef(ref) || !ref->baseForm || !lootType(ref->baseForm->formType)) continue;
                float dx=ref->pos.x-x, dy=ref->pos.y-y;
                if(square>0) {
                    float t=std::clamp((dx*vx+dy*vy)/square,0.f,1.f);
                    dx-=t*vx; dy-=t*vy;
                }
                if(dx*dx+dy*dy<=2048.f*2048.f) result.Push(&ref);
            }
        }
    }
    void Run() override {
        if (!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm = (*g_gameVM)->m_virtualMachine;
        if (!vm->HasStack(stack)) return;
        auto player = *g_player;
        auto here = player ? player->parentCell : nullptr;
        Refs result;
        if (here && scanOnly) {
            neighbours(here,result);
        } else if (here && here->formID == area) {
            if(fixed.Length()!=21) {
                VMValue value;
                value.SetNone();
                vm->ResumeStack(stack,&value);
                return;
            }
            NiPoint3 origin(0,0,0);
            float yaw=0;
            fixed.Get(&origin.x,0); fixed.Get(&origin.y,1); fixed.Get(&origin.z,2); fixed.Get(&yaw,3);
            report.rows.clear();
            report.batch=batch;
            report.area=area;
            fixed.Get(&report.corpseRadius,20);
            const float corpseRadius=report.corpseRadius;
            report.center=origin;
            std::unordered_set<UInt32> seen;
            std::vector<Entry> candidates;
            auto distance=[&](const NiPoint3& p) {
                return std::hypot(p.x-origin.x,p.y-origin.y);
            };
            auto add = [&](TESObjectREFR* ref) {
                if (!ref || ref == player || ref->formType != kFormType_ACHR || !liveRef(ref)) return;
                auto cell=ref->parentCell;
                if(!cell || (cell!=here && (((here->flags|cell->flags)&TESObjectCELL::kFlag_IsInterior)
                    || !here->worldSpace || cell->worldSpace!=here->worldSpace))) return;
                if(!seen.insert(ref->formID).second || !dead(ref)) return;
                Entry row;
                row.id=ref->formID;
                row.before=readPose(ref);
                row.refDistance=distance(row.before.ref);
                if(row.before.kind) row.bodyDistance=distance(row.before.body);
                if(cell==here || row.refDistance<=corpseRadius ||
                    (row.before.kind && row.bodyDistance<=corpseRadius)) candidates.push_back(row);
            };
            auto collect = [&](TESObjectCELL* cell) {
                if (!cell || !cell->objectList.entries) return;
                for (UInt32 j=0; j<cell->objectList.count; ++j) add(cell->objectList[j]);
            };
            collect(here);
            if (!(here->flags & TESObjectCELL::kFlag_IsInterior)) {
                for (UInt32 i=0; i<grid.Length(); ++i) {
                    TESObjectCELL* cell=nullptr;
                    grid.Get(&cell,i);
                    if (cell && cell!=here && cell->worldSpace==here->worldSpace) collect(cell);
                }
            }
            for (UInt32 i=0; i<extra.Length(); ++i) {
                Actor* actor=nullptr;
                extra.Get(&actor,i);
                add(actor);
            }
            // Moving an actor can mutate a cell's object list. Finish discovery first.
            float range[8]{},grade[8]{};
            std::vector<NiPoint3> spots;
            for(UInt32 j=0;j<8;++j) {
                fixed.Get(&range[j],4+j*2);
                fixed.Get(&grade[j],5+j*2);
            }
            for(float ring:{147.f,194.f,100.f}) {
                for(int j:{0,1,7,2,6,3,5,4}) {
                    if(range[j]<ring && !(ring==100.f && range[j]>=90.f)) continue;
                    const float radius=std::min(ring,range[j]);
                    const float angle=yaw+j*0.785398163f;
                    spots.emplace_back(origin.x+std::sin(angle)*radius,origin.y+std::cos(angle)*radius,
                                       origin.z+24.f+grade[j]*radius);
                }
            }
            std::vector<NiPoint3> occupied;
            std::vector<Entry> plan;
            plan.reserve(candidates.size());
            // Reserve every existing pose before assigning the first incoming actor.
            for(auto& row:candidates) {
                float dx=row.before.body.x-origin.x, dy=row.before.body.y-origin.y;
                int sector=(int(std::round((std::atan2(dx,dy)-yaw)/0.785398163f))%8+8)%8;
                row.kept=row.before.kind && withinReach(row.before.body,origin) && withinReach(row.before.ref,origin)
                    && std::hypot(dx,dy)<=range[sector] && range[sector]>0;
                if(row.kept) {
                    row.goal=row.before.body;
                    occupied.push_back(row.goal);
                }
                plan.push_back(row);
            }
            std::vector<float> clearance(spots.size(),1000000.f);
            std::vector<unsigned> uses(spots.size(),0);
            auto reservePoint=[&](const NiPoint3& p) {
                for(size_t i=0;i<spots.size();++i) {
                    float dx=spots[i].x-p.x, dy=spots[i].y-p.y;
                    clearance[i]=std::min(clearance[i],dx*dx+dy*dy);
                }
            };
            for(const auto& point:occupied) reservePoint(point);
            for(auto& row:plan) {
                auto form=LookupFormByID(row.id);
                if(!form || form->formType!=kFormType_ACHR) continue;
                auto ref=static_cast<TESObjectREFR*>(form);
                if(!liveRef(ref) || ref==player || !dead(ref)) continue;
                if(!row.kept) {
                    if(spots.empty()) break;
                    size_t best=0;
                    for(size_t i=1;i<spots.size();++i) {
                        if(uses[i]<uses[best] || (uses[i]==uses[best] && clearance[i]>clearance[best])) best=i;
                    }
                    row.goal=spots[best];
                    ++uses[best];
                    reservePoint(row.goal);
                }
                result.Push(&ref);
                if(!row.kept) transport(ref,here,row);
                row.immediate=readPose(ref);
                report.rows.push_back(row);
            }
        } else result.SetNone(true);
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool gather(VirtualMachine* vm, UInt32 stack, StaticFunctionTag*, Cells cells, Actors actors, UInt32 origin, UInt32 batch, Points coords) {
    tasks->AddTask(new Gather(stack,cells,actors,origin,batch,coords));
    return true;
}
static bool nearby(VirtualMachine*, UInt32 stack, StaticFunctionTag*, Cells cells, UInt32 origin,
                   float x,float y,float sx,float sy) {
    tasks->AddTask(new Gather(stack,cells,origin,x,y,sx,sy));
    return true;
}
struct Inspect final : ITaskDelegate {
    UInt32 stack,batch,pass;
    Refs refs;
    Inspect(UInt32 s, Refs& r, UInt32 seq, UInt32 phase):stack(s),batch(seq),pass(phase),refs(r){}
    void Run() override {
        if(!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm=(*g_gameVM)->m_virtualMachine;
        if(!vm->HasStack(stack)) return;
        auto player=*g_player;
        auto here=player?player->parentCell:nullptr;
        auto original=LookupFormByID(report.area);
        auto home=original && original->formType==kFormType_CELL ? static_cast<TESObjectCELL*>(original) : nullptr;
        auto sameWorld=[home](TESObjectCELL* cell) {
            return home && cell && (home==cell || (home->worldSpace && home->worldSpace==cell->worldSpace &&
                !((home->flags|cell->flags)&TESObjectCELL::kFlag_IsInterior)));
        };
        Indexes result;
        if(!here || report.batch!=batch || report.rows.size()!=refs.Length() ||
           !sameWorld(here)) {
            VMValue empty;
            empty.SetNone();
            vm->ResumeStack(stack,&empty);
            return;
        }
        // matched, near player, retained, unloaded, pose split, drifted, unmoved, invalid, log error
        SInt32 counts[9]={};
        std::vector<SInt32> arrived;
        FILE* f=nullptr;
        if(pass==2) {
            fopen_s(&f,"AutoLootEyebot-batch.log","a");
            if(!f) counts[8]=1;
            else fprintf(f,"batch=%u size=%u center=%.1f,%.1f,%.1f player=%.1f,%.1f,%.1f\n",
                batch,refs.Length(),report.center.x,report.center.y,report.center.z,player->pos.x,player->pos.y,player->pos.z);
        }
        for(UInt32 i=0;i<refs.Length();++i) {
            auto& row=report.rows[i];
            TESObjectREFR* r=nullptr;
            refs.Get(&r,i);
            bool valid=liveRef(r) && r->formID==row.id && r->formType==kFormType_ACHR && dead(r);
            Sample now=valid?readPose(r):Sample{};
            if(pass==1) row.first=now;
            const char* state="invalid";
            if(row.kept) ++counts[2];
            auto cell=valid?r->parentCell:nullptr;
            if(!sameWorld(cell)) ++counts[7];
            else if(!now.kind) {++counts[3];state="unloaded";}
            else {
                bool confirmed=now.kind==2 && (row.kept || row.rebound);
                if(confirmed && withinReach(now.body,player->pos) && withinReach(now.ref,player->pos)) ++counts[1];
                if(withinReach(now.body,report.center) && withinReach(now.ref,report.center)) {
                    if(confirmed) {++counts[0];state="at-center"; arrived.push_back(i);}
                    else {++counts[7];state="unconfirmed";}
                }
                else if(row.first.kind && withinReach(row.first.body,report.center)) {++counts[5];state="drifted";}
                else if(withinReach(now.ref,report.center)) {++counts[4];state="model-away";}
                else {++counts[6];state="away";}
            }
            if(f) {
                fprintf(f,"%08X %s kept=%d target=%.1f,%.1f,%.1f",row.id,state,row.kept,row.goal.x,row.goal.y,row.goal.z);
                fprintf(f," physics=%s remove=%d bind=%d add=%d",row.physics,row.detached,row.bound,row.added);
                fprintf(f," scope=%s refXY=%.1f bodyXY=%.1f",row.before.cell==report.area?"cell":
                    row.refDistance<=report.corpseRadius?"radius":"pose",row.refDistance,row.bodyDistance);
                writeSample(f,"before",row.before);
                writeSample(f,"immediate",row.immediate);
                writeSample(f,"early",row.first);
                writeSample(f,"stable",now);
                fprintf(f,"\n");
            }
        }
        if(f && fclose(f)!=0) counts[8]=1;
        if(pass==2) report.rows.clear();
        for(auto& v:counts) result.Push(&v);
        // Only confirmed arrivals can join the automatic departure queue.
        if(pass==2) for(auto& index:arrived) result.Push(&index);
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool inspect(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Refs refs,UInt32 batch,UInt32 pass) {
    tasks->AddTask(new Inspect(stack,refs,batch,pass));
    return true;
}
static bool bindBatch(VirtualMachine* vm) {
    vm->RegisterFunction(new LatentNativeFunction6<StaticFunctionTag,Refs,Cells,UInt32,float,float,float,float>("Nearby","ALE_Batch",nearby,vm));
    vm->RegisterFunction(new LatentNativeFunction5<StaticFunctionTag,Refs,Cells,Actors,UInt32,UInt32,Points>("Gather","ALE_Batch",gather,vm));
    vm->RegisterFunction(new LatentNativeFunction3<StaticFunctionTag,Indexes,Refs,UInt32,UInt32>("Inspect","ALE_Batch",inspect,vm));
    return true;
}
extern "C" __declspec(dllexport) bool F4SEPlugin_Query(const F4SEInterface* api, PluginInfo* info) {
    info->infoVersion=PluginInfo::kInfoVersion;
    info->name="ALE_Batch";
    info->version=6;
    return !api->isEditor && api->runtimeVersion==RUNTIME_VERSION_1_10_163;
}
extern "C" __declspec(dllexport) bool F4SEPlugin_Load(const F4SEInterface* api) {
    tasks=static_cast<F4SETaskInterface*>(api->QueryInterface(kInterface_Task));
    auto pap=static_cast<F4SEPapyrusInterface*>(api->QueryInterface(kInterface_Papyrus));
    return tasks && pap && pap->Register(bindBatch);
}



