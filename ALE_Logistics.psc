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

string Function TextFor(string cn, string en, string ru)
    if uiLanguage == 1
        return en
    elseif uiLanguage == 2
        return ru
    endif
    return cn
EndFunction

string Function ReportText(string cn, string en, string ru)
    ; Pre-1.5.6 saves have only the original report.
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
    if !selectedMenu || !selectedOptions || F4SE.GetPluginVersion("ALE_Batch") < 12 || !ALE_Batch.ApplyLabels(choice)
        Stage("ERROR missing language forms or ALE_Batch v12, language=" + choice)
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
    Stage("=== ALE 1.5.6 load lootRadius=2048 ===")
    if F4SE.GetPluginVersion("ALE_Batch") < 12
        Stage("ERROR ALE_Batch.dll unavailable")
        Debug.MessageBox(TextFor("眼球机批处理插件 ALE_Batch.dll 未加载，收集未启动。需要 F4SE 和 Fallout 4 1.10.163。", "ALE_Batch.dll v12 required. Collection stopped. Check F4SE and Fallout 4 1.10.163.", "Для сбора нужна ALE_Batch.dll v12. Проверьте F4SE и Fallout 4 1.10.163."))
        return
    endif
    ApplyLanguage(MCM.GetModSettingInt("AutoLootEyebot", "iLanguage:Main"))
    if !bin || !mainMenu || !options || !settlements
        Debug.MessageBox(TextFor("缺少眼球机仓库、菜单或 WorkshopParent", "Missing storage, menus or WorkshopParent.", "Не найдено хранилище, меню или WorkshopParent."))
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
                if source && source.IsLoaded() && (!(waiting.GetBaseObject() as Flora) || waiting.Is3DLoaded())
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

Function RequestCollection()
    Reach zone = PlayerReach()
    if !zone
        Debug.Notification(TextFor("区域未加载，无法收集", "Area not loaded. Cannot collect loot.", "Локация не загружена. Сбор невозможен."))
        return
    endif
    Debug.Notification(TextFor("正在收集当前区域和附近物资", "Collecting loot in this area and nearby", "Сбор предметов здесь и поблизости"))
    ObjectReference[] inside = Capture(zone.area)
    ObjectReference[] refs = Coverage(zone, inside)
    Stage("manual cell=" + zone.area + " cellRefs=" + inside.Length + " combined=" + refs.Length)
    manualQueue = MergeRefs(manualQueue, refs)
    manualRequested = true
EndFunction

Function DrainCollection(int epoch)
    if retryDue && deferred.Length && !working.Length && !manualRequested && !pausedAuto.Length && !retryManual.Length
        RetryDeferred()
        if epoch != generation || batchActive
            return
        endif
    endif
    if !manualRequested && !retryManual.Length && !pausedAuto.Length && !published.Length && !working.Length
        return
    endif
    transferring = true
    bool manual = false
    if working.Length
        manual = workingManual
    elseif manualRequested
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
    ObjectReference[] targets = working
    workingManual = manual
    cachedPlace = None
    int i = workIndex
    int total = 0
    int held = 0
    int skipped = 0
    int empty = 0
    int failures = 0
    int requeued = 0
    int startedAt = i
    batchItems = 0
    float began = Utility.GetCurrentRealTime()
    ObjectReference[] excluded = ALE_Batch.SelectRefs(targets, 0)
    Stage("collect begin manual=" + manual + " targets=" + targets.Length + " prefiltered=" + excluded.Length + " start=" + startedAt)
    while i < targets.Length
        if epoch != generation
            transferring = false
            return
        endif
        ObjectReference target = targets[i]
        if !manual && (manualRequested || batchActive)
            ObjectReference[] tail = System:Array.Skip(targets as Var[], i) as ObjectReference[]
            pausedAuto = MergeRefs(tail, pausedAuto)
            requeued = tail.Length
            i = targets.Length
        else
            if !target || excluded.Find(target) >= 0 || target == bin || target == player || target.IsDeleted() || target.IsDisabled() || target.GetContainer()
                skipped += 1
            elseif !player.GetParentCell() || !target.GetParentCell()
                DeferSource(target, manual)
                held += 1
            elseif trappedOnEntry.Find(target) >= 0
                skipped += 1
            else
                sourceFailed = false
                sourceEmpty = false
                Form sourceBase = target.GetBaseObject()
                int deliveredCount = Collect(target, sourceBase)
                total += deliveredCount
                batchItems = total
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
    Stage("collect complete manual=" + manual + " transferred=" + total + " skipped=" + skipped + " empty=" + empty + " processed=" + (i - startedAt - requeued) + " requeued=" + requeued + " deferred=" + held + " failed=" + failures + " seconds=" + (Utility.GetCurrentRealTime() - began))
    if !manual
        lastAuto = "上次自动收集：入库 " + total + " 件，跳过 " + skipped + "，空 " + empty + "，重新排队 " + requeued + "，失败 " + failures
        lastAutoEN = "Last auto-collection. Stored " + total + ", skipped " + skipped + ", empty " + empty + ", requeued " + requeued + ", failed " + failures
        lastAutoRU = "Последний автосбор. В хранилище " + total + ", пропущено " + skipped + ", пусто " + empty + ", повторно в очереди " + requeued + ", ошибок " + failures
    endif
    if manual
        Debug.Notification(TextFor("入库 ", "Stored ", "В хранилище ") + total + TextFor(" 件，跳过 ", ", skipped ", ", пропущено ") + skipped + TextFor("，空 ", ", empty ", ", пусто ") + empty + TextFor("，待处理 ", ", pending ", ", ожидают ") + held + TextFor("，失败 ", ", failed ", ", ошибок ") + failures)
    elseif failures > 0
        Debug.Notification(TextFor("眼球机有 ", "Failed sources — ", "Не удалось собрать из источников — ") + failures + TextFor(" 个来源收集失败，请查看日志", ". Check the log.", ". Проверьте журнал."))
    endif
EndFunction

Function DeferSource(ObjectReference target, bool manual)
    if manual && manualDeferred.Find(target) < 0
        manualDeferred = IncludeRef(manualDeferred, target)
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
    int remaining = pending.Length + published.Length + pausedAuto.Length + retryManual.Length + working.Length - workIndex + manualQueue.Length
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
        if !vendors || !vendors.Length
            sourceFailed = true
            return 0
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
    return plant && !plant.IsDeleted() && !plant.IsDisabled() && plant.GetBaseObject() == base && !plant.IsActivationBlocked() && !plant.IsQuestItem() && !GardenOfEden.IsCrimeToActivate(plant) && !GardenOfEden2.IsHarvested(plant)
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
    if !HarvestAllowed(plant, base)
        return 0
    endif
    Form crop = GardenOfEden2.GetProduceForm(base)
    Form[] products
    if crop
        products = HarvestProducts(crop)
    endif
    if !products || products.Length == 0
        ; Script-only flora can still grant perks. Never guess at backpack contents.
        if HarvestAllowed(plant, base)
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
    if !HarvestAllowed(plant, base)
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
    if !received || packPending || quiet < 2
        sourceFailed = true
        string plantName1223 = base.GetName()
        lastHarvestFailure = plantName1223 + "，采摘奖励尚未确认，未转移"
        lastHarvestFailureEN = plantName1223 + " — reward unconfirmed. Nothing transferred."
        lastHarvestFailureRU = plantName1223 + " — награда не подтверждена. Ничего не перемещено."
        Stage("harvest unsettled plant=" + plant + " crop=" + crop + " activated=" + accepted + " harvested=" + GardenOfEden2.IsHarvested(plant) + " events=" + events + " packPending=" + packPending + " polls=" + polls)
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
    if F4SE.GetPluginVersion("ALE_Batch") < 12
        Debug.MessageBox(TextFor("眼球机批处理插件未加载，无法搬运尸体", "Cannot gather bodies. ALE_Batch.dll v12 required.", "Для сбора тел нужна ALE_Batch.dll v12."))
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
    if !stable || stable.Length < 9 || stable.Length != 9 + stable[0]
        Stage("batch final observation interrupted id=" + request)
        Debug.Notification(TextFor("搬运后最终位置读取中断", "Final position check interrupted", "Итоговая проверка позиций прервана"))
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
