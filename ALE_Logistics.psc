Scriptname ALE_Logistics extends Quest

Actor player
ObjectReference bin
Message mainMenu
Message options
WorkshopParentScript settlements
ObjectReference[] allowed
ObjectReference[] denied
ObjectReference[] vendors
Var[] types
bool menuActive
bool remoteIssued
bool ready
Cell current
ObjectReference[] snapshot
ObjectReference[] trappedOnEntry
Location cachedPlace
bool cachedOwned
Reach lastReach
float refreshAt
float sampledAt
ObjectReference[] localCache
ObjectReference[] pending
ObjectReference[] manualQueue
ObjectReference[] deferred
ObjectReference[] manualDeferred
ObjectReference[] working
bool workingManual
int workIndex
bool transferring
ObjectReference[] gatheredBodies
bool sourceFailed
bool sourceEmpty
string lastAuto
string lastBodies
bool manualRequested
int generation

Event OnQuestInit()
    player = Game.GetPlayer()
    bin = Game.GetFormFromFile(0x802, "AutoLootEyebot.esp") as ObjectReference
    mainMenu = Game.GetFormFromFile(0x806, "AutoLootEyebot.esp") as Message
    options = Game.GetFormFromFile(0x807, "AutoLootEyebot.esp") as Message
    settlements = Game.GetFormFromFile(0x2058E, "Fallout4.esm") as WorkshopParentScript
    allowed = new ObjectReference[0]
    denied = new ObjectReference[0]
    RegisterForRemoteEvent(player, "OnPlayerLoadGame")
    BeginSession()
EndEvent

Event Actor.OnPlayerLoadGame(Actor sender)
    BeginSession()
EndEvent

Function BeginSession()
    arrangementID += 1
    batchActive = false
    ready = false
    menuActive = false
    generation += 1
    CancelTimer(101)
    CancelTimer(102)
    CancelTimer(103)
    CancelTimer(104)
    lastReach = None
    if gatheredBodies == None
        gatheredBodies = new ObjectReference[0]
    endif
    if snapshot == None
        snapshot = new ObjectReference[0]
    endif
    if trappedOnEntry == None
        trappedOnEntry = new ObjectReference[0]
    endif
    if pending == None
        pending = new ObjectReference[0]
        manualQueue = new ObjectReference[0]
        working = new ObjectReference[0]
        deferred = new ObjectReference[0]
    endif
    if manualDeferred == None
        manualDeferred = new ObjectReference[0]
    endif
    ; A saved Papyrus stack resumes its current source, then yields to
    ; the new session. Preserve the remaining references and their mode.
    if working.Length > 0
        Stage("resume sources=" + (working.Length - workIndex) + " manual=" + workingManual)
    endif
    StartTimer(1.0, 101)
EndFunction

Function Stage(string detail)
    if !System:IO:File.AppendLine("AutoLootEyebot-session.log", detail)
        Debug.Trace("[ALE] session log write failed: " + detail, 2)
    endif
EndFunction

Event OnTimer(int timerID)
    int epoch = generation
    if timerID == 103
        if ready
            CheckPlayerCell(epoch)
            if epoch == generation
                StartTimer(0.40, 103)
            endif
        endif
        return
    elseif timerID == 104
        if ready
            if !transferring && !batchActive
                DrainCollection(epoch)
            endif
            if epoch == generation
                StartTimer(0.25, 104)
            endif
        endif
        return
    endif
    if timerID != 101 || ready
        return
    endif
    if Utility.IsInMenuMode() || !player.GetParentCell() || !player.Is3DLoaded()
        StartTimer(1.0, 101)
        return
    endif
    Stage("=== ALE 1.4.5 load lootRadius=2048 ===")
    if F4SE.GetPluginVersion("ALE_Batch") < 6
        Stage("ERROR ALE_Batch.dll unavailable")
        Debug.MessageBox("眼球机批处理插件 ALE_Batch.dll 未加载，收集未启动。需要 F4SE 和 Fallout 4 1.10.163。")
        return
    endif
    if !bin || !mainMenu || !options || !settlements
        Debug.MessageBox("AutoLootEyebot: missing warehouse, menus or WorkshopParent")
        return
    endif
    types = new Var[0]
    string[] names = new string[0]
    names.Add("NPC_")
    names.Add("ACHR")
    names.Add("CONT")
    names.Add("FLOR")
    names.Add("WEAP")
    names.Add("ARMO")
    names.Add("AMMO")
    names.Add("BOOK")
    names.Add("NOTE")
    names.Add("KEYM")
    names.Add("ALCH")
    names.Add("MISC")
    names.Add("OMOD")
    names.Add("INGR")
    int n = 0
    while n < names.Length
        types.Add(System:Form.GetTypeByTypeString(names[n]))
        n += 1
    endwhile
    ; Retire the direct binding saved by 1.0.x. MCM owns the key from now on.
    UnregisterForKey(210)
    if !current
        current = player.GetParentCell()
    endif
    vendors = None
    ready = true
    Stage("ready " + current)
    StartTimer(0.1, 103)
    StartTimer(0.25, 104)
    if !remoteIssued
        GiveRemote()
    endif
EndEvent

Function IndexVendors()
    Stage("merchant index begin")
    Form[] factions = System:Form.GetAllByType(System:Form.GetTypeByTypeString("FACT"))
    ObjectReference[] merchantBoxes = new ObjectReference[0]
    int i = 0
    while i < factions.Length
        ObjectReference merchant = GardenOfEden.GetFactionMerchantContainer(factions[i] as Faction)
        if merchant && merchantBoxes.Find(merchant) < 0
            merchantBoxes.Add(merchant)
        endif
        i += 1
        if i % 64 == 0
            Utility.Wait(0.02)
        endif
    endwhile
    vendors = merchantBoxes
    Stage("merchant index complete " + vendors.Length)
EndFunction

ObjectReference[] Function Capture(Cell area)
    if area
        return System:Cell.FindAllRefs(area, types)
    endif
    return new ObjectReference[0]
EndFunction

Struct Reach
    Cell area
    WorldSpace world
    float x
    float y
    float sx
    float sy
    bool outdoors
EndStruct

Reach Function PlayerReach()
    Cell here = player.GetParentCell()
    if !here
        return None
    endif
    Reach zone = new Reach
    zone.area = here
    zone.outdoors = !here.IsInterior()
    zone.world = player.GetWorldSpace()
    System:Vectors:Vector3 pos = System:ObjectReference.GetPosition(player)
    zone.x = pos.X
    zone.y = pos.Y
    zone.sx = zone.x
    zone.sy = zone.y
    return zone
EndFunction

; Distance to the short path since the previous sample. For a command or
; teleport the segment degenerates to the player's current point.
bool Function InCircle(ObjectReference ref, Reach zone)
    System:Vectors:Vector3 point = System:ObjectReference.GetPosition(ref)
    if !point
        return false
    endif
    float dx = point.X - zone.x
    float dy = point.Y - zone.y
    float vx = zone.sx - zone.x
    float vy = zone.sy - zone.y
    float square = vx * vx + vy * vy
    if square > 0.0
        float t = Math.Max(0.0, Math.Min(1.0, (dx * vx + dy * vy) / square))
        dx -= t * vx
        dy -= t * vy
    endif
    return dx * dx + dy * dy <= 4194304.0
EndFunction

bool Function InReach(ObjectReference ref, Reach zone)
    Cell source = ref.GetParentCell()
    if source == zone.area
        return true
    endif
    return zone.outdoors && source && !source.IsInterior() && InCircle(ref, zone) && ref.GetWorldSpace() == zone.world
EndFunction

ObjectReference[] Function MergeRefs(ObjectReference[] a, ObjectReference[] b)
    return System:Array.Union(a as Var[], b as Var[]) as ObjectReference[]
EndFunction

ObjectReference[] Function Coverage(Reach zone, ObjectReference[] localRefs)
    ObjectReference[] allRefs = System:Array.Distinct(localRefs as Var[]) as ObjectReference[]
    if zone.outdoors
        ObjectReference[] extra = ALE_Batch.Nearby(GardenOfEden3.GetGridCells(), zone.area.GetFormID(), zone.x, zone.y, zone.sx, zone.sy)
        if extra && extra.Length > 0
            allRefs = MergeRefs(localRefs, extra)
        endif
    endif
    ; Persistent actors can be absent from the destination cell's list.
    ObjectReference[] tracked = System:Array.Distinct(gatheredBodies as Var[]) as ObjectReference[]
    int i = tracked.Length
    while i > 0
        i -= 1
        ObjectReference body = tracked[i]
        if body && allRefs.Find(body) < 0 && !body.IsDeleted() && InReach(body, zone)
            allRefs.Add(body)
        endif
    endwhile
    return allRefs
EndFunction

Function QueueDepartures(ObjectReference[] leaving)
    int i = 0
    while i < leaving.Length
        ObjectReference ref = leaving[i]
        if ref && ref != player && ref != bin && pending.Find(ref) < 0
            pending.Add(ref)
        endif
        i += 1
    endwhile
EndFunction

Function CheckPlayerCell(int epoch)
    Reach zone = PlayerReach()
    if !zone || !player.Is3DLoaded() || Utility.IsInMenuMode()
        sampledAt = -10.0
        return
    endif
    bool changed = current != zone.area
    float now = Utility.GetCurrentRealTime()
    bool refresh = changed || !lastReach || now >= refreshAt
    if lastReach && lastReach.outdoors && zone.outdoors && zone.world == lastReach.world
        float dx = zone.x - lastReach.x
        float dy = zone.y - lastReach.y
        float dist2 = dx * dx + dy * dy
        if !refresh && dist2 < 4096.0
            return
        endif
        if dist2 <= 4194304.0 && now - sampledAt < 2.0
            zone.sx = lastReach.x
            zone.sy = lastReach.y
        endif
    elseif !refresh
        return
    endif
    ObjectReference[] prior = MergeRefs(snapshot, gatheredBodies)
    if changed && current && current.IsLoaded()
        prior = MergeRefs(prior, Capture(current))
    endif
    if refresh
        localCache = Capture(zone.area)
        refreshAt = Utility.GetCurrentRealTime() + 5.0
    endif
    ObjectReference[] active = Coverage(zone, localCache)
    if epoch != generation || player.GetParentCell() != zone.area
        lastReach = None
        return
    endif
    if refresh
        Stage("scope cell=" + zone.area + " local=" + localCache.Length + " extra=" + (active.Length - localCache.Length) + " scanSeconds=" + (Utility.GetCurrentRealTime() - now))
    endif
    ObjectReference[] crossed = new ObjectReference[0]
    if zone.sx != zone.x || zone.sy != zone.y
        ; The segment discovers passing targets but only the endpoint retains them.
        zone.sx = zone.x
        zone.sy = zone.y
        int n = active.Length
        while n > 0
            n -= 1
            ObjectReference candidate = active[n]
            if candidate && localCache.Find(candidate) < 0 && !InReach(candidate, zone)
                crossed.Add(candidate)
                active.Remove(n)
            endif
        endwhile
    endif
    ObjectReference[] added = System:Array.Except(active as Var[], snapshot as Var[]) as ObjectReference[]
    if added.Length || crossed.Length
        ObjectReference[] entryTraps = RememberTraps(MergeRefs(added, crossed))
        trappedOnEntry = MergeRefs(trappedOnEntry, entryTraps)
    endif
    ObjectReference[] leaving = System:Array.Except(prior as Var[], active as Var[]) as ObjectReference[]
    leaving = MergeRefs(leaving, crossed)
    if changed || leaving.Length || !lastReach
        Stage("area " + current + " -> " + zone.area + " cellRefs=" + localCache.Length + " combined=" + active.Length + " leaving=" + leaving.Length)
    endif
    if epoch != generation
        return
    endif
    current = zone.area
    snapshot = active
    lastReach = zone
    sampledAt = now
    QueueDepartures(leaving)
    ; Forget a moved source only after transferring responsibility to the
    ; queue. The worker checks range again if the player has returned.
    int departed = leaving.Length
    while departed > 0 && gatheredBodies.Length > 0
        departed -= 1
        int old = gatheredBodies.Find(leaving[departed])
        if old >= 0
            gatheredBodies.Remove(old)
        endif
    endwhile
    if refresh && trappedOnEntry.Length
        ObjectReference[] retained = MergeRefs(MergeRefs(active, pending), MergeRefs(deferred, working))
        trappedOnEntry = System:Array.Intersect(trappedOnEntry as Var[], retained as Var[]) as ObjectReference[]
    endif
    if refresh && deferred.Length
        ObjectReference[] retryLater = deferred
        deferred = new ObjectReference[0]
        int k = retryLater.Length
        while k > 0
            k -= 1
            ObjectReference waiting = retryLater[k]
            int requested = manualDeferred.Find(waiting)
            if waiting && !waiting.IsDeleted()
                Cell source = waiting.GetParentCell()
                if source && source.IsLoaded() && (!(waiting.GetBaseObject() as Flora) || waiting.Is3DLoaded())
                    if requested >= 0
                        manualDeferred.Remove(requested)
                        if manualQueue.Find(waiting) < 0
                            manualQueue.Add(waiting)
                        endif
                        manualRequested = true
                    elseif pending.Find(waiting) < 0
                        pending.Add(waiting)
                    endif
                elseif deferred.Find(waiting) < 0
                    deferred.Add(waiting)
                endif
            else
                if requested >= 0
                    manualDeferred.Remove(requested)
                endif
                Stage("deferred source no longer available " + waiting)
            endif
        endwhile
    endif
EndFunction

ObjectReference[] Function RememberTraps(ObjectReference[] refs)
    ObjectReference[] result = new ObjectReference[0]
    int n = refs.Length
    while n > 0
        n -= 1
        if n % 32 == 0
            Utility.Wait(0.02)
        endif
        ObjectReference target = refs[n]
        if target && (System:ObjectReference.GetBaseObject(target) as Container) && Trapped(target)
            result.Add(target)
        endif
    endwhile
    return result
EndFunction

Function RequestCollection()
    Reach zone = PlayerReach()
    if !zone
        Debug.Notification("区域未加载，无法收集")
        return
    endif
    Debug.Notification("正在收集当前区域和附近物资")
    ObjectReference[] inside = Capture(zone.area)
    ObjectReference[] refs = Coverage(zone, inside)
    Stage("manual cell=" + zone.area + " cellRefs=" + inside.Length + " combined=" + refs.Length)
    manualQueue = MergeRefs(manualQueue, refs)
    manualRequested = true
EndFunction

Function DrainCollection(int epoch)
    if !manualRequested && pending.Length == 0 && working.Length == 0
        return
    endif
    transferring = true
    bool manual = manualRequested
    ObjectReference[] targets = pending
    if working.Length
        targets = working
        manual = workingManual
    elseif manual
        manualRequested = false
        targets = manualQueue
        manualQueue = new ObjectReference[0]
    else
        pending = new ObjectReference[0]
    endif
    working = targets
    workingManual = manual
    cachedPlace = None
    int i = workIndex
    int total = 0
    int held = 0
    int skipped = 0
    int empty = 0
    int failures = 0
    int returned = 0
    Stage("collect begin manual=" + manual + " targets=" + targets.Length)
    while i < targets.Length
        if epoch != generation
            transferring = false
            return
        endif
        ObjectReference target = targets[i]
        if !manual && (manualRequested || batchActive)
            while i < targets.Length
                if pending.Find(targets[i]) < 0
                    pending.Add(targets[i])
                endif
                i += 1
            endwhile
        else
            Reach live = PlayerReach()
            if !target || target == bin || target == player || target.IsDeleted() || target.IsDisabled() || target.GetContainer()
                skipped += 1
            elseif !live || !target.GetParentCell()
                DeferSource(target, manual)
                held += 1
            elseif !manual && (InReach(target, live))
                returned += 1
                if snapshot.Find(target) < 0
                    snapshot.Add(target)
                endif
            elseif trappedOnEntry.Find(target) >= 0
                skipped += 1
            else
                sourceFailed = false
                sourceEmpty = false
                Form sourceBase = target.GetBaseObject()
                int deliveredCount = Collect(target, sourceBase)
                total += deliveredCount
                if deliveredCount > 0
                    Stage("deposit manual=" + manual + " source=" + target + " base=" + sourceBase + " count=" + deliveredCount)
                endif
                if sourceFailed
                    failures += 1
                    Stage("collect failed source=" + target)
                    if !target.GetParentCell() || !target.GetParentCell().IsLoaded() || ((target.GetBaseObject() as Flora) && !target.Is3DLoaded() && !GardenOfEden2.IsHarvested(target))
                        DeferSource(target, manual)
                        held += 1
                    endif
                elseif sourceEmpty
                    empty += 1
                elseif deliveredCount == 0
                    skipped += 1
                endif
            endif
            i += 1
        endif
        workIndex = i
    endwhile
    workIndex = 0
    working = new ObjectReference[0]
    transferring = false
    Stage("collect complete manual=" + manual + " transferred=" + total + " skipped=" + skipped + " empty=" + empty + " returned=" + returned + " deferred=" + held + " failed=" + failures)
    if !manual
        lastAuto = "上次自动收集：入库 " + total + " 件，跳过 " + skipped + "，空 " + empty + "，返回范围 " + returned + "，失败 " + failures
    endif
    if manual
        Debug.Notification("入库 " + total + " 件，跳过 " + skipped + "，空 " + empty + "，待处理 " + held + "，失败 " + failures)
    elseif failures > 0
        Debug.Notification("眼球机有 " + failures + " 个来源收集失败，请查看日志")
    endif
EndFunction

Function DeferSource(ObjectReference target, bool manual)
    if manual && manualDeferred.Find(target) < 0
        manualDeferred.Add(target)
    endif
    if deferred.Find(target) < 0
        deferred.Add(target)
    endif
EndFunction

Function ShowCollectionReport()
    Utility.Wait(0.1)
    string autoText = lastAuto
    string bodyText = lastBodies
    if autoText == ""
        autoText = "尚无自动收集记录"
    endif
    if bodyText == ""
        bodyText = "尚无尸体整理记录"
    endif
    int remaining = pending.Length + working.Length - workIndex + manualQueue.Length
    Debug.MessageBox(autoText + "\n排队和处理中 " + remaining + "，待重新加载 " + deferred.Length + "\n" + bodyText)
EndFunction

Function GiveRemote()
    Form device = Game.GetFormFromFile(0x808, "AutoLootEyebot.esp")
    Actor owner = Game.GetPlayer()
    if !device
        Debug.MessageBox("眼球机遥控器记录缺失，请检查 AutoLootEyebot.esp 版本")
        return
    endif
    if owner.GetItemCount(device) == 0
        owner.AddItem(device, 1, false)
    elseif remoteIssued
        Debug.Notification("背包中已有眼球机遥控器")
    endif
    remoteIssued = owner.GetItemCount(device) > 0
    Stage("remote issued=" + remoteIssued)
EndFunction

; Shared by MCM, the aid item and CQF. Wait for paused interfaces to close.
Function OpenMenu()
    Stage("OpenMenu requested")
    Utility.Wait(0.1)
    OpenLogistics()
EndFunction

Function QuickArrange()
    Utility.Wait(0.1)
    if ready && !menuActive
        Arrange()
    endif
EndFunction

Function QuickCollect()
    Utility.Wait(0.1)
    if ready && !menuActive
        RequestCollection()
    endif
EndFunction

Function QuickStorage()
    Utility.Wait(0.1)
    if ready && !menuActive
        OpenStorage()
    endif
EndFunction

Function OpenStorage()
    if !bin.Activate(player, true)
        Debug.Notification("眼球机仓库打开失败")
    endif
EndFunction

Function OpenLogistics()
    if !ready || menuActive
        Stage("menu unavailable ready=" + ready + " active=" + menuActive)
        return
    endif
    menuActive = true
    ObjectReference aimed = System:Game.GetCurrentCrosshairRef()
    int choice = 3
    int setting = 2
    while choice == 3 && setting == 2
        Stage("main menu show")
        choice = mainMenu.Show()
        Stage("main menu result=" + choice)
        if choice == 3
            setting = options.Show()
            Stage("container menu result=" + setting)
        endif
    endwhile
    ; Collection can wait behind another cell. Only dialogs own the menu lock.
    menuActive = false
    if choice == 0
        OpenStorage()
    elseif choice == 1
        RequestCollection()
    elseif choice == 2
        Arrange()
    elseif choice == 3 && (setting == 0 || setting == 1)
        Mark(aimed, setting == 1)
    elseif choice < 0 || setting < 0
        Debug.Notification("眼球机菜单打开失败，请查看会话日志")
    endif
EndFunction

Function Mark(ObjectReference target, bool permit)
    if !target || target == bin || !(target.GetBaseObject() as Container)
        Debug.Notification("请先瞄准容器，再打开眼球机菜单")
        return
    endif
    int index = denied.Find(target)
    if index >= 0
        denied.Remove(index)
    endif
    index = allowed.Find(target)
    if index >= 0
        allowed.Remove(index)
    endif
    if permit
        allowed.Add(target)
        Debug.Notification("已允许收集此容器")
    else
        denied.Add(target)
        Debug.Notification("已禁止收集此容器")
    endif
EndFunction

bool Function InSettlement(ObjectReference target)
    WorkshopScript linked = target.GetLinkedRef(settlements.WorkshopItemKeyword) as WorkshopScript
    if linked
        return linked.OwnedByPlayer
    endif
    Location place = target.GetCurrentLocation()
    if !place
        return false
    endif
    if place == cachedPlace
        return cachedOwned
    endif
    Location[] locations = settlements.WorkshopLocations
    WorkshopScript[] workshops = settlements.Workshops
    int index = locations.Find(place)
    cachedOwned = false
    if index >= 0
        cachedOwned = workshops[index] && workshops[index].OwnedByPlayer
    else
        int n = locations.Length
        while n > 0 && !cachedOwned
            n -= 1
            if locations[n] && locations[n].IsChild(place) && workshops[n]
                cachedOwned = workshops[n].OwnedByPlayer
            endif
        endwhile
    endif
    cachedPlace = place
    return cachedOwned
EndFunction

bool Function Infrastructure(ObjectReference target, Form base)
    if (target as WorkshopScript) || GardenOfEden.IsWorkshop(target) || vendors.Find(target) >= 0
        return true
    endif
    Keyword storageLink = settlements.WorkshopLinkContainer
    if target.GetLinkedRef(storageLink) || target.CountRefsLinkedToMe(storageLink) > 0
        return true
    endif
    if (target as WorkshopObjectScript) && target.CanProduceForWorkshop()
        return true
    endif
    FormList[] stock = settlements.WorkshopVendorContainers
    int n = stock.Length
    while n > 0
        n -= 1
        if stock[n] && stock[n].HasForm(base)
            return true
        endif
    endwhile
    return false
EndFunction

bool Function TrapComponent(ObjectReference ref)
    return ref && ((ref as TrapBase) || (ref as TrapTrigBase) || (ref as TrapTrigTension) || (ref as TrapTripwire) || (ref as TrapTrigPlate))
EndFunction

bool Function Trapped(ObjectReference target)
    if TrapComponent(target) || TrapComponent(target.GetLinkedRef())
        return true
    endif
    ObjectReference[] sources = target.GetRefsLinkedToMe()
    int n = sources.Length
    while n > 0
        n -= 1
        if TrapComponent(sources[n])
            return true
        endif
    endwhile
    return false
EndFunction

bool Function Portable(Form item)
    if item as Potion && item == Game.GetFormFromFile(0x808, "AutoLootEyebot.esp")
        return false
    endif
    ; Actor body meshes can be ARMO records without a non-playable flag.
    if item as Armor
        if item.GetName() == ""
            return false
        endif
        return GardenOfEden3.IsPlayable(item)
    endif
    if item as Weapon || item as Ammo
        return GardenOfEden3.IsPlayable(item)
    endif
    return (item as Book) || (item as MiscObject) || (item as Potion) || (item as Key) || (item as Holotape) || (item as ObjectMod) || (item as Ingredient)
EndFunction

int Function Collect(ObjectReference target, Form base)
    Actor body = target as Actor
    if body && !body.IsDead()
        return 0
    endif
    if target.IsActivationBlocked() || GardenOfEden.IsCrimeToActivate(target)
        return 0
    endif
    if body
        return EmptyInventory(body)
    endif
    if base as Container
        if target.IsQuestItem()
            return 0
        endif
        if denied.Find(target) >= 0 || target.IsLocked() || Trapped(target)
            return 0
        endif
        if InSettlement(target) && allowed.Find(target) < 0
            return 0
        endif
        if vendors == None
            IndexVendors()
        endif
        if Infrastructure(target, base) || target.IsLocked() || GardenOfEden.IsCrimeToActivate(target)
            return 0
        endif
        return EmptyInventory(target)
    endif
    if target.IsQuestItem()
        return 0
    endif
    if base as Flora
        return Harvest(target, base as Flora)
    endif
    if !Portable(base)
        return 0
    endif
    ObjectReference droppedBy = System:ObjectReference.GetDroppedItemSource(target)
    Actor dropper = droppedBy as Actor
    if droppedBy == player || (InSettlement(target) && (!dropper || dropper.IsPlayerTeammate()))
        return 0
    endif
    int before = bin.GetItemCount(base)
    bin.AddItem(target, 1, true)
    return Delivered(base, before, target)
EndFunction

int Function Delivered(Form item, int before, ObjectReference source)
    int delta = bin.GetItemCount(item) - before
    if delta <= 0
        sourceFailed = true
        Stage("transfer failed source=" + source + " item=" + item + " delta=" + delta)
        return 0
    endif
    return delta
EndFunction

bool Function ProtectedInstance(ObjectReference source, int index)
    string refHex = GardenOfEden2.GetNthItemRefID(source, index)
    int refID = System:UInt32.TryParse(refHex, 16)
    if refID == 0
        return false
    endif
    ObjectReference original = Game.GetForm(refID) as ObjectReference
    return original && (original.IsQuestItem() || GardenOfEden.IsCrimeToActivate(original))
EndFunction

; Inspect all instances before a single engine-managed transfer. RemoveItem
; selects by base form, so a mixed group must not include a protected stack.
int Function MoveInventoryItem(ObjectReference source, Form item, int quantity, bool partial = false, int reserve = 0)
    int formID = item.GetFormID()
    int[] indices = GardenOfEden.GetItemIndexesByFormID(source, formID)
    int i = indices.Length
    if i == 0
        sourceFailed = true
        Stage("missing inventory index source=" + source + " item=" + item)
        return 0
    endif
    while i > 0
        i -= 1
        int index = indices[i]
        if GardenOfEden.GetNthItemFormID(source, index) != formID
            sourceFailed = true
            Stage("inventory changed source=" + source + " item=" + item)
            return 0
        endif
        int questStatus = GardenOfEden2.GetNthItemIsQuestItem(source, index)
        if questStatus < 0
            sourceFailed = true
            Stage("quest lookup failed source=" + source + " item=" + item)
            return 0
        endif
        if questStatus != 0 || ProtectedInstance(source, index)
            return 0
        endif
    endwhile
    Actor body = source as Actor
    if body && body != player && !body.IsDead()
        return 0
    endif
    int available = source.GetItemCount(item) - reserve
    if available < quantity
        quantity = available
    endif
    if quantity <= 0
        return 0
    endif
    int before = bin.GetItemCount(item)
    source.RemoveItem(item, quantity, true, bin)
    int moved = Delivered(item, before, source)
    if moved != quantity
        int remaining = source.GetItemCount(item)
        Stage("transfer difference source=" + source + " item=" + item + " requested=" + quantity + " moved=" + moved + " remaining=" + remaining)
        if !partial && moved > 0 && moved < quantity && remaining > 0 && available - remaining == moved && source != player
            int more = MoveInventoryItem(source, item, quantity - moved, true)
            moved += more
        endif
        if moved != quantity
            sourceFailed = true
        endif
    endif
    return moved
EndFunction

int Function EmptyInventory(ObjectReference source)
    int total = 0
    ; Force the engine to materialize previously unopened, leveled inventories.
    if source.GetItemCount() <= 0
        sourceEmpty = true
        return 0
    endif
    Form[] items = source.GetInventoryItems()
    if items.Length == 0
        sourceFailed = true
        Stage("inventory enumeration failed source=" + source)
        return 0
    endif
    int n = items.Length
    while n > 0
        n -= 1
        Form item = items[n]
        if item && Portable(item)
            int quantity = source.GetItemCount(item)
            if quantity > 0
                total += MoveInventoryItem(source, item, quantity)
            endif
        endif
    endwhile
    return total
EndFunction

; Horizon 1.9.4 Script_Z_ItemPackForm.OutputForm. Plugin-local IDs only.
; A consumed pack is an intermediate token, never move it before its script runs.
Form Function PackOutput(Form item)
    int localID = item.GetFormID() % 16777216
    int outputID = 0
    if localID == 0x122349 ; APack_Gather_CropsCarrot
        outputID = 0x12228B
    elseif localID == 0x122353 ; APack_Gather_CropsCorn
        outputID = 0x12228A
    elseif localID == 0x122354 ; APack_Gather_CropsGourd
        outputID = 0x122293
    elseif localID == 0x122355 ; APack_Gather_CropsMelon
        outputID = 0x122294
    elseif localID == 0x122357 ; APack_Gather_CropsTato
        outputID = 0x12228C
    elseif localID == 0x122358 ; APack_Gather_CropsTarberry
        outputID = 0x122296
    elseif localID == 0x122359 ; APack_Gather_CropsRazorgrain
        outputID = 0x122295
    elseif localID == 0x12235A ; APack_Gather_CropsMutfruit
        outputID = 0x12228D
    elseif localID == 0x122375 ; APack_Gather_WildCarrot
        outputID = 0x122298
    elseif localID == 0x122376 ; APack_Gather_WildCorn
        outputID = 0x122297
    elseif localID == 0x122377 ; APack_Gather_WildGourd
        outputID = 0x1222A5
    elseif localID == 0x122378 ; APack_Gather_WildMelon
        outputID = 0x1222A4
    elseif localID == 0x122379 ; APack_Gather_WildMutfruit
        outputID = 0x12229A
    elseif localID == 0x12237A ; APack_Gather_WildRazorgrain
        outputID = 0x12229C
    elseif localID == 0x12237B ; APack_Gather_WildTarberry
        outputID = 0x1222A6
    elseif localID == 0x12237C ; APack_Gather_WildTato
        outputID = 0x1222A2
    elseif localID == 0x12238D ; APack_Gather_WildAsh
        outputID = 0x1222AC
    elseif localID == 0x12238E ; APack_Gather_WildBloodleaf
        outputID = 0x1222A3
    elseif localID == 0x12238F ; APack_Gather_WildBrain
        outputID = 0x1222A9
    elseif localID == 0x122390 ; APack_Gather_WildGlowing
        outputID = 0x1222AB
    elseif localID == 0x122391 ; APack_Gather_WildFern
        outputID = 0x1222AD
    elseif localID == 0x122392 ; APack_Gather_WildHubflower
        outputID = 0x1222A7
    elseif localID == 0x122393 ; APack_Gather_WildSilt
        outputID = 0x1222A8
    elseif localID == 0x122394 ; APack_Gather_WildCave
        outputID = 0x1222AA
    else
        return item
    endif
    if Game.GetFormFromFile(localID, "Z_Horizon.esp") != item
        return item
    endif
    return Game.GetFormFromFile(outputID, "Z_Horizon.esp")
EndFunction

; Walk each list once. Never roll a second copy of a randomized yield.
Form[] Function HarvestProducts(Form crop)
    Form[] todo = new Form[0]
    Form[] products = new Form[0]
    todo.Add(crop)
    bool horizon = Game.IsPluginInstalled("Z_Horizon.esp")
    int i = 0
    while i < todo.Length
        Form node = todo[i]
        i += 1
        if node as LeveledItem
            Form[] entries = GardenOfEden2.GetLeveledListForms(node)
            int j = entries.Length
            while j > 0
                j -= 1
                if entries[j] && todo.Find(entries[j]) < 0
                    todo.Add(entries[j])
                endif
            endwhile
        else
            Form output = node
            if horizon && (node as MiscObject)
                output = PackOutput(node)
            endif
            if !output
                Stage("missing harvest output pack=" + node)
                return None
            elseif output != node
                if todo.Find(output) < 0
                    todo.Add(output)
                endif
            elseif Portable(node)
                products.Add(node)
            endif
        endif
    endwhile
    return products
EndFunction

int Function Harvest(ObjectReference plant, Flora base)
    if GardenOfEden2.IsHarvested(plant)
        return 0
    endif
    Form crop = GardenOfEden2.GetProduceForm(base)
    if !crop
        sourceFailed = true
        Stage("harvest missing produce plant=" + plant + " base=" + base)
        return 0
    endif
    Form[] products = HarvestProducts(crop)
    if !products || products.Length == 0
        sourceFailed = true
        Stage("harvest unresolved plant=" + plant + " crop=" + crop)
        return 0
    endif
    int[] baseline = new int[0]
    int i = 0
    while i < products.Length
        baseline.Add(player.GetItemCount(products[i]))
        i += 1
    endwhile
    if GardenOfEden2.IsHarvested(plant) || plant.IsActivationBlocked() || plant.IsQuestItem() || GardenOfEden.IsCrimeToActivate(plant)
        return 0
    endif
    bool accepted = plant.Activate(player)
    int polls = 0
    bool received = false
    bool waiting = true
    while waiting
        i = 0
        while i < products.Length && !received
            received = player.GetItemCount(products[i]) > baseline[i]
            i += 1
        endwhile
        waiting = !received && polls < 10 && (accepted || GardenOfEden2.IsHarvested(plant))
        if waiting
            Utility.Wait(0.10)
            polls += 1
        endif
    endwhile
    if !received
        sourceFailed = true
        Stage("harvest no yield plant=" + plant + " crop=" + crop + " candidates=" + products.Length + " activated=" + accepted + " harvested=" + GardenOfEden2.IsHarvested(plant) + " polls=" + polls)
        return 0
    endif
    int total = 0
    i = 0
    while i < products.Length
        Form item = products[i]
        int gained = player.GetItemCount(item) - baseline[i]
        if gained > 0
            int moved = MoveInventoryItem(player, item, gained, false, baseline[i])
            total += moved
            Stage("harvest plant=" + plant + " item=" + item + " gained=" + gained + " stored=" + moved)
            if moved < gained
                sourceFailed = true
            endif
        endif
        i += 1
    endwhile
    return total
EndFunction

int arrangementID
bool batchActive


Function Arrange()
    if batchActive
        Debug.Notification("眼球机正在集中搬运尸体")
        return
    endif
    if F4SE.GetPluginVersion("ALE_Batch") < 6
        Debug.MessageBox("眼球机批处理插件未加载，无法搬运尸体")
        return
    endif
    Cell area = player.GetParentCell()
    if !area
        Debug.Notification("当前区域尚未加载")
        return
    endif
    batchActive = true
    arrangementID += 1
    int request = arrangementID
    RunBatch(area,request)
    if request == arrangementID
        batchActive = false
    endif
EndFunction

; Two probes per sector at most, independent of the number of bodies.
int Function PlanSectors(float[] center, float heading)
    int ignore = GardenOfEden3.GetCollisionObjectFilter(player)
    int n = 0
    int clear = 0
    while n < 8
        float angle = heading + n * 45.0
        GardenOfEden3:RayCastParams ray = new GardenOfEden3:RayCastParams
        ray.fRayStartPosX = center[0]
        ray.fRayStartPosY = center[1]
        ray.fRayStartPosZ = center[2] + 56.0
        ray.fRayAngleZ = angle
        ray.fRayLength = 244.0
        ray.sCollisionLayers = "30"
        if ignore >= 0
            ray.iCollisionObjectFilter = ignore
        endif
        GardenOfEden3:RayCastResult hit = GardenOfEden3.RayCast(ray)
        if !hit || !hit.bValid
            return -1
        endif
        float radius = 194.0
        if hit.bHasHit
            radius = hit.fHitDistance - 50.0
        endif
        if radius >= 90.0
            float sample = Math.Min(147.0, radius)
            ray.fRayStartPosX += Math.Sin(angle) * sample
            ray.fRayStartPosY += Math.Cos(angle) * sample
            ray.bCastDownward = true
            ray.fRayLength = 112.0
            hit = GardenOfEden3.RayCast(ray)
            if !hit || !hit.bValid
                return -1
            endif
            if hit.bHasHit && Math.Abs(hit.fHitPosZ - center[2]) <= 42.0
                center[4+n*2] = radius
                center[5+n*2] = (hit.fHitPosZ - center[2]) / sample
                clear += 1
            endif
        endif
        n += 1
    endwhile
    return clear
EndFunction

Function RunBatch(Cell area, int request)
    float started = Utility.GetCurrentRealTime()
    System:Vectors:Vector3 pos = System:ObjectReference.GetPosition(player)
    float[] center = new float[21]
    center[20] = MCM.GetModSettingFloat("AutoLootEyebot", "fCorpseRadius:Gather")
    if center[20] < 500.0 || center[20] > 16000.0
        Stage("ERROR invalid MCM fCorpseRadius:Gather=" + center[20])
        Debug.MessageBox("搬尸范围读取失败，请检查 MCM 设置。")
        return
    endif
    center[0] = pos.X
    center[1] = pos.Y
    center[2] = pos.Z
    float heading = player.GetAngleZ()
    center[3] = Math.DegreesToRadians(heading)
    int sectors = PlanSectors(center, heading)
    if sectors <= 0
        Stage("batch ground sectors=" + sectors)
        lastBodies = "附近没有可用落点，未移动尸体"
        if sectors < 0
            lastBodies = "地面探测失败，未移动尸体"
        endif
        Debug.Notification(lastBodies)
        return
    endif
    Cell[] cells = new Cell[0]
    if !area.IsInterior()
        cells = GardenOfEden3.GetGridCells()
    endif
    Actor[] activeActors = GardenOfEden2.GetAllActors(true)
    Stage("batch begin id=" + request + " cell=" + area + " radius=" + center[20] + " sectors=" + sectors + " actors=" + activeActors.Length + " setupSeconds=" + (Utility.GetCurrentRealTime() - started))
    if request != arrangementID || player.GetParentCell() != area
        if request == arrangementID
            batchActive = false
        endif
        Stage("batch cancelled by load or travel")
        return
    endif
    ObjectReference[] moved = ALE_Batch.Gather(cells, activeActors, area.GetFormID(), request, center)
    if request != arrangementID
        return
    endif
    float elapsed = Utility.GetCurrentRealTime() - started
    if player.GetParentCell() != area && (!moved || moved.Length == 0)
        batchActive = false
        Stage("batch cancelled on cell transition")
        Debug.Notification("区域已切换，未执行搬运")
        return
    endif
    if !moved || moved.Length == 0
        batchActive = false
        lastBodies = "当前范围内没有可搬运的尸体"
        Stage("batch complete found=0 elapsed=" + elapsed)
        Debug.Notification(lastBodies)
        return
    endif

    Stage("batch dispatched=" + moved.Length + " elapsed=" + elapsed)
    Utility.Wait(0.25)
    if request != arrangementID
        return
    endif
    int[] early = ALE_Batch.Inspect(moved, request, 1)
    if request != arrangementID
        return
    endif
    if !early || early.Length != 9
        Stage("batch early observation interrupted id=" + request)
        Debug.Notification("搬运后首次位置读取中断")
        return
    endif
    Utility.Wait(0.50)
    if request != arrangementID
        return
    endif
    int[] stable = ALE_Batch.Inspect(moved, request, 2)
    if request != arrangementID
        return
    endif
    if !stable || stable.Length < 9 || stable.Length != 9 + stable[0]
        Stage("batch final observation interrupted id=" + request)
        Debug.Notification("搬运后最终位置读取中断")
        return
    endif
    ; Off-site failures must not become automatic loot departures.
    if stable[0] == moved.Length
        gatheredBodies = MergeRefs(gatheredBodies, moved)
    elseif stable[0] > 0
        ObjectReference[] arrived = new ObjectReference[0]
        int index = 9
        while index < stable.Length
            arrived.Add(moved[stable[index]])
            index += 1
        endwhile
        if request != arrangementID
            return
        endif
        gatheredBodies = MergeRefs(gatheredBodies, arrived)
    endif
    Stage("batch complete id=" + request + " found=" + moved.Length + " kept=" + stable[2] + " early=" + early[0] + " stable=" + stable[0] + " nearby=" + stable[1] + " unloaded=" + stable[3] + " modelAway=" + stable[4] + " drift=" + stable[5] + " away=" + stable[6] + " invalid=" + stable[7] + " moveSeconds=" + elapsed + " reportSeconds=" + (Utility.GetCurrentRealTime() - started))
    if stable[8] != 0
        Stage("batch detail log write failed")
        Debug.Trace("[ALE] AutoLootEyebot-batch.log write failed", 2)
    endif
    lastBodies = "发现 " + moved.Length + " 具，躯干和引用到位 " + stable[0] + " 具，当前身边 " + stable[1] + " 具，未确认 " + (moved.Length - stable[0]) + " 具"
    Debug.Notification(lastBodies)
EndFunction
