Scriptname ALE_Logistics extends Quest

CustomEvent Gathered
CustomEvent Collection
FormList extraTag
Form reservedItem
int collectionSerial
Var[] extraTypes

Function ConfigureCollection(FormList tag, Form marker)
    extraTag = tag
    reservedItem = marker
    extraTypes = new Var[0]
    extraTypes.Add(System:Form.GetTypeByTypeString("ACTI"))
    extraTypes.Add(System:Form.GetTypeByTypeString("FURN"))
    extraTypes.Add(System:Form.GetTypeByTypeString("STAT"))
    extraTypes.Add(System:Form.GetTypeByTypeString("MSTT"))
EndFunction

Function PublishBatch(ObjectReference[] refs, int serial, int mode, WorkshopScript home, bool permit)
    if !refs || !refs.Length
        return
    endif
    Var[] data = new Var[4]
    data[0] = serial
    data[1] = mode
    data[2] = home
    data[3] = permit
    if mode != -1 && extraTag
        refs = ALE_Batch.Tagged(refs, extraTag.GetFormID())
        if !refs || !refs.Length
            return
        endif
    endif
    data = System:Array.AddRange(data, refs as Var[])
    if mode == -1
        SendCustomEvent("Gathered", data)
    else
        SendCustomEvent("Collection", data)
    endif
EndFunction

Actor player
ObjectReference bin
Message mainMenu
Message options
WorkshopParentScript settlements
ObjectReference[] allowed
ObjectReference[] denied
int nativeStored
int inspectedForms
ObjectReference[] vendors
; Only the base-form membership test is shared. All reference checks run per box.
Form[] ordinaryTemplates
Form[] vendorTemplates
Var[] types
Var[] eggTypes
Form eggBase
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
; 103 owns pending. After publication 104 takes the entire array, never a prefix.
ObjectReference[] pending
ObjectReference[] published
ObjectReference[] pausedAuto
ObjectReference[] retryManual
bool retryDue
ObjectReference[] manualQueue
ObjectReference[] deferred
ObjectReference[] manualDeferred
ObjectReference[] working
bool workingManual
int workIndex
bool scanning
int batchItems
bool transferring
ObjectReference[] gatheredBodies
bool sourceFailed
bool sourceEmpty
string lastAuto
string lastAutoEN
string lastAutoRU
string lastHarvestFailure
string lastHarvestFailureEN
string lastHarvestFailureRU
; Only DrainCollection owns a harvest. Register inventory filters for this plant alone.
ObjectReference harvestPlant
Form[] harvestPacks
Form[] harvestWatch
int[] harvestAdded
int[] harvestExternal
int harvestEvents
string lastBodies
string lastBodiesEN
string lastBodiesRU
bool manualRequested
int generation

int uiLanguage

Struct LootRequest
    ; Each request owns count consecutive entries in its queue's flat array.
    int count
    WorkshopScript home
    bool includeHome
    bool theft
    ; 0 all, 1 home supplies, 2 bodies, 3 containers, 4 loose, 5 plants, 6 regular.
    int scope
EndStruct

; Keep authorization with its references, including across saves and reloads.
LootRequest[] requests
LootRequest[] delayedRequests
ObjectReference[] queuedSources
ObjectReference[] activeSources
ObjectReference[] delayedSources
LootRequest activeRequest
WorkshopScript cachedWorkshop
bool switchManual
bool editingQueue
bool autoHomes
bool batchTheft
int protectedHomes
int protectedCrime
bool haveManualReport
int manualItems
int manualHomes
int manualFailures
int manualSkipped
int manualHeld

string Function TextFor(string cn, string en, string ru)
    if uiLanguage == 1
        return en
    elseif uiLanguage == 2
        return ru
    endif
    return cn
EndFunction

string Function ReportText(string cn, string en, string ru)
    ; Pre-1.5.7 saves have only the original report.
    if en == "" && ru == ""
        return cn
    endif
    return TextFor(cn, en, ru)
EndFunction

Function UseChinese()
    SetLanguage(0)
EndFunction

Function UseEnglish()
    SetLanguage(1)
EndFunction

Function UseRussian()
    SetLanguage(2)
EndFunction

Function SetLanguage(int choice)
    MCM.SetModSettingInt("AutoLootEyebot", "iLanguage:Main", choice)
    if MCM.GetModSettingInt("AutoLootEyebot", "iLanguage:Main") != choice
        Debug.Notification(TextFor("功能语言保存失败，请检查 MCM", "Cannot save language. Check MCM.", "Не удалось сохранить язык. Проверьте MCM."))
        return
    endif
    if ApplyLanguage(choice)
        Debug.Notification(TextFor("眼球机功能语言已切换为中文", "Eyebot language set to English", "Язык глазобота изменён на русский"))
    endif
EndFunction

bool Function ApplyLanguage(int choice)
    int menuID = 0x806
    if choice == 1
        menuID = 0x80D
    elseif choice == 2
        menuID = 0x80F
    elseif choice != 0
        Debug.Notification("AutoLootEyebot MCM iLanguage:Main = " + choice + " (0-2)")
        return false
    endif
    Message selectedMenu = Game.GetFormFromFile(menuID, "AutoLootEyebot.esp") as Message
    Message selectedOptions = Game.GetFormFromFile(menuID + 1, "AutoLootEyebot.esp") as Message
    if !selectedMenu || !selectedOptions || F4SE.GetPluginVersion("ALE_Batch") < 14 || !ALE_Batch.ApplyLabels(choice)
        Stage("ERROR missing language forms or ALE_Batch v14, language=" + choice)
        Debug.Notification(TextFor("无法应用语言，请检查眼球机 ESP 和 DLL", "Cannot apply language. Check Eyebot ESP and DLL.", "Не удалось применить язык. Проверьте ESP и DLL глазобота."))
        return false
    endif
    mainMenu = selectedMenu
    options = selectedOptions
    uiLanguage = choice
    return true
EndFunction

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
    scanning = false
    ready = false
    menuActive = false
    generation += 1
    editingQueue = false
    if requests == None
        requests = new LootRequest[0]
        queuedSources = new ObjectReference[0]
        activeSources = new ObjectReference[0]
    endif
    if delayedRequests == None
        delayedRequests = new LootRequest[0]
        delayedSources = new ObjectReference[0]
    endif
    CancelTimer(101)
    CancelTimer(102)
    CancelTimer(103)
    CancelTimer(104)
    CancelTimer(105)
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
    if published == None
        published = new ObjectReference[0]
        pausedAuto = new ObjectReference[0]
        retryManual = new ObjectReference[0]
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

Event OnPlayerTeleport()
    if ready && !scanning
        StartTimer(0.05, 103)
    endif
EndEvent

Event OnTimer(int timerID)
    int epoch = generation
    if timerID == 105
        if ready && !guideBusy
            guideBusy = true
            if !Utility.IsInMenuMode() && player.Is3DLoaded()
                RefreshGuide(epoch)
            endif
            guideBusy = false
            if epoch == generation
                StartTimer(1.5, 105)
            endif
        endif
        return
    endif
    if timerID == 103
        if ready && !scanning
            scanning = true
            CheckPlayerCell(epoch)
            if epoch == generation
                if pending.Length && !published.Length
                    published = pending
                    pending = new ObjectReference[0]
                endif
                scanning = false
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
    Stage("=== ALE 1.5.18 load lootRadius=2048 ===")
    if F4SE.GetPluginVersion("ALE_Batch") < 20
        Stage("ERROR loot protection requires ALE_Batch.dll v20")
        Debug.MessageBox(TextFor("隐藏物品保护需要 ALE_Batch.dll v20，收集未启动。", "Loot protection requires ALE_Batch.dll v20. Collection stopped.", "Для защиты предметов нужна ALE_Batch.dll v20. Сбор остановлен."))
        return
    endif
    ApplyLanguage(MCM.GetModSettingInt("AutoLootEyebot", "iLanguage:Main"))
    if !bin || !mainMenu || !options || !settlements
        Debug.MessageBox(TextFor("缺少眼球机仓库、菜单或 WorkshopParent", "Missing storage, menus or WorkshopParent.", "Не найдено хранилище, меню или WorkshopParent."))
        return
    endif
    eggBase = Game.GetForm(0x001715CD)
    eggTypes = new Var[1]
    eggTypes[0] = System:Form.GetTypeByTypeString("ACTI")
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
    RegisterForPlayerTeleport()
    guideSettingsLog = ""
    guideScanLog = ""
    guideQuest = Game.GetFormFromFile(0x80A, "AutoLootEyebot.esp") as Quest
    lockFX = Game.GetFormFromFile(0x80B, "AutoLootEyebot.esp") as EffectShader
    doorFX = Game.GetFormFromFile(0x80C, "AutoLootEyebot.esp") as EffectShader
    guideBusy = false
    ready = true
    if guideQuest && lockFX && doorFX
        UpdateGlow(lockFX, litLocks, None)
        UpdateGlow(doorFX, litDoors, None)
        litLocks = new ObjectReference[0]
        litDoors = new ObjectReference[0]
        StartTimer(0.6, 105)
    else
        Stage("ERROR missing exploration quest or shader records")
        Debug.Notification(TextFor("眼球机探索辅助缺少任务或高亮资源", "Missing Eyebot quest or highlight resources.", "Нет задания глазобота или ресурсов подсветки."))
    endif
    Stage("ready " + current)
    StartTimer(0.1, 103)
    StartTimer(0.25, 104)
    if !remoteIssued
        GiveRemote()
    endif
EndEvent

Function IndexVendors()
    Stage("merchant index begin")
    vendors = ALE_Batch.SelectRefs(new ObjectReference[0], 2)
    if !vendors || !vendors.Length
        Stage("ERROR merchant index unavailable; container transfers blocked")
        return
    endif
    Stage("merchant index complete " + vendors.Length)
EndFunction

ObjectReference[] Function Capture(Cell area)
    if area
        ObjectReference[] found = System:Cell.FindAllRefs(area, types)
        Var[] sceneryTypes = eggTypes
        if extraTag && extraTypes && extraTypes.Length
            sceneryTypes = extraTypes
        endif
        ObjectReference[] scenery = System:Cell.FindAllRefs(area, sceneryTypes)
        ObjectReference[] eggs = ALE_Batch.SelectRefs(scenery, 5)
        if eggs && eggs.Length
            found = MergeRefs(found, eggs)
        endif
        if extraTag && extraTypes && extraTypes.Length
            ObjectReference[] extra = ALE_Batch.Tagged(scenery, extraTag.GetFormID())
            if extra && extra.Length
                found = MergeRefs(found, extra)
            endif
        endif
        return found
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
        int tagID = 0
        if extraTag
            tagID = extraTag.GetFormID()
        endif
        ObjectReference[] extra = ALE_Batch.NearbyTagged(GardenOfEden3.GetGridCells(), zone.area.GetFormID(), zone.x, zone.y, zone.sx, zone.sy, tagID)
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
            allRefs = IncludeRef(allRefs, body)
        endif
    endwhile
    return allRefs
EndFunction

ObjectReference[] Function IncludeRef(ObjectReference[] refs, ObjectReference target)
    if refs.Find(target) >= 0
        return refs
    endif
    return System:Array.Add(refs as Var[], target) as ObjectReference[]
EndFunction

Function QueueDepartures(ObjectReference[] leaving)
    if !leaving.Length
        return
    endif
    ; Use the native array operations used by Capture/Coverage. Papyrus Add
    ; produced a batch of only 128 in the 218-source interior transition.
    int priorCount = pending.Length
    pending = MergeRefs(pending, leaving)
    Stage("queue leaving=" + leaving.Length + " prior=" + priorCount + " pending=" + pending.Length + " published=" + published.Length)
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
                crossed = IncludeRef(crossed, candidate)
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
    ; queue. A return trip does not cancel an accepted departure.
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
        retained = MergeRefs(retained, MergeRefs(published, pausedAuto))
        retained = MergeRefs(retained, MergeRefs(manualQueue, retryManual))
        retained = MergeRefs(retained, queuedSources)
        trappedOnEntry = System:Array.Intersect(trappedOnEntry as Var[], retained as Var[]) as ObjectReference[]
    endif
    if refresh
        retryDue = true
    endif
EndFunction

; Only the collection worker mutates deferred and the retry queues.
Function RetryDeferred()
    retryDue = false
    if deferred.Length
        int k = deferred.Length
        while k > 0
            k -= 1
            ObjectReference waiting = deferred[k]
            int requested = manualDeferred.Find(waiting)
            if waiting && !waiting.IsDeleted()
                Cell source = waiting.GetParentCell()
                Form waitingBase = waiting.GetBaseObject()
                if source && source.IsLoaded() && waitingBase && (!(waitingBase as Flora) || waiting.Is3DLoaded())
                    if requested >= 0
                        manualDeferred.Remove(requested)
                        retryManual = IncludeRef(retryManual, waiting)
                    else
                        pausedAuto = IncludeRef(pausedAuto, waiting)
                    endif
                    deferred.Remove(k)
                endif
            else
                deferred.Remove(k)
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
    ObjectReference[] boxes = ALE_Batch.SelectRefs(refs, 1)
    int n = boxes.Length
    while n > 0
        n -= 1
        ObjectReference target = boxes[n]
        if target && Trapped(target)
            result = IncludeRef(result, target)
        endif
    endwhile
    return result
EndFunction

Function Enqueue(LootRequest request, ObjectReference[] refs)
    request.count = refs.Length
    if requests.Length
        queuedSources = System:Array.AddRange(queuedSources as Var[], refs as Var[]) as ObjectReference[]
    else
        queuedSources = refs
    endif
    requests.Add(request)
EndFunction

bool Function SameRules(LootRequest a, LootRequest b)
    return a && b && a.home == b.home && a.includeHome == b.includeHome && a.theft == b.theft && a.scope == b.scope
EndFunction

Function RequestCollection()
    if !ready || menuActive
        return
    endif
    menuActive = true
    QueueManual(generation)
    menuActive = false
EndFunction

Function QueueManual(int epoch)
    Reach zone = PlayerReach()
    if !zone
        Debug.Notification(TextFor("区域未加载，无法收集", "Area not loaded. Cannot collect loot.", "Локация не загружена. Сбор невозможен."))
        return
    endif
    LootRequest request = new LootRequest
    request.home = OwnedWorkshop(player.GetCurrentLocation())
    if request.home
        Message prompt = Game.GetFormFromFile(0x814 + uiLanguage, "AutoLootEyebot.esp") as Message
        int choice = -1
        if prompt
            choice = prompt.Show()
        endif
        if choice == 7
            Stage("manual cancelled at settlement prompt")
            return
        elseif choice < 0 || choice > 6
            Stage("ERROR settlement menu unavailable menu=" + prompt + " choice=" + choice)
            Debug.Notification(TextFor("聚落菜单打开失败，本次未收集，请检查眼球机 ESP", "Settlement menu failed. Collection cancelled. Check the Eyebot ESP.", "Ошибка меню поселения. Сбор отменён. Проверьте ESP глазобота."))
            return
        endif
        request.scope = choice
        request.includeHome = choice != 6 && choice != 2
    endif
    request.theft = MCM.GetModSettingBool("AutoLootEyebot", "bSteal:Loot")
    ObjectReference[] inside = Capture(zone.area)
    ObjectReference[] refs = Coverage(zone, inside)
    ; menuActive keeps the worker out while we publish both arrays. Allow
    ; a dequeue already in flight to finish its short array update first.
    while editingQueue && epoch == generation
        Utility.Wait(0.05)
    endwhile
    if epoch != generation || player.GetParentCell() != zone.area
        Debug.Notification(TextFor("区域已切换，已取消本次收集", "Area changed. Collection cancelled.", "Локация изменилась. Сбор отменён."))
        return
    endif
    int found = refs.Length
    if found == 0
        Debug.Notification(TextFor("附近没有收集目标", "No loot sources nearby", "Поблизости нет источников добычи"))
        return
    endif
    ; A repeat with the same scope has no work to do for the current snapshot.
    ; A different scope replaces only overlapping manual work, never departures.
    if !switchManual && SameRules(activeRequest, request)
        refs = System:Array.Except(refs as Var[], activeSources as Var[]) as ObjectReference[]
    endif
    if refs.Length
        PrioritizeRequest(request, refs)
    else
        Debug.Notification(TextFor("正在收集 ", "Collecting ", "Сбор ") + workIndex + "/" + working.Length + TextFor("，已入库 ", ", stored ", ", собрано ") + batchItems)
    endif
    Stage("manual cell=" + zone.area + " cellRefs=" + inside.Length + " combined=" + found + " queued=" + refs.Length + " home=" + request.home + " scope=" + request.scope + " includeHome=" + request.includeHome + " theft=" + request.theft)
EndFunction

; menuActive owns publication. Preserve pending work outside the new area
; under the original permissions, even when requests span multiple cells.
Function PrioritizeRequest(LootRequest request, ObjectReference[] refs)
    LootRequest[] older = requests
    ObjectReference[] previous = queuedSources
    requests = new LootRequest[0]
    Enqueue(request, refs)
    int n = 0
    int offset = 0
    while n < older.Length
        LootRequest prior = older[n]
        Var[] earlier = System:Array.Take(System:Array.Skip(previous as Var[], offset), prior.count)
        offset += prior.count
        ObjectReference[] rest = System:Array.Except(earlier, refs as Var[]) as ObjectReference[]
        if rest.Length
            Enqueue(prior, rest)
        endif
        n += 1
    endwhile
    if manualRequested
        manualQueue = System:Array.Except(manualQueue as Var[], refs as Var[]) as ObjectReference[]
        manualRequested = manualQueue.Length > 0
    endif
    if workingManual && working.Length
        switchManual = true
    endif
    Debug.Notification(TextFor("已接收收集指令", "Collection requested", "Запрос на сбор принят"))
EndFunction

; A resumed pre-1.5.7 manual batch has no activeRequest but still yields.
; Finish the current source atomically before switching scopes.
Function YieldManual(ObjectReference[] targets, int nextIndex, int delivered)
    ObjectReference[] tail = System:Array.Skip(targets as Var[], nextIndex) as ObjectReference[]
    ObjectReference[] rest = System:Array.Except(tail as Var[], queuedSources as Var[]) as ObjectReference[]
    if rest.Length
        LootRequest prior = activeRequest
        if !prior
            prior = new LootRequest
        endif
        Enqueue(prior, rest)
    endif
    Stage("manual yield transferred=" + delivered + " replaced=" + (tail.Length - rest.Length) + " retained=" + rest.Length)
    working = new ObjectReference[0]
    workIndex = 0
    activeRequest = None
    activeSources = new ObjectReference[0]
    batchTheft = false
    switchManual = false
EndFunction

; Only the worker writes delayedRequests. The old deferred arrays remain the
; source of truth for readiness, cleanup and retries from pre-1.5.7 saves.
Function RememberApproval(ObjectReference target)
    int last = delayedRequests.Length - 1
    LootRequest lastRequest
    if last >= 0
        lastRequest = delayedRequests[last]
    endif
    if !SameRules(lastRequest, activeRequest)
        lastRequest = new LootRequest
        lastRequest.home = activeRequest.home
        lastRequest.includeHome = activeRequest.includeHome
        lastRequest.theft = activeRequest.theft
        lastRequest.scope = activeRequest.scope
        delayedRequests.Add(lastRequest)
    endif
    delayedSources = System:Array.Add(delayedSources as Var[], target) as ObjectReference[]
    lastRequest.count += 1
EndFunction

Function RestoreApprovals()
    int n = delayedRequests.Length
    int offset = delayedSources.Length
    while n > 0
        n -= 1
        LootRequest waiting = delayedRequests[n]
        offset -= waiting.count
        Var[] waitingRefs = System:Array.Take(System:Array.Skip(delayedSources as Var[], offset), waiting.count)
        Var[] available = System:Array.Intersect(waitingRefs, retryManual as Var[])
        if available.Length
            LootRequest resumed = new LootRequest
            resumed.home = waiting.home
            resumed.includeHome = waiting.includeHome
            resumed.theft = waiting.theft
            resumed.scope = waiting.scope
            Enqueue(resumed, available as ObjectReference[])
            retryManual = System:Array.Except(retryManual as Var[], available) as ObjectReference[]
        endif
        Var[] remaining = System:Array.Intersect(waitingRefs, manualDeferred as Var[])
        if remaining.Length != waiting.count
            Var[] rest = System:Array.RemoveRange(delayedSources as Var[], offset, waiting.count)
            if remaining.Length
                rest = System:Array.InsertRange(rest, offset, remaining)
                waiting.count = remaining.Length
            else
                delayedRequests.Remove(n)
            endif
            delayedSources = rest as ObjectReference[]
        endif
    endwhile
EndFunction

Function DrainCollection(int epoch)
    if menuActive
        return
    endif
    if retryDue && deferred.Length && !working.Length && !manualRequested && !requests.Length && !pausedAuto.Length && !retryManual.Length
        RetryDeferred()
        if epoch != generation || batchActive
            return
        endif
    endif
    if !requests.Length && !manualRequested && !retryManual.Length && !pausedAuto.Length && !published.Length && !working.Length
        return
    endif
    editingQueue = true
    if menuActive
        editingQueue = false
        return
    endif
    transferring = true
    if switchManual && workingManual && working.Length && requests.Length
        YieldManual(working, workIndex, batchItems)
    endif
    switchManual = false
    if !working.Length
        ; Discard stale permissions before RestoreApprovals can re-enqueue them.
        ; Keep deferred automatic work and manual work in other areas intact.
        if requests.Length && (manualDeferred.Length || retryManual.Length)
            Var[] incoming = queuedSources as Var[]
            if manualDeferred.Length
                Var[] replaced = System:Array.Intersect(manualDeferred as Var[], incoming)
                if replaced.Length
                    manualDeferred = System:Array.Except(manualDeferred as Var[], replaced) as ObjectReference[]
                    deferred = System:Array.Except(deferred as Var[], replaced) as ObjectReference[]
                endif
            endif
            if retryManual.Length
                retryManual = System:Array.Except(retryManual as Var[], incoming) as ObjectReference[]
            endif
        endif
        if delayedRequests.Length
            RestoreApprovals()
        endif
    endif
    bool manual = false
    if working.Length
        manual = workingManual
    elseif requests.Length
        manual = true
        activeRequest = requests[0]
        if requests.Length == 1
            activeSources = queuedSources
            queuedSources = new ObjectReference[0]
        else
            activeSources = System:Array.Take(queuedSources as Var[], activeRequest.count) as ObjectReference[]
            queuedSources = System:Array.Skip(queuedSources as Var[], activeRequest.count) as ObjectReference[]
        endif
        working = activeSources
        requests.Remove(0)
    elseif manualRequested
        ; A queued request from 1.5.6 has no settlement or theft permission.
        manual = true
        manualRequested = false
        working = manualQueue
        manualQueue = new ObjectReference[0]
    elseif retryManual.Length
        manual = true
        working = retryManual
        retryManual = new ObjectReference[0]
    elseif pausedAuto.Length
        working = pausedAuto
        pausedAuto = new ObjectReference[0]
        if published.Length
            working = MergeRefs(working, published)
            published = new ObjectReference[0]
        endif
    else
        working = published
        published = new ObjectReference[0]
    endif
    workingManual = manual
    editingQueue = false
    ordinaryTemplates = new Form[0]
    vendorTemplates = new Form[0]
    cachedPlace = None
    cachedWorkshop = None
    protectedHomes = 0
    protectedCrime = 0
    autoHomes = !manual && MCM.GetModSettingBool("AutoLootEyebot", "bSettlements:Loot")
    batchTheft = MCM.GetModSettingBool("AutoLootEyebot", "bSteal:Loot")
    if manual
        ; An old save or a request made before enabling theft never grants it.
        batchTheft = batchTheft && activeRequest && activeRequest.theft
    endif
    int mode = 3
    if manual && activeRequest
        mode = 10 + activeRequest.scope * 2
    endif
    if batchTheft
        mode += 1
    endif
    int total = 0
    int held = 0
    int empty = 0
    int failures = 0
    int requeued = 0
    string phase = ""
    float phaseStart = 0.0
    int phaseFirst = 0
    nativeStored = 0
    inspectedForms = 0
    int startedAt = workIndex
    batchItems = 0
    float began = Utility.GetCurrentRealTime()
    ObjectReference[] remaining = working
    int originalCount = remaining.Length
    if startedAt > 0
        remaining = System:Array.Skip(remaining as Var[], startedAt) as ObjectReference[]
    endif
    ; A saved workIndex addresses working. Slice the unprocessed tail before
    ; compacting, then keep the compact array and its own progress together.
    collectionSerial += 1
    if extraTag && activeRequest && manual
        PublishBatch(remaining, collectionSerial, mode, activeRequest.home, activeRequest.includeHome)
    elseif extraTag && !manual
        PublishBatch(remaining, collectionSerial, mode, None, autoHomes)
    endif
    Stage("prefilter begin batch=" + collectionSerial + " manual=" + manual + " mode=" + mode + " input=" + remaining.Length)
    ObjectReference[] targets = ALE_Batch.SelectRefs(remaining, mode)
    if epoch != generation
        transferring = false
        return
    endif
    ; F4SE returns a typed null array when all sources were excluded.
    if targets == None
        targets = new ObjectReference[0]
    endif
    int filtered = remaining.Length - targets.Length
    int skipped = filtered
    working = targets
    workIndex = 0
    int i = 0
    Stage("collect begin manual=" + manual + " targets=" + originalCount + " prefiltered=" + filtered + " start=" + startedAt + " mode=" + mode + " candidates=" + targets.Length + " autoHomes=" + autoHomes + " theft=" + batchTheft + " filterSeconds=" + (Utility.GetCurrentRealTime() - began))
    while i < targets.Length
        if epoch != generation
            transferring = false
            return
        endif
        if manual && switchManual && !menuActive && requests.Length
            editingQueue = true
            if !menuActive
                YieldManual(targets, i, total)
                editingQueue = false
                transferring = false
                return
            endif
            editingQueue = false
        endif
        ObjectReference target = targets[i]
        if !manual && (manualRequested || requests.Length || batchActive)
            ObjectReference[] tail = System:Array.Skip(targets as Var[], i) as ObjectReference[]
            pausedAuto = MergeRefs(tail, pausedAuto)
            requeued = tail.Length
            i = targets.Length
        else
            if !target || target == bin || target == player || target.IsDeleted() || target.IsDisabled() || target.GetContainer()
                skipped += 1
            elseif !player.GetParentCell() || !target.GetParentCell()
                DeferSource(target, manual)
                held += 1
            elseif trappedOnEntry.Find(target) >= 0
                Stage("collect skip batch=" + collectionSerial + " source=" + target + " base=" + target.GetBaseObject() + " reason=entry-trap")
                skipped += 1
            else
                sourceFailed = false
                sourceEmpty = false
                Form sourceBase = target.GetBaseObject()
                int deliveredCount = 0
                if sourceBase
                    if manual
                        string kind = "loose"
                        if target as Actor
                            kind = "bodies"
                        elseif sourceBase as Container
                            kind = "containers"
                        elseif (sourceBase as Flora) || sourceBase == eggBase
                            kind = "plants"
                        endif
                        if phase != kind
                            float stamp = Utility.GetCurrentRealTime()
                            if phase != ""
                                Stage("collect phase=" + phase + " sources=" + (i - phaseFirst) + " seconds=" + (stamp - phaseStart) + " nativeStored=" + nativeStored + " inspectedForms=" + inspectedForms)
                            endif
                            phase = kind
                            phaseStart = stamp
                            phaseFirst = i
                            nativeStored = 0
                            inspectedForms = 0
                        endif
                    endif
                    deliveredCount = Collect(target, sourceBase)
                else
                    Stage("missing base form source=" + target)
                    sourceFailed = true
                endif
                total += deliveredCount
                batchItems = total
                if deliveredCount > 0
                    if manual && total == deliveredCount
                        Debug.Notification(TextFor("眼球机开始入库，可在收集记录中查看进度", "Eyebot is storing loot. See the collection report for progress.", "Глазобот начал сбор. Прогресс доступен в отчёте."))
                    endif
                    Stage("deposit manual=" + manual + " source=" + target + " base=" + sourceBase + " count=" + deliveredCount)
                endif
                if sourceFailed
                    failures += 1
                    Stage("collect failed source=" + target)
                    if !sourceBase || !target.GetParentCell() || !target.GetParentCell().IsLoaded() || ((sourceBase as Flora) && !target.Is3DLoaded() && !GardenOfEden2.IsHarvested(target))
                        DeferSource(target, manual)
                        held += 1
                    endif
                elseif sourceEmpty
                    Stage("collect empty batch=" + collectionSerial + " source=" + target + " base=" + sourceBase)
                    empty += 1
                elseif deliveredCount == 0
                    skipped += 1
                endif
            endif
            i += 1
        endif
        workIndex = i
    endwhile
    if phase != ""
        Stage("collect phase=" + phase + " sources=" + (i - phaseFirst) + " seconds=" + (Utility.GetCurrentRealTime() - phaseStart) + " nativeStored=" + nativeStored + " inspectedForms=" + inspectedForms)
    endif
    workIndex = 0
    working = new ObjectReference[0]
    activeRequest = None
    autoHomes = false
    batchTheft = false
    activeSources = new ObjectReference[0]
    transferring = false
    Stage("collect complete manual=" + manual + " transferred=" + total + " skipped=" + skipped + " empty=" + empty + " processed=" + (filtered + i - requeued) + " requeued=" + requeued + " deferred=" + held + " failed=" + failures + " settlementProtected=" + protectedHomes + " crimeRecheck=" + protectedCrime + " seconds=" + (Utility.GetCurrentRealTime() - began))
    if !manual
        lastAuto = "上次自动收集：入库 " + total + " 件，跳过 " + skipped + "，空 " + empty + "，重新排队 " + requeued + "，失败 " + failures
        lastAutoEN = "Last auto-collection. Stored " + total + ", skipped " + skipped + ", empty " + empty + ", requeued " + requeued + ", failed " + failures
        lastAutoRU = "Последний автосбор. В хранилище " + total + ", пропущено " + skipped + ", пусто " + empty + ", повторно в очереди " + requeued + ", ошибок " + failures
    endif
    if manual
        haveManualReport = true
        manualItems = total
        manualSkipped = skipped
        manualHomes = protectedHomes
        manualHeld = held
        manualFailures = failures
        string notice = TextFor("入库 ", "Stored ", "В хранилище ") + total
        if protectedHomes
            notice += TextFor("，聚落保护 ", ", protected in settlements ", ", защищено в поселениях ") + protectedHomes
        endif
        if held
            notice += TextFor("，待处理 ", ", pending ", ", ожидают ") + held
        endif
        if failures
            notice += TextFor("，失败 ", ", failed ", ", ошибок ") + failures
        endif
        Debug.Notification(notice)
    elseif failures > 0
        Debug.Notification(TextFor("眼球机有 ", "Failed sources — ", "Не удалось собрать из источников — ") + failures + TextFor(" 个来源收集失败，请查看日志", ". Check the log.", ". Проверьте журнал."))
    endif
EndFunction

Function DeferSource(ObjectReference target, bool manual)
    if manual && manualDeferred.Find(target) < 0
        manualDeferred = IncludeRef(manualDeferred, target)
        if activeRequest
            RememberApproval(target)
        endif
    endif
    if deferred.Find(target) < 0
        deferred = IncludeRef(deferred, target)
    endif
EndFunction

Function ShowCollectionReport()
    Utility.Wait(0.1)
    string autoText = ReportText(lastAuto, lastAutoEN, lastAutoRU)
    string bodyText = ReportText(lastBodies, lastBodiesEN, lastBodiesRU)
    if autoText == ""
        autoText = TextFor("尚无自动收集记录", "No automatic collections yet", "Автосбор ещё не выполнялся")
    endif
    if bodyText == ""
        bodyText = TextFor("尚无尸体整理记录", "No bodies gathered yet", "Тела ещё не собирались")
    endif
    if haveManualReport
        string manualText = TextFor("上次手动收集：入库 ", "Last manual collection. Stored ", "Последний ручной сбор. В хранилище ") + manualItems
        manualText += TextFor("，跳过 ", ", skipped ", ", пропущено ") + manualSkipped
        manualText += TextFor("（含聚落保护 ", " (settlement protection ", " (защищено в поселениях ") + manualHomes + TextFor("）", ")", ")")
        manualText += TextFor("，待处理 ", ", pending ", ", ожидают ") + manualHeld
        manualText += TextFor("，失败 ", ", failed ", ", ошибок ") + manualFailures
        autoText = manualText + "\n" + autoText
    endif
    int remaining = pending.Length + published.Length + pausedAuto.Length + retryManual.Length + working.Length - workIndex + manualQueue.Length
    remaining += queuedSources.Length
    if transferring
        autoText = TextFor("正在收集 ", "Collecting ", "Сбор ") + workIndex + "/" + working.Length + TextFor("，本轮已入库 ", ", stored this run ", ", собрано за цикл ") + batchItems + TextFor(" 件\n", "\n", "\n") + autoText
    endif
    string detail = ""
    if lastHarvestFailure != ""
        detail = TextFor("\n最近一次采摘异常：", "\nLast harvest issue — ", "\nПоследняя ошибка сбора урожая — ") + ReportText(lastHarvestFailure, lastHarvestFailureEN, lastHarvestFailureRU)
    endif
    Debug.MessageBox(autoText + TextFor("\n排队和处理中 ", "\nQueued or active ", "\nВ очереди и в работе ") + remaining + TextFor("，待重新加载 ", ", awaiting reload ", ", ждут загрузки ") + deferred.Length + "\n" + bodyText + detail)
EndFunction

Function GiveRemote()
    Form device = Game.GetFormFromFile(0x808, "AutoLootEyebot.esp")
    Actor owner = Game.GetPlayer()
    if !device
        Debug.MessageBox(TextFor("眼球机遥控器记录缺失，请检查 AutoLootEyebot.esp 版本", "Eyebot remote missing. Check AutoLootEyebot.esp.", "Пульт глазобота не найден. Проверьте AutoLootEyebot.esp."))
        return
    endif
    if owner.GetItemCount(device) == 0
        owner.AddItem(device, 1, false)
    elseif remoteIssued
        Debug.Notification(TextFor("背包中已有眼球机遥控器", "You already have an Eyebot remote", "Пульт глазобота уже в инвентаре"))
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
        Debug.Notification(TextFor("眼球机仓库打开失败", "Could not open Eyebot storage", "Не удалось открыть хранилище глазобота"))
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
        Debug.Notification(TextFor("眼球机菜单打开失败，请查看会话日志", "Could not open the Eyebot menu. Check the session log.", "Не удалось открыть меню глазобота. Проверьте журнал сеанса."))
    endif
EndFunction

Function Mark(ObjectReference target, bool permit)
    if !target || target == bin || !(target.GetBaseObject() as Container)
        Debug.Notification(TextFor("请先瞄准容器，再打开眼球机菜单", "Aim at a container before opening the Eyebot menu", "Наведите прицел на контейнер и откройте меню глазобота"))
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
        Debug.Notification(TextFor("已允许收集此容器", "Collection allowed for this container", "Сбор из этого контейнера разрешён"))
    else
        denied.Add(target)
        Debug.Notification(TextFor("已禁止收集此容器", "Collection blocked for this container", "Сбор из этого контейнера запрещён"))
    endif
EndFunction

WorkshopScript Function OwnedWorkshop(Location place)
    if !place
        return None
    endif
    Location[] locations = settlements.WorkshopLocations
    WorkshopScript[] workshops = settlements.Workshops
    int index = locations.Find(place)
    if index >= 0
        if workshops[index] && workshops[index].OwnedByPlayer
            return workshops[index]
        endif
        return None
    endif
    int n = locations.Length
    while n > 0
        n -= 1
        if locations[n] && locations[n].IsChild(place) && workshops[n] && workshops[n].OwnedByPlayer
            return workshops[n]
        endif
    endwhile
    return None
EndFunction

WorkshopScript Function SourceWorkshop(ObjectReference target)
    WorkshopScript linked = target.GetLinkedRef(settlements.WorkshopItemKeyword) as WorkshopScript
    if linked
        if linked.OwnedByPlayer
            return linked
        endif
        return None
    endif
    Location place = target.GetCurrentLocation()
    if place != cachedPlace
        cachedWorkshop = OwnedWorkshop(place)
        cachedOwned = cachedWorkshop != None
        cachedPlace = place
    endif
    return cachedWorkshop
EndFunction

bool Function InSettlement(ObjectReference target)
    return SourceWorkshop(target) != None
EndFunction

bool Function ProtectHome(ObjectReference target, bool containerSource)
    if autoHomes
        return false
    endif
    WorkshopScript home = SourceWorkshop(target)
    if activeRequest && activeRequest.scope == 1
        return !home || home != activeRequest.home
    endif
    if !home
        return false
    endif
    ; A manual answer applies only to the workshop the player confirmed.
    if activeRequest && home == activeRequest.home
        return !activeRequest.includeHome
    endif
    return !containerSource || allowed.Find(target) < 0
EndFunction

bool Function CrimeBlocked(ObjectReference target)
    return !batchTheft && GardenOfEden.IsCrimeToActivate(target)
EndFunction

bool Function InfrastructureBlocked(ObjectReference target)
    if denied.Find(target) >= 0 || trappedOnEntry.Find(target) >= 0 || Trapped(target)
        return true
    endif
    Form base = target.GetBaseObject()
    if !(base as Container)
        return ALE_Batch.ProtectedLoot(base)
    endif
    if vendors == None
        IndexVendors()
    endif
    if !vendors || !vendors.Length
        return true
    endif
    return Infrastructure(target,base) || TradeStock(target, false)
EndFunction

; Only inspect the template, never initialize or roll a reference's inventory.
bool Function ServiceTemplate(Container box)
    if ALE_Batch.ProtectedLoot(box)
        return true
    endif
    string code = System:Strings.ToLower(System:Form.GetEditorID(box))
    if System:Strings.Contains(code, "resourcecontainer") || System:Strings.Contains(code, "vendor") || System:Strings.Contains(code, "merchant")
        return true
    endif
    return false
EndFunction

; Contents belong to the individual reference, never cache them on a shared desk.
bool Function TradeStock(ObjectReference target, bool collecting)
    if target.GetItemCount() <= 0
        return false
    endif
    Form[] items = InventoryForms(target)
    if !items.Length
        Stage("cannot inspect trade stock source=" + target)
        if collecting
            sourceFailed = true
        endif
        return true
    endif
    int i = items.Length
    while i > 0
        i -= 1
        if items[i] as MiscObject
            string kind = System:Strings.ToLower(System:Form.GetEditorID(items[i]))
            if System:Strings.Contains(kind, "currency") && (System:Strings.Contains(kind, "vendor") || System:Strings.Contains(kind, "merchant"))
                Stage("protected trade stock source=" + target + " currency=" + items[i])
                return true
            endif
        endif
    endwhile
    return false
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
    ; Test cells can also contain ordinary templates used in the real world.
    Cell room = target.GetParentCell()
    if room && room.IsInterior() && System:Strings.StartsWith(System:Strings.ToLower(System:Form.GetEditorID(room)), "qasmoke")
        return true
    endif
    if ordinaryTemplates.Find(base) >= 0
        return false
    elseif vendorTemplates.Find(base) >= 0
        return true
    endif
    if ServiceTemplate(base as Container)
        vendorTemplates = System:Array.Add(vendorTemplates as Var[], base) as Form[]
        Stage("protected service container source=" + target + " base=" + base)
        return true
    endif
    FormList[] stock = settlements.WorkshopVendorContainers
    int n = stock.Length
    while n > 0
        n -= 1
        if stock[n] && stock[n].HasForm(base)
            vendorTemplates = System:Array.Add(vendorTemplates as Var[], base) as Form[]
            return true
        endif
    endwhile
    ordinaryTemplates = System:Array.Add(ordinaryTemplates as Var[], base) as Form[]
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
    if ALE_Batch.ProtectedLoot(item)
        return false
    endif
    if reservedItem && item == reservedItem
        return false
    endif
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

int Function SkipSource(ObjectReference target, Form base, string reason)
    Stage("collect skip batch=" + collectionSerial + " source=" + target + " base=" + base + " reason=" + reason)
    return 0
EndFunction

int Function Collect(ObjectReference target, Form base)
    Actor body = target as Actor
    if body && !body.IsDead()
        return 0
    endif
    ; Reject protected homes before costly trap, vendor and inventory queries.
    bool box = (base as Container) != None
    if box
        if denied.Find(target) >= 0
            return SkipSource(target, base, "denied")
        endif
        if ProtectHome(target, true)
            protectedHomes += 1
            return SkipSource(target, base, "settlement")
        endif
    elseif !body
        Actor dropper = None
        if !(base as Flora) && base != eggBase
            ObjectReference droppedBy = System:ObjectReference.GetDroppedItemSource(target)
            if droppedBy == player
                return 0
            endif
            dropper = droppedBy as Actor
        endif
        ; Enemy drops stay lootable. A settlement crop follows the same answer as loose items.
        if ((activeRequest && activeRequest.scope == 1) || !dropper || dropper.IsPlayerTeammate()) && ProtectHome(target, false)
            protectedHomes += 1
            return 0
        endif
    endif
    if target.IsActivationBlocked()
        return SkipSource(target, base, "activation-blocked")
    endif
    if CrimeBlocked(target)
        protectedCrime += 1
        return SkipSource(target, base, "crime")
    endif
    if body
        return EmptyInventory(body)
    endif
    if target.IsQuestItem()
        return SkipSource(target, base, "quest")
    endif
    if box
        if target.IsLocked()
            return SkipSource(target, base, "locked")
        elseif Trapped(target)
            return SkipSource(target, base, "trap")
        endif
        if vendors == None
            IndexVendors()
        endif
        if !vendors || !vendors.Length
            sourceFailed = true
            return 0
        endif
        if Infrastructure(target, base)
            return SkipSource(target, base, "infrastructure")
        elseif target.IsLocked()
            return SkipSource(target, base, "locked-recheck")
        elseif CrimeBlocked(target)
            return SkipSource(target, base, "crime-recheck")
        elseif TradeStock(target, true)
            if sourceFailed
                return 0
            endif
            return SkipSource(target, base, "trade-stock")
        endif
        return EmptyInventory(target)
    endif
    if (base as Flora) || base == eggBase
        return HarvestSource(target, base)
    endif
    if !Portable(base)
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
    return original && (original.IsQuestItem() || CrimeBlocked(original))
EndFunction

; Inspect all instances before a single engine-managed transfer. RemoveItem
; selects by base form, so a mixed group must not include a protected stack.
int Function MoveInventoryItem(ObjectReference source, Form item, int quantity, bool partial = false, int reserve = 0)
    if ALE_Batch.ProtectedLoot(item)
        return 0
    endif
    int formID = item.GetFormID()
    int[] indices = GardenOfEden.GetItemIndexesByFormID(source, formID)
    int i = indices.Length
    if i == 0
        if quantity == -1 && source.GetItemCount(item) <= 0
            return 0
        endif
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
    ; -1 requests all remaining stock after checking each instance.
    ; Harvest and partial transfers always pass an explicit upper bound.
    if quantity == -1 || available < quantity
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
            Stage("transfer retry source=" + source + " item=" + item + " requested=" + quantity + " totalMoved=" + moved)
        endif
        if moved != quantity
            sourceFailed = true
        endif
    endif
    return moved
EndFunction

Form[] Function InventoryForms(ObjectReference source)
    Form[] items = source.GetInventoryItems()
    if !items.Length && (source.GetBaseObject() as Container)
        int prepared = ALE_Batch.PrepareInventory(source.GetFormID())
        if prepared >= 0
            items = source.GetInventoryItems()
        endif
        Stage("inventory prepare source=" + source + " count=" + source.GetItemCount() + " result=" + prepared + " forms=" + items.Length)
    endif
    return items
EndFunction

int Function EmptyInventory(ObjectReference source)
    int total = 0
    ; Fixed stock can still be backed only by the template, despite the
    ; count being positive. Never add template quantities or reset a list.
    int reservedID = 0
    if reservedItem
        reservedID = reservedItem.GetFormID()
    endif
    int[] receipt = ALE_Batch.StoreExcept(source.GetFormID(), bin.GetFormID(), batchTheft, reservedID)
    if receipt.Length != 4
        sourceFailed = true
        Stage("missing inventory receipt source=" + source)
        return 0
    endif
    total = receipt[0]
    nativeStored += total
    if receipt[1] < 0
        sourceFailed = true
        Stage("inventory transfer failed source=" + source + " status=" + receipt[1] + " form=" + receipt[2] + " delta=" + receipt[3])
        return total
    elseif receipt[1] > 0
        return total
    endif
    int inventoryCount = source.GetItemCount()
    if inventoryCount <= 0
        sourceEmpty = total == 0
        return total
    endif
    Form[] items = InventoryForms(source)
    if !items.Length
        sourceFailed = true
        Stage("inventory enumeration failed source=" + source + " count=" + inventoryCount)
        return total
    endif
    int n = items.Length
    inspectedForms += n
    while n > 0
        n -= 1
        Form item = items[n]
        if item && Portable(item)
            total += MoveInventoryItem(source, item, -1)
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
    harvestPacks = new Form[0]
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
                harvestPacks.Add(node)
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

; OnActivate and Horizon's pack script own the entire reward path. Never move
; an intermediate pack or roll an output list ourselves.
Event ObjectReference.OnItemAdded(ObjectReference sender, Form item, int count, ObjectReference instance, ObjectReference source)
    ObjectReference activePlant = harvestPlant
    if !activePlant || sender != player || count <= 0
        return
    endif
    int index = harvestWatch.Find(item)
    if index < 0 || activePlant != harvestPlant
        return
    endif
    ; Script AddItem has no source. Exclude transfers from other containers
    ; and persistent pickups that cannot be attributed to this activation.
    if source == activePlant || (!source && !instance)
        harvestAdded[index] = harvestAdded[index] + count
    else
        harvestExternal[index] = harvestExternal[index] + count
    endif
    harvestEvents += 1
EndEvent

bool Function HarvestAllowed(ObjectReference plant, Flora base)
    return SourceReady(plant, base)
EndFunction

bool Function SourceReady(ObjectReference plant, Form base)
    if base == eggBase
        MirelurkHarvestableScript egg = plant as MirelurkHarvestableScript
        if !egg || egg.GetState() != "Waiting" || plant.IsDestroyed()
            return false
        endif
    endif
    return plant && !plant.IsDeleted() && !plant.IsDisabled() && plant.GetBaseObject() == base && !plant.IsActivationBlocked() && !plant.IsQuestItem() && !CrimeBlocked(plant) && (base == eggBase || !GardenOfEden2.IsHarvested(plant))
EndFunction

Function EndHarvestWatch()
    harvestPlant = None
    UnregisterForRemoteEvent(player, "OnItemAdded")
    int i = harvestWatch.Length
    while i > 0
        i -= 1
        RemoveInventoryEventFilter(harvestWatch[i])
    endwhile
EndFunction

int Function Harvest(ObjectReference plant, Flora base)
    return HarvestSource(plant, base)
EndFunction

int Function HarvestSource(ObjectReference plant, Form base)
    if !SourceReady(plant, base)
        return 0
    endif
    Form crop
    if base == eggBase
        crop = (plant as MirelurkHarvestableScript).MirelurkEgg
        if !crop
            Stage("ERROR missing egg reward source=" + plant)
            sourceFailed = true
            return 0
        endif
    else
        crop = GardenOfEden2.GetProduceForm(base as Flora)
    endif
    Form[] products
    if crop
        products = HarvestProducts(crop)
    endif
    if !products || products.Length == 0
        ; Script-only flora can still grant perks. Never guess at backpack contents.
        if SourceReady(plant, base)
            bool scriptAccepted = plant.Activate(player, false)
            sourceFailed = true
            string plantName1145 = base.GetName()
            lastHarvestFailure = plantName1145 + "，已请求采摘，无法识别产物"
            lastHarvestFailureEN = plantName1145 + " — harvest requested, unknown yield"
            lastHarvestFailureRU = plantName1145 + " — сбор запрошен, урожай не распознан"
            Stage("harvest unresolved plant=" + plant + " crop=" + crop + " activated=" + scriptAccepted)
        endif
        return 0
    endif

    int productCount = products.Length
    harvestWatch = new Form[0]
    harvestAdded = new int[0]
    harvestExternal = new int[0]
    harvestEvents = 0
    int[] baseline = new int[0]
    int[] observed = new int[0]
    int i = 0
    while i < productCount + harvestPacks.Length
        Form watched
        if i < productCount
            watched = products[i]
        else
            watched = harvestPacks[i - productCount]
        endif
        harvestWatch.Add(watched)
        harvestAdded.Add(0)
        harvestExternal.Add(0)
        baseline.Add(player.GetItemCount(watched))
        observed.Add(baseline[i])
        AddInventoryEventFilter(watched)
        i += 1
    endwhile
    if !RegisterForRemoteEvent(player, "OnItemAdded")
        EndHarvestWatch()
        sourceFailed = true
        string plantName1177 = base.GetName()
        lastHarvestFailure = plantName1177 + "，无法监听采摘奖励，未激活植物"
        lastHarvestFailureEN = plantName1177 + " — could not track rewards. Plant left untouched."
        lastHarvestFailureRU = plantName1177 + " — не удалось отследить награду. Растение не тронуто."
        Stage("harvest registration failed plant=" + plant)
        return 0
    endif
    if !SourceReady(plant, base)
        EndHarvestWatch()
        return 0
    endif
    harvestPlant = plant
    bool accepted = plant.Activate(player, false)
    ; Do not race a pack's OnContainerChanged or take the first bonus
    ; while the primary yield is still being issued.
    int polls = 0
    int quiet = 0
    bool received = false
    bool packPending = false
    int events = 0
    while polls < 30 && (quiet < 2 || !received || packPending)
        Utility.Wait(0.10)
        polls += 1
        quiet += 1
        packPending = false
        i = 0
        while i < harvestWatch.Length
            int currentCount = player.GetItemCount(harvestWatch[i])
            if observed[i] != currentCount
                quiet = 0
                observed[i] = currentCount
            endif
            if i < productCount
                if harvestAdded[i] > 0
                    received = true
                endif
            elseif currentCount > baseline[i] + harvestExternal[i]
                packPending = true
            endif
            i += 1
        endwhile
        if events != harvestEvents
            events = harvestEvents
            quiet = 0
        endif
    endwhile
    EndHarvestWatch()
    if base == eggBase && !plant.IsDisabled()
        Stage("egg activation unconfirmed source=" + plant + " accepted=" + accepted)
        sourceFailed = true
        return 0
    endif
    if !received || packPending || quiet < 2
        sourceFailed = true
        string plantName1223 = base.GetName()
        lastHarvestFailure = plantName1223 + "，采摘奖励尚未确认，未转移"
        lastHarvestFailureEN = plantName1223 + " — reward unconfirmed. Nothing transferred."
        lastHarvestFailureRU = plantName1223 + " — награда не подтверждена. Ничего не перемещено."
        Stage("harvest unsettled plant=" + plant + " crop=" + crop + " activated=" + accepted + " events=" + events + " packPending=" + packPending + " polls=" + polls)
        return 0
    endif
    int total = 0
    i = 0
    while i < productCount
        if harvestAdded[i] > 0
            Form item = products[i]
            int reserve = baseline[i] + harvestExternal[i]
            int gained = player.GetItemCount(item) - reserve
            if gained > harvestAdded[i]
                gained = harvestAdded[i]
            endif
            if base == eggBase && gained > 1
                gained = 1
            endif
            int moved = 0
            if gained > 0
                moved = MoveInventoryItem(player, item, gained, false, reserve)
                total += moved
            endif
            Stage("harvest plant=" + plant + " item=" + item + " awarded=" + harvestAdded[i] + " net=" + gained + " stored=" + moved)
            if moved < gained
                sourceFailed = true
                string plantName1245 = base.GetName()
                lastHarvestFailure = plantName1245 + "，入库 " + moved + "/" + gained
                lastHarvestFailureEN = plantName1245 + " — stored " + moved + "/" + gained
                lastHarvestFailureRU = plantName1245 + " — в хранилище " + moved + "/" + gained
            elseif gained <= 0
                string plantName1247 = base.GetName()
                lastHarvestFailure = plantName1247 + "，奖励已发放，背包无可转移增量"
                lastHarvestFailureEN = plantName1247 + " — reward issued, no new items to transfer"
                lastHarvestFailureRU = plantName1247 + " — награда получена, новых предметов для переноса нет"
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
        Debug.Notification(TextFor("眼球机正在集中搬运尸体", "Eyebot is already gathering bodies", "Глазобот уже собирает тела"))
        return
    endif
    if F4SE.GetPluginVersion("ALE_Batch") < 14
        Debug.MessageBox(TextFor("眼球机批处理插件未加载，无法搬运尸体", "Cannot gather bodies. ALE_Batch.dll v14 required.", "Для сбора тел нужна ALE_Batch.dll v14."))
        return
    endif
    Cell area = player.GetParentCell()
    if !area
        Debug.Notification(TextFor("当前区域尚未加载", "Area not loaded yet", "Локация ещё не загружена"))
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

 ; Estimate usable directions once, then probe the floor for each candidate.
float[] Function GridPoints(float[] center, float heading, int count)
    float fwdX = Math.Sin(heading)
    float fwdY = Math.Cos(heading)
    float[] point = new float[3]
    Var[] coords = new Var[0]
    int ignore = GardenOfEden3.GetCollisionObjectFilter(player)
    GardenOfEden3:RayCastParams ray = new GardenOfEden3:RayCastParams
    ray.sCollisionLayers = "30"
    if ignore >= 0
        ray.iCollisionObjectFilter = ignore
    endif
    float[] reach = new float[8]
    ray.fRayStartPosX = center[0]
    ray.fRayStartPosY = center[1]
    ray.fRayStartPosZ = center[2] + 60.0
    ray.fRayLength = 1400.0
    int i = 0
    int open = 0
    int errors = 0
    while i < 8
        ray.fRayAngleZ = heading + i * 45.0
        GardenOfEden3:RayCastResult wall = GardenOfEden3.RayCast(ray)
        if wall && wall.bValid
            reach[i] = 1400.0
            if wall.bHasHit
                reach[i] = wall.fHitDistance - 40.0
            endif
            if reach[i] >= 420.0
                open += 1
            endif
        else
            errors += 1
        endif
        i += 1
    endwhile

    int halfWidth = 1
    if count > 24
        halfWidth = 3
    elseif count > 9
        halfWidth = 2
    endif
    float pitch = 200.0
    if open < 3
        pitch = 112.0
    elseif open < 6
        pitch = 156.0
    endif
    int width = halfWidth * 2 + 1
    int depth = Math.Ceiling(count * 1.0 / width)
    if depth > 5
        depth = 5
    endif
    ; Near front rows first, then the flanks, rear and remaining outer rows.
    int rows = depth + 2
    if rows > 6
        rows = 6
    endif
    int slot = 0
    int placed = 0
    float[] floors = new float[7]
    ray.bCastDownward = true
    ray.fRayLength = 224.0
    while placed < count && slot < (2 * rows + 1) * width
        int band = slot / width
        int col = slot % width
        slot += 1
        int row = band + 1
        if band >= depth && band < depth + rows + 1
            row = depth - band
        elseif band >= depth + rows + 1
            row = band - rows
        endif
        if band == 0 || row == 0 || row == -1 || row == depth + 1
            floors[col] = center[2]
        endif
        int lane = (col + 1) / 2
        if col % 2 == 1
            lane = -lane
        endif
        if row != 0 || lane != 0
            float side = lane * pitch
            float forward = row * pitch
            float angle = 90.0
            if row != 0
                angle = Math.Atan(side / forward)
                if row < 0
                    angle += 180.0
                endif
            elseif lane < 0
                angle = 270.0
            endif
            int sector = Math.Floor((angle + 382.5) / 45.0) % 8
            if Math.Sqrt(side * side + forward * forward) <= reach[sector]
                point[0] = center[0] + fwdX * forward + fwdY * side
                point[1] = center[1] + fwdY * forward - fwdX * side
                ray.fRayStartPosX = point[0]
                ray.fRayStartPosY = point[1]
                ray.fRayStartPosZ = floors[col] + 112.0
                GardenOfEden3:RayCastResult hit = GardenOfEden3.RayCast(ray)
                if hit && hit.bValid && hit.bHasHit
                    floors[col] = hit.fHitPosZ
                    point[2] = hit.fHitPosZ + 26.0
                    coords = System:Array.AddRange(coords, point as Var[])
                    placed += 1
                elseif !hit || !hit.bValid
                    errors += 1
                endif
            endif
        endif
    endwhile

    ; Share known floor patches evenly when the room is too small. With no
    ; confirmed patch use the player's standing surface as the only anchor.
    int anchors = placed
    while placed < count
        if anchors > 0
            int baseIndex = (placed % anchors) * 3
            point[0] = coords[baseIndex] as float
            point[1] = coords[baseIndex + 1] as float
            point[2] = coords[baseIndex + 2] as float
            float turn = heading + (placed / anchors - 1) * 137.508
            point[0] += Math.Sin(turn) * pitch * 0.39
            point[1] += Math.Cos(turn) * pitch * 0.39
        else
            float bearing = heading + placed * 137.508
            point[0] = center[0] + Math.Sin(bearing) * 86.0
            point[1] = center[1] + Math.Cos(bearing) * 86.0
            point[2] = center[2] + 32.0
        endif
        coords = System:Array.AddRange(coords, point as Var[])
        placed += 1
    endwhile
    Stage("grid count=" + count + " pitch=" + pitch + " anchors=" + anchors + " compact=" + (count - anchors) + " probeErrors=" + errors)
    return coords as float[]
EndFunction

Function RunBatch(Cell area, int request)
    float started = Utility.GetCurrentRealTime()
    System:Vectors:Vector3 pos = System:ObjectReference.GetPosition(player)
    float[] center = new float[21]
    center[20] = MCM.GetModSettingFloat("AutoLootEyebot", "fCorpseRadius:Gather")
    if center[20] < 500.0 || center[20] > 16000.0
        Stage("ERROR invalid MCM fCorpseRadius:Gather=" + center[20])
        Debug.MessageBox(TextFor("搬尸范围读取失败，请检查 MCM 设置。", "Could not read the body search radius. Check MCM.", "Не удалось прочитать радиус сбора тел. Проверьте MCM."))
        return
    endif
    center[0] = pos.X
    center[1] = pos.Y
    center[2] = pos.Z
    float heading = player.GetAngleZ()
    center[3] = Math.DegreesToRadians(heading)
    Cell[] cells = new Cell[0]
    if !area.IsInterior()
        cells = GardenOfEden3.GetGridCells()
    endif
    Actor[] activeActors = GardenOfEden2.GetAllActors(true)
    Stage("batch begin id=" + request + " cell=" + area + " radius=" + center[20] + " actors=" + activeActors.Length + " setupSeconds=" + (Utility.GetCurrentRealTime() - started))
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
        Debug.Notification(TextFor("区域已切换，未执行搬运", "Area changed. Bodies were not moved.", "Локация изменилась. Тела не перемещены."))
        return
    endif
    if !moved || moved.Length == 0
        batchActive = false
        lastBodies = "当前范围内没有可搬运的尸体"
        lastBodiesEN = "No movable bodies in range"
        lastBodiesRU = "В радиусе поиска нет доступных тел"
        Stage("batch complete found=0 elapsed=" + elapsed)
        Debug.Notification(ReportText(lastBodies, lastBodiesEN, lastBodiesRU))
        return
    endif

    float[] xyz = GridPoints(center, heading, moved.Length)
    if !xyz || xyz.Length != moved.Length * 3
        Stage("grid coordinate array error count=" + moved.Length)
        lastBodies = "尸体坐标生成异常，请查看日志"
        lastBodiesEN = "Could not calculate body positions. Check the log."
        lastBodiesRU = "Не удалось рассчитать позиции тел. Проверьте журнал."
        Debug.Notification(ReportText(lastBodies, lastBodiesEN, lastBodiesRU))
        return
    endif
    if request != arrangementID || player.GetParentCell() != area
        Stage("grid cancelled by load or travel")
        return
    endif
    if !ALE_Batch.PlaceGrid(moved, request, xyz)
        Stage("grid placement interrupted id=" + request)
        Debug.Notification(TextFor("尸体排列中断，请查看日志", "Body placement interrupted. Check the log.", "Расстановка тел прервана. Проверьте журнал."))
        return
    endif
    elapsed = Utility.GetCurrentRealTime() - started
    Stage("batch dispatched=" + moved.Length + " elapsed=" + elapsed)
    Utility.Wait(0.25)
    if request != arrangementID
        return
    endif
    int[] early = ALE_Batch.Inspect(moved, request, 1)
    if request != arrangementID
        return
    endif
    ; Notify once even if position sampling fails. The extension checks each
    ; actor's current eligibility; only placement history depends on slots.
    PublishBatch(moved, request, -1, None, false)
    Stage("gathered event id=" + request + " candidates=" + moved.Length)
    if !early || early.Length != 9
        Stage("batch early observation interrupted id=" + request)
        Debug.Notification(TextFor("搬运后首次位置读取中断", "Initial position check interrupted", "Первая проверка позиций прервана"))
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
    if !stable || stable.Length < 9 || stable.Length != 9 + stable[0] || stable[0] > moved.Length
        Stage("batch final observation interrupted id=" + request)
        Debug.Notification(TextFor("搬运后最终位置读取中断", "Final position check interrupted", "Итоговая проверка позиций прервана"))
        return
    endif
    ; Only confirmed slots enter the placement history.
    int endSlots = 9 + stable[0]
    ObjectReference[] arrived = new ObjectReference[0]
    if stable[0] == moved.Length
        arrived = moved
    else
        int index = 9
        while index < endSlots
            arrived = IncludeRef(arrived, moved[stable[index]])
            index += 1
        endwhile
    endif
    if request != arrangementID
        return
    endif
    if arrived.Length
        gatheredBodies = MergeRefs(gatheredBodies, arrived)
    endif
    Stage("batch complete id=" + request + " found=" + moved.Length + " kept=" + stable[2] + " early=" + early[0] + " stable=" + stable[0] + " gatherCandidates=" + moved.Length + " nearby=" + stable[1] + " unloaded=" + stable[3] + " modelAway=" + stable[4] + " drift=" + stable[5] + " away=" + stable[6] + " invalid=" + stable[7] + " moveSeconds=" + elapsed + " reportSeconds=" + (Utility.GetCurrentRealTime() - started))
    if stable[8] != 0
        Stage("batch detail log write failed")
        Debug.Trace("[ALE] AutoLootEyebot-batch.log write failed", 2)
    endif
    lastBodies = "发现 " + moved.Length + " 具，按位到达 " + stable[0] + " 具，未确认 " + (moved.Length - stable[0]) + " 具"
    lastBodiesEN = "Bodies found " + moved.Length + ", in position " + stable[0] + ", unconfirmed " + (moved.Length - stable[0]) + ""
    lastBodiesRU = "Найдено тел " + moved.Length + ", на месте " + stable[0] + ", не подтверждено " + (moved.Length - stable[0]) + ""
    Debug.Notification(ReportText(lastBodies, lastBodiesEN, lastBodiesRU))
EndFunction

; Exploration runs independently of the loot queue. Never activate a highlighted source.
Quest guideQuest
EffectShader lockFX
EffectShader doorFX
ObjectReference[] litLocks
ObjectReference[] litDoors
bool guideBusy
string guideSettingsLog
string guideScanLog

Function UpdateGlow(EffectShader effect, ObjectReference[] previous, ObjectReference[] nextRefs)
    int i = 0
    if previous
        i = previous.Length
    endif
    while i > 0
        i -= 1
        if previous[i] && (!nextRefs || nextRefs.Find(previous[i]) < 0)
            effect.Stop(previous[i])
        endif
    endwhile
    if nextRefs
        i = nextRefs.Length
    endif
    while i > 0
        i -= 1
        if nextRefs[i] && (!previous || previous.Find(nextRefs[i]) < 0)
            effect.Play(nextRefs[i])
        endif
    endwhile
EndFunction

Function UpdateDoorQuest(ObjectReference[] doors, bool enabled)
    if !enabled
        if guideQuest.IsRunning()
            guideQuest.SetObjectiveDisplayed(10, false)
            guideQuest.SetActive(false)
            RefCollectionAlias oldDoors = guideQuest.GetAlias(0) as RefCollectionAlias
            if oldDoors
                oldDoors.RemoveAll()
            endif
            guideQuest.Stop()
            Stage("guide targets cleared")
        endif
        return
    endif
    ; Keep the same displayed objective through empty cells and loading screens.
    if !doors || doors.Length == 0
        if guideQuest.IsRunning()
            RefCollectionAlias emptyArea = guideQuest.GetAlias(0) as RefCollectionAlias
            if emptyArea && emptyArea.GetCount() > 0
                emptyArea.RemoveAll()
                Stage("guide doors=0 targets=0")
            endif
        endif
        return
    endif
    if !guideQuest.IsRunning() && !guideQuest.Start()
        Stage("ERROR door quest could not start")
        return
    endif
    RefCollectionAlias targets = guideQuest.GetAlias(0) as RefCollectionAlias
    if !targets
        Stage("ERROR door quest missing collection 0")
        return
    endif
    int i = targets.GetCount()
    bool changed = false
    while i > 0
        i -= 1
        ObjectReference oldDoor = targets.GetAt(i)
        if oldDoor && doors.Find(oldDoor) < 0
            targets.RemoveRef(oldDoor)
            changed = true
        endif
    endwhile
    i = doors.Length
    while i > 0
        i -= 1
        if doors[i] && targets.Find(doors[i]) < 0
            targets.AddRef(doors[i])
            changed = true
        endif
    endwhile
    if !guideQuest.IsObjectiveDisplayed(10)
        guideQuest.SetObjectiveDisplayed(10, true, false)
        guideQuest.SetActive(true)
    endif
    if changed
        Stage("guide doors=" + doors.Length + " targets=" + targets.GetCount())
    endif
EndFunction

Function RefreshGuide(int epoch)
    bool locks = MCM.GetModSettingBool("AutoLootEyebot", "bLocks:Guide")
    bool glow = MCM.GetModSettingBool("AutoLootEyebot", "bDoors:Guide")
    bool markers = MCM.GetModSettingBool("AutoLootEyebot", "bMarkers:Guide")
    float radiusMeters = MCM.GetModSettingFloat("AutoLootEyebot", "fDoorRadius:Guide")
    string settingsText = "guide settings locks=" + locks + " doors=" + glow + " markers=" + markers + " radiusMeters=" + radiusMeters
    if guideSettingsLog != settingsText
        Stage(settingsText)
        guideSettingsLog = settingsText
        guideScanLog = ""
    endif
    if !locks && !glow && !markers && !litLocks.Length && !litDoors.Length && !guideQuest.IsRunning()
        return
    endif
    Cell area = player.GetParentCell()
    if !area
        return
    endif
    Cell[] cells = new Cell[0]
    if !area.IsInterior() && (locks || glow || markers)
        cells = GardenOfEden3.GetGridCells()
    endif
    ObjectReference[] lockedRefs = new ObjectReference[0]
    ObjectReference[] visible = new ObjectReference[0]
    ObjectReference[] doors = new ObjectReference[0]
    if locks
        lockedRefs = ALE_Batch.GuideScan(cells, area.GetFormID(), 0)
    endif
    if glow
        visible = ALE_Batch.DoorScan(cells, area.GetFormID(), 1, radiusMeters)
    endif
    if locks && glow && lockedRefs.Length && visible.Length
        visible = System:Array.Except(visible as Var[], lockedRefs as Var[]) as ObjectReference[]
    endif
    if markers
        doors = ALE_Batch.DoorScan(cells, area.GetFormID(), 2, radiusMeters)
    endif
    if epoch != generation || area != player.GetParentCell()
        return
    endif
    string scanText = "guide scan cell=" + area + " locks=" + lockedRefs.Length + " doors3D=" + visible.Length + " markerDoors=" + doors.Length
    if guideScanLog != scanText
        Stage(scanText)
        guideScanLog = scanText
    endif
    UpdateGlow(lockFX, litLocks, lockedRefs)
    litLocks = lockedRefs
    UpdateGlow(doorFX, litDoors, visible)
    litDoors = visible
    UpdateDoorQuest(doors, markers)
EndFunction
