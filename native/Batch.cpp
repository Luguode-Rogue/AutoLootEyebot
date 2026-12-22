#include "f4se_common/f4se_version.h"
#include "../VMBridge.h"
#include "f4se/GameReferences.h"
#include "f4se/GameHandle.h"
#include "f4se/NiNodes.h"
#include "f4se/PapyrusNativeFunctions.h"
#include <unordered_set>
#include <cmath>
#include <cstdio>
#include <string>
#include <algorithm>
#include <vector>

using Refs = VMArray<TESObjectREFR*>;
using Cells = VMArray<TESObjectCELL*>;
using Actors = VMArray<Actor*>;

// Fallout4.esm MirelurkEgg_Harvestable only. Hatching eggs are separate activators.
static bool harvestEgg(TESForm* base) {
    return base->formType == kFormType_ACTI && base->formID == 0x001715CD;
}
static bool lootType(TESForm* base) {
    if (harvestEgg(base)) return true;
    const auto kind = base->formType;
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
    int kind=0; // 0 absent, 1 root only, 2 skeleton, 3 dynamic ragdoll center
    const char* probe="node";
    float space=48.f;
};
struct Entry {
    UInt32 id=0;
    float refDistance=0, bodyDistance=-1;
    NiPoint3 goal{0,0,0};
    Sample before, immediate, first;
    bool kept=false;
    bool detached=false, bound=false, added=false, rebound=false;
    bool directWarp=false;
    const char* physics="kept";
    BodyShift correction;
    bool placed=false;
};
static float planar(const NiPoint3& a,const NiPoint3& b) {
    return std::hypot(a.x-b.x,a.y-b.y);
}
static bool inSlot(const NiPoint3& p,const NiPoint3& goal) {
    return planar(p,goal)<=68.f && p.z>=goal.z-74.f && p.z<=goal.z+76.f;
}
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
    float bound=root->m_worldBound.m_fRadius;
    if(bound>0 && std::isfinite(bound)) s.space=std::clamp(bound*0.65f,44.f,78.f);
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
// Probe only outside transport: the graph is temporarily detached during rebind.
static Sample observedPose(TESObjectREFR* ref) {
    auto pose=readPose(ref);
    if(pose.kind!=1 || !ref->parentCell) return pose;
    GraphLease lease(ref);
    float center[3]{};
    const char* error=lease.valid ? RagdollCenter(lease.ptr,ref->parentCell,center) : "no-manager";
    if(error) pose.probe=error;
    else {
        pose.kind=3;
        pose.body=NiPoint3(center[0],center[1],center[2]);
        pose.probe="rigid-center";
    }
    return pose;
}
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
    static const auto world = reinterpret_cast<World>(ExecutableBase() + 0x003B49A0);
    static const auto removeGraph = reinterpret_cast<void(*)(void*,bool*)>(ExecutableBase() + 0x00DD5310);
    static const auto bindGraph = reinterpret_cast<void(*)(void*,Binding*)>(ExecutableBase() + 0x00D643B0);
    static const auto addGraph = reinterpret_cast<void(*)(void*,bool*)>(ExecutableBase() + 0x00D64280);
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
    if(original.valid) removeGraph(original.ptr,&row.detached);
    if(!row.detached) {
        // Distant actors and authored corpses may already have a skeleton
        // but no active graph. No physics was removed, so do not add one.
        row.physics=original.valid ? "not-detached" : "no-graph";
        move();
        if(liveRef(ref) && ref->parentCell && ref->GetObjectRootNode()) {
            WarpActorModel(ref);
            row.directWarp=true;
        }
        return;
    }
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
// Extra extension candidates must have reached their assigned position before
// physics displaced them. Never qualify an unmoved nearby corpse by distance alone.
static bool nearbyDelivery(const Entry& row, const Sample& now, const NiPoint3& player) {
    if (row.kept || !(row.rebound || row.directWarp) || now.kind < 2) return false;
    auto reached = [&](const Sample& s) {
        return s.kind >= 2 && inSlot(s.ref, row.goal) && inSlot(s.body, row.goal);
    };
    auto close = [&](const NiPoint3& p) {
        return planar(p, player) <= 1024.f && std::abs(p.z-player.z) <= 256.f;
    };
    return (reached(row.immediate) || reached(row.first)) && close(now.body) && close(now.ref);
}
static bool directArrival(const Entry& row, const Sample& pose) {
    if(!row.directWarp || pose.kind<2 || !pose.cell) return false;
    // Do not count an already nearby, unmoved torso as a successful warp.
    // Allow a short fall from the elevated spawn point, but require real XY
    // progress when the old pose and its assigned point are distinct.
    const float initial=planar(row.before.body,row.goal);
    const float remaining=planar(pose.body,row.goal);
    return remaining<=row.before.space && (initial<=4.f || remaining<initial*0.75f);
}
static void writeSample(FILE* f,const char* label,const Sample& s) {
    fprintf(f," %s(cell=%08X kind=%d ref=%.1f,%.1f,%.1f root=%.1f,%.1f,%.1f body=%.1f,%.1f,%.1f)",
        label,s.cell,s.kind,s.ref.x,s.ref.y,s.ref.z,s.root.x,s.root.y,s.root.z,s.body.x,s.body.y,s.body.z);
}
// VM arrays retain handles, never borrowed reference pointers, across the task boundary.
struct Gather final {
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
    UInt32 tag = 0;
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
                if(!liveRef(ref) || !ref->baseForm) continue;
                float dx=ref->pos.x-x, dy=ref->pos.y-y;
                if(square>0) {
                    float t=std::clamp((dx*vx+dy*vy)/square,0.f,1.f);
                    dx-=t*vx; dy-=t*vy;
                }
                if(dx*dx+dy*dy<=2048.f*2048.f &&
                   (lootType(ref->baseForm) || (tag && MatchesTag(ref,tag)))) result.Push(&ref);
            }
        }
    }
    void Run() {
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

            fixed.Get(&origin.x,0); fixed.Get(&origin.y,1); fixed.Get(&origin.z,2);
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
            // Keep assignments stable on repeated requests, including already nearby actors.
            std::sort(candidates.begin(),candidates.end(),[](const Entry& a,const Entry& b){
                return a.id<b.id;
            });
            for(const auto& row:candidates) {
                auto form=LookupFormByID(row.id);
                if(!form || form->formType!=kFormType_ACHR) continue;
                auto ref=static_cast<TESObjectREFR*>(form);
                result.Push(&ref);
                report.rows.push_back(row);
            }
        } else result.SetNone(true);
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool gather(VirtualMachine* vm, UInt32 stack, StaticFunctionTag*, Cells cells, Actors actors, UInt32 origin, UInt32 batch, Points coords) {
    Submit(new Gather(stack,cells,actors,origin,batch,coords));
    return true;
}
static bool nearby(VirtualMachine*, UInt32 stack, StaticFunctionTag*, Cells cells, UInt32 origin,
                   float x,float y,float sx,float sy) {
    Submit(new Gather(stack,cells,origin,x,y,sx,sy));
    return true;
}
// One task for the entire grid. Floor probes run before any actor is moved.
struct PlaceGrid {
    UInt32 stack,batch;
    Refs refs;
    Points xyz;
    void Run() {
        if(!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm=(*g_gameVM)->m_virtualMachine;
        if(!vm->HasStack(stack)) return;
        auto player=*g_player;
        auto here=player?player->parentCell:nullptr;
        bool ok=here && here->formID==report.area && batch==report.batch &&
            refs.Length()==report.rows.size() && xyz.Length()==refs.Length()*3;
        for(UInt32 i=0;ok && i<refs.Length();++i) {
            auto& row=report.rows[i];
            xyz.Get(&row.goal.x,3*i); xyz.Get(&row.goal.y,3*i+1); xyz.Get(&row.goal.z,3*i+2);
            TESObjectREFR* ref=nullptr;
            refs.Get(&ref,i);
            if(!liveRef(ref) || ref->formID!=row.id || ref->formType!=kFormType_ACHR ||
               !ref->parentCell || (ref->parentCell!=here && (!here->worldSpace ||
               ref->parentCell->worldSpace!=here->worldSpace)) || !dead(ref)) {
                row.physics="source-changed";
                continue;
            }
            row.before=observedPose(ref);
            row.placed=true;
            row.kept=row.before.kind>=2 && planar(row.before.body,row.goal)<24.f &&
                inSlot(row.before.body,row.goal) && inSlot(row.before.ref,row.goal);
            if(!row.kept) transport(ref,here,row);
            row.immediate=readPose(ref);
        }
        VMValue value;
        value.SetBool(ok);
        vm->ResumeStack(stack,&value);
    }
};
static bool placeGrid(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Refs refs,UInt32 batch,Points xyz) {
    Submit(new PlaceGrid{stack,batch,refs,xyz});
    return true;
}
struct Inspect final {
    UInt32 stack,batch,pass;
    Refs refs;
    Inspect(UInt32 s, Refs& r, UInt32 seq, UInt32 phase):stack(s),batch(seq),pass(phase),refs(r){}
    void Run() {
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
        const bool finalPass = pass==2 || pass==3;
        std::vector<SInt32> arrived, displaced;
        FILE* f=nullptr;
        if(finalPass) {
            fopen_s(&f,"AutoLootEyebot-batch.log","a");
            if(!f) counts[8]=1;
            else fprintf(f,"batch=%u size=%u center=%.1f,%.1f,%.1f player=%.1f,%.1f,%.1f\n",
                batch,refs.Length(),report.center.x,report.center.y,report.center.z,player->pos.x,player->pos.y,player->pos.z);
        }

        std::vector<bool> adjust(refs.Length(),false);
        if(pass==1) {

            // Freeze the whole first observation before submitting physics changes.
            for(UInt32 i=0;i<refs.Length();++i) {
                auto& row=report.rows[i];
                TESObjectREFR* r=nullptr;
                refs.Get(&r,i);
                if(!liveRef(r) || r->formID!=row.id || r->formType!=kFormType_ACHR ||
                    !sameWorld(r->parentCell) || !dead(r)) continue;
                row.first=observedPose(r);
                if(row.first.kind<2) continue;
                const auto& p=row.first.body;
                adjust[i]=row.placed && (row.kept || row.directWarp || row.rebound) &&
                    (!inSlot(p,row.goal) || planar(p,row.goal)>30.f);
            }
        }

        for(UInt32 i=0;i<refs.Length();++i) {
            auto& row=report.rows[i];
            TESObjectREFR* r=nullptr;
            refs.Get(&r,i);
            bool valid=liveRef(r) && r->formID==row.id && r->formType==kFormType_ACHR && dead(r);
            Sample now=valid?(pass==1 ? row.first : observedPose(r)):Sample{};
            if(pass==1 && adjust[i] && valid && sameWorld(r->parentCell)) {
                GraphLease lease(r);
                const float from[]{now.body.x,now.body.y,now.body.z};
                const float to[]{row.goal.x,row.goal.y,row.goal.z};
                row.correction=lease.valid ? ShiftRagdoll(lease.ptr,r->parentCell,from,to) : BodyShift{"no-manager"};
            }
            bool extra=false;
            const char* state="invalid";
            if(row.kept) ++counts[2];
            auto cell=valid?r->parentCell:nullptr;
            if(!row.placed || !sameWorld(cell)) ++counts[7];
            else if(!now.kind) {++counts[3];state="unloaded";}
            else {
                bool confirmed=now.kind>=2 && (row.kept || row.rebound || directArrival(row,now));
                if(confirmed && withinReach(now.body,player->pos) && withinReach(now.ref,player->pos)) ++counts[1];
                if(inSlot(now.body,row.goal) && inSlot(now.ref,row.goal)) {
                    if(confirmed) {++counts[0];state="in-slot"; arrived.push_back(i);}
                    else {++counts[7];state="unconfirmed";}
                }
                else if(row.first.kind && inSlot(row.first.body,row.goal)) {++counts[5];state="drifted";}
                else if(inSlot(now.ref,row.goal)) {++counts[4];state="model-away";}
                else {++counts[6];state="away";}
                if(pass==3 && !(inSlot(now.body,row.goal) && inSlot(now.ref,row.goal)) &&
                   nearbyDelivery(row,now,player->pos)) {
                    extra=true;
                    displaced.push_back(i);
                }
            }
            if(f) {
                fprintf(f,"%08X %s kept=%d target=%.1f,%.1f,%.1f",row.id,state,row.kept,row.goal.x,row.goal.y,row.goal.z);
                fprintf(f," slot=%u slotError=%.1f",i+1,planar(now.body,row.goal));
                fprintf(f," physics=%s remove=%d bind=%d add=%d",row.physics,row.detached,row.bound,row.added);
                fprintf(f," directWarp=%d probes=%s/%s/%s",row.directWarp,row.before.probe,row.first.probe,now.probe);
                fprintf(f," correction=%s submittedBodies=%u",row.correction.status,row.correction.submitted);
                fprintf(f," scope=%s refXY=%.1f bodyXY=%.1f",row.before.cell==report.area?"cell":
                    row.refDistance<=report.corpseRadius?"radius":"pose",row.refDistance,row.bodyDistance);
                fprintf(f," nearbyExtra=%d",extra);
                writeSample(f,"before",row.before);
                writeSample(f,"immediate",row.immediate);
                writeSample(f,"early",row.first);
                writeSample(f,"stable",now);
                fprintf(f,"\n");
            }
        }
        if(f && fclose(f)!=0) counts[8]=1;
        if(finalPass) { report.rows.clear();  }
        for(auto& v:counts) result.Push(&v);
        // Only confirmed arrivals can join the automatic departure queue.
        if(finalPass) for(auto& index:arrived) result.Push(&index);
        if(pass==3) for(auto& index:displaced) result.Push(&index);
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool inspect(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Refs refs,UInt32 batch,UInt32 pass) {
    Submit(new Inspect(stack,refs,batch,pass));
    return true;
}
// This matches the button indexes in ALE_CollectHome. Filtering happens
// before probing ownership/death so a category never scans unrelated stock.
enum class LootScope : UInt32 { all, home, bodies, containers, loose, plants, regular };
enum class SourceKind : UInt32 { actor, loose, container, plant };

static SourceKind sourceKind(TESObjectREFR* ref)
{
    if (ref->formType == kFormType_ACHR) return SourceKind::actor;
    if (ref->baseForm->formType == kFormType_CONT) return SourceKind::container;
    if (ref->baseForm->formType == kFormType_FLOR || harvestEgg(ref->baseForm)) return SourceKind::plant;
    return SourceKind::loose;
}

static bool selected(LootScope scope, SourceKind kind)
{
    switch (scope) {
    case LootScope::all:
    case LootScope::regular: return true;
    case LootScope::home: return kind != SourceKind::actor;
    case LootScope::bodies: return kind == SourceKind::actor;
    case LootScope::containers: return kind == SourceKind::container;
    case LootScope::loose: return kind == SourceKind::loose;
    case LootScope::plants: return kind == SourceKind::plant;
    }
    return false;
}

static bool nearbyTagged(VirtualMachine*, UInt32 stack, StaticFunctionTag*, Cells cells, UInt32 origin,
                         float x,float y,float sx,float sy,UInt32 tag) {
    auto job = new Gather(stack,cells,origin,x,y,sx,sy);
    job->tag = tag;
    Submit(job);
    return true;
}
struct SelectRefs {
    UInt32 stack;
    Refs refs;
    UInt32 mode;
    UInt32 tag = 0;
    void Run() {
        if(!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm=(*g_gameVM)->m_virtualMachine;
        if(!vm->HasStack(stack)) return;
        Refs result;
        if (tag) {
            for (UInt32 i=0; i<refs.Length(); ++i) {
                TESObjectREFR* ref=nullptr;
                refs.Get(&ref,i);
                if (liveRef(ref) && ref->baseForm && MatchesTag(ref,tag)) result.Push(&ref);
            }
        } else if(mode==2) {
            std::vector<void*> boxes;
            if(MerchantRefs(boxes)) {
                for(auto ptr:boxes) {
                    auto ref=static_cast<TESObjectREFR*>(ptr);
                    result.Push(&ref);
                }
            }
        } else {
            const bool manual = mode >= 10;
            const auto scope = manual ? static_cast<LootScope>((mode - 10) / 2) : LootScope::all;
            const bool theft = mode == 4 || (manual && (mode & 1));
            std::vector<std::pair<float, UInt32>> bodies;
            std::vector<UInt32> ordered[4];
            const bool collecting = manual || mode == 3 || mode == 4;
            std::string report;
            UInt32 rejected = 0;
            auto skip = [&](TESObjectREFR* ref, UInt32 index, const char* reason) {
                if (!collecting) return;
                ++rejected;
                char line[192];
                sprintf_s(line, "prefilter skip mode=%u index=%u ref=%08X base=%08X cell=%08X reason=%s\n",
                    mode, index, ref ? ref->formID : 0u, ref && ref->baseForm ? ref->baseForm->formID : 0u,
                    ref && ref->parentCell ? ref->parentCell->formID : 0u, reason);
                report += line;
            };
            for (UInt32 i = 0; i < refs.Length(); ++i) {
                TESObjectREFR* ref = nullptr;
                refs.Get(&ref, i);
                if (!ref) { skip(ref,i,"missing-ref"); continue; }
                if (!ref->baseForm) {
                    if (mode == 3 || mode == 4 || manual) result.Push(&ref);
                    continue;
                }
                if (mode == 5) {
                    if (liveRef(ref) && harvestEgg(ref->baseForm)) result.Push(&ref);
                    continue;
                }
                if (mode == 1) {
                    if (ref->baseForm->formType == kFormType_CONT) result.Push(&ref);
                    continue;
                }
                if (collecting && !lootType(ref->baseForm)) { skip(ref,i,"type"); continue; }
                const auto kind = sourceKind(ref);
                if (!selected(scope, kind)) { skip(ref,i,"scope"); continue; }
                if (scope == LootScope::home && harvestEgg(ref->baseForm)) { skip(ref,i,"home-egg"); continue; }
                const char* reason = nullptr;
                if (ref->flags & TESForm::kFlag_IsDeleted) reason = "deleted";
                else if (ref->flags & TESForm::kFlag_IsDisabled) reason = "disabled";
                else if (ref == *g_player) reason = "player";
                else if (kind == SourceKind::loose || kind == SourceKind::container)
                    reason = LootProtectionReason(ref->baseForm);
                else if (kind == SourceKind::actor && !dead(ref)) reason = "alive";
                if (!reason && !theft && ref->parentCell && lootType(ref->baseForm) && CrimeToActivate(ref))
                    reason = "crime";
                const bool excluded = reason != nullptr;
                if (excluded) skip(ref,i,reason);
                if (manual) {
                    if (excluded) continue;
                    if (kind == SourceKind::actor && *g_player) {
                        const auto& p = (*g_player)->pos;
                        const float x = ref->pos.x-p.x, y = ref->pos.y-p.y, z = ref->pos.z-p.z;
                        bodies.emplace_back(x*x+y*y+z*z, i);
                    } else ordered[static_cast<UInt32>(kind)].push_back(i);
                } else if (mode == 0 ? excluded : !excluded) {
                    result.Push(&ref);
                }
            }
            // One append per collection, never open a file for each reference.
            if (collecting) {
                char summary[128];
                sprintf_s(summary, "prefilter end manual=%d mode=%u input=%u skipped=%u\n",
                    int(manual), mode, refs.Length(), rejected);
                report += summary;
                FILE* file = nullptr;
                errno_t error = fopen_s(&file, "AutoLootEyebot-session.log", "a");
                if (!error) {
                    if (fwrite(report.data(), 1, report.size(), file) != report.size()) error = errno;
                    if (fclose(file) != 0) error = errno;
                }
                if (error) {
                    char message[160];
                    sprintf_s(message, "[ALE] AutoLootEyebot-session.log prefilter write failed mode=%u errno=%d\n", mode, error);
                    OutputDebugStringA(message);
                }
            }
            std::sort(bodies.begin(), bodies.end());
            for (const auto& body : bodies) ordered[0].push_back(body.second);
            for (const auto& group : ordered) {
                for (auto i : group) {
                    TESObjectREFR* ref = nullptr;
                    refs.Get(&ref, i);
                    result.Push(&ref);
                }
            }
        }
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool selectRefs(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Refs refs,UInt32 mode) {
    Submit(new SelectRefs{stack,refs,mode});
    return true;
}
// Mode 0: loaded locked objects, 1: visible teleport doors, 2: all teleport doors.
struct GuideScan {
    UInt32 stack,area,mode;
    Cells cells;
    float meters=20.f;
    void Run() {
        if(!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm=(*g_gameVM)->m_virtualMachine;
        if(!vm->HasStack(stack)) return;
        auto player=*g_player;
        auto here=player?player->parentCell:nullptr;
        Refs result;
        std::unordered_set<UInt32> seen;
        const float radius=DoorRadiusUnits(meters);
        auto scan=[&](TESObjectCELL* cell) {
            if(!cell || !cell->objectList.entries) return;
            for(UInt32 j=0;j<cell->objectList.count;++j) {
                auto ref=cell->objectList[j];
                if(!liveRef(ref) || !ref->baseForm ||
                   (mode && ref->baseForm->formType!=kFormType_DOOR) ||
                   (!mode && !ref->extraDataList && ref->baseForm->formType!=kFormType_TERM)) continue;
                if(mode) {
                    const float dx=ref->pos.x-player->pos.x, dy=ref->pos.y-player->pos.y, dz=ref->pos.z-player->pos.z;
                    if(dx*dx+dy*dy+dz*dz>radius*radius) continue;
                }
                if(GuideMatch(ref,mode!=0) && (mode==2 || ref->GetObjectRootNode()) &&
                   seen.insert(ref->formID).second) result.Push(&ref);
            }
        };
        if(here && here->formID==area) {
            scan(here);
            if(here->worldSpace && !(here->flags & TESObjectCELL::kFlag_IsInterior)) {
                for(UInt32 i=0;i<cells.Length();++i) {
                    TESObjectCELL* cell=nullptr;
                    cells.Get(&cell,i);
                    if(cell && cell!=here && cell->worldSpace==here->worldSpace &&
                       !(cell->flags & TESObjectCELL::kFlag_IsInterior)) scan(cell);
                }
            }
        }
        VMValue value;
        PackValue(&value,&result,vm);
        vm->ResumeStack(stack,&value);
    }
};
static bool guideScan(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Cells cells,UInt32 area,UInt32 mode) {
    Submit(new GuideScan{stack,area,mode,cells});
    return true;
}
static bool doorScan(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Cells cells,UInt32 area,UInt32 mode,float meters) {
    Submit(new GuideScan{stack,area,mode,cells,meters});
    return true;
}
static bool applyLabels(VirtualMachine*, UInt32 stack, StaticFunctionTag*, UInt32 language) {
    QueueTask([stack, language] {
        if (!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm = (*g_gameVM)->m_virtualMachine;
        if (!vm->HasStack(stack)) return;
        VMValue value;
        value.SetBool(ApplyLabels(language));
        vm->ResumeStack(stack, &value);
    });
    return true;
}
static bool prepareInventory(VirtualMachine*, UInt32 stack, StaticFunctionTag*, UInt32 id) {
    QueueTask([stack, id] {
        if (!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm = (*g_gameVM)->m_virtualMachine;
        if (!vm->HasStack(stack)) return;
        VMValue value;
        value.SetInt(PrepareContainerInventory(id));
        vm->ResumeStack(stack, &value);
    });
    return true;
}
static bool storeExcept(VirtualMachine*, UInt32, StaticFunctionTag*, UInt32, UInt32, bool, UInt32);
static bool storeMaterials(VirtualMachine* vm, UInt32 stack, StaticFunctionTag* tag, UInt32 body, UInt32 bin, bool theft) {
    return storeExcept(vm, stack, tag, body, bin, theft, 0);
}
static bool storeExcept(VirtualMachine*, UInt32 stack, StaticFunctionTag*, UInt32 body, UInt32 bin, bool theft, UInt32 reserved) {
    QueueTask([stack, body, bin, theft, reserved] {
        if (!*g_gameVM || !(*g_gameVM)->m_virtualMachine) return;
        auto vm = (*g_gameVM)->m_virtualMachine;
        if (!vm->HasStack(stack)) return;
        Indexes result;
        for (SInt32 n : StoreMaterials(body, bin, theft, reserved)) result.Push(&n);
        VMValue value;
        PackValue(&value, &result, vm);
        vm->ResumeStack(stack, &value);
    });
    return true;
}
static bool tagged(VirtualMachine*,UInt32 stack,StaticFunctionTag*,Refs refs,UInt32 id) {
    Submit(new SelectRefs{stack,refs,0,id});
    return true;
}
static bool protectedLoot(StaticFunctionTag*, TESForm* form) {
    return ProtectedLoot(form);
}

bool BindFunctions(VirtualMachine* vm) {
    vm->RegisterFunction(new NativeFunction1<StaticFunctionTag,bool,TESForm*>("ProtectedLoot","ALE_Batch",protectedLoot,vm));
    vm->RegisterFunction(new LatentNativeFunction2<StaticFunctionTag,Refs,Refs,UInt32>("Tagged","ALE_Batch",tagged,vm));
    vm->RegisterFunction(new LatentNativeFunction7<StaticFunctionTag,Refs,Cells,UInt32,float,float,float,float,UInt32>("NearbyTagged","ALE_Batch",nearbyTagged,vm));
    vm->RegisterFunction(new LatentNativeFunction3<StaticFunctionTag,Indexes,UInt32,UInt32,bool>("StoreMaterials","ALE_Batch",storeMaterials,vm));
    vm->RegisterFunction(new LatentNativeFunction4<StaticFunctionTag,Indexes,UInt32,UInt32,bool,UInt32>("StoreExcept","ALE_Batch",storeExcept,vm));
    vm->RegisterFunction(new LatentNativeFunction1<StaticFunctionTag,SInt32,UInt32>("PrepareInventory","ALE_Batch",prepareInventory,vm));
    vm->RegisterFunction(new LatentNativeFunction1<StaticFunctionTag,bool,UInt32>("ApplyLabels","ALE_Batch",applyLabels,vm));
    vm->RegisterFunction(new LatentNativeFunction4<StaticFunctionTag,Refs,Cells,UInt32,UInt32,float>("DoorScan","ALE_Batch",doorScan,vm));
    vm->RegisterFunction(new LatentNativeFunction3<StaticFunctionTag,Refs,Cells,UInt32,UInt32>("GuideScan","ALE_Batch",guideScan,vm));
    vm->RegisterFunction(new LatentNativeFunction3<StaticFunctionTag,bool,Refs,UInt32,Points>("PlaceGrid","ALE_Batch",placeGrid,vm));
    vm->RegisterFunction(new LatentNativeFunction2<StaticFunctionTag,Refs,Refs,UInt32>("SelectRefs","ALE_Batch",selectRefs,vm));
    vm->RegisterFunction(new LatentNativeFunction6<StaticFunctionTag,Refs,Cells,UInt32,float,float,float,float>("Nearby","ALE_Batch",nearby,vm));
    vm->RegisterFunction(new LatentNativeFunction5<StaticFunctionTag,Refs,Cells,Actors,UInt32,UInt32,Points>("Gather","ALE_Batch",gather,vm));
    vm->RegisterFunction(new LatentNativeFunction3<StaticFunctionTag,Indexes,Refs,UInt32,UInt32>("Inspect","ALE_Batch",inspect,vm));
    return true;
}
