"""Build a Chinese MCM entry with three pages sharing setting and hotkey IDs."""
from pathlib import Path
import json, sys

out = Path(sys.argv[1])
name = "AutoLootEyebot"
base = Path("MCM/Config") / name
(out/base).mkdir(parents=True, exist_ok=True)
labels = {}
def label(key, cn, en, ru):
    token = "$ALE_" + key
    labels[token] = (cn, en, ru)
    return token

content = []
config = dict(minMcmVersion=4, modName=name, displayName="眼球机自动搜刮",
              pluginRequirements=[name+".esp"], pages=[])
keys = dict(modName=name, keybinds=[])
def section(text):
    content.append(dict(type="section", text=text))
def action(fn):
    return dict(type="CallFunction",form=name+".esp|805",function=fn)
def key(fn, text, helptext):
    ident="ALE_"+fn
    content.append(dict(type="hotkey",id=ident,text=text,help=helptext,valueOptions=dict(allowModifierKeys=True)))
    keys["keybinds"].append(dict(id=ident,desc=text,action=action(fn)))
def button(fn, text, helptext):
    content.append(dict(type="button",text=text,help=helptext,action=action(fn)))

section(label("Area","尸体整理","Body gathering","Сбор тел"))
content.append(dict(type="slider",id="fCorpseRadius:Gather",
    text=label("Radius","室外跨区搬尸半径","Outdoor radius across cells","Радиус сбора за пределами ячейки"),
    help=label("RadiusHelp",
    "默认 10000 游戏单位，下次搬尸生效。当前区域全收，室外额外搜索半径内已加载的尸体。物资搜刮仍为 2048。",
    "Default 10000 game units. Applies on the next gather. Includes the entire current cell and loaded bodies within range outdoors. The loot radius stays at 2048.",
    "По умолчанию 10000 игровых единиц. Со следующего сбора учитывается вся текущая ячейка и загруженные тела в радиусе на открытой местности. Радиус сбора вещей остаётся 2048."),
    valueOptions=dict(sourceType="ModSettingFloat",min=500,max=16000,step=100)))
def toggle(key, title, hint, group="Guide"):
    content.append(dict(type="switcher",id="b"+key+":"+group,text=label(key,*title),
                        help=label(key+"Help",*hint),valueOptions=dict(sourceType="ModSettingBool")))
section(label("LootRules","物资收集","Item collection","Сбор предметов"))
toggle("Settlements",("自动收集自有聚落物资","Auto-loot owned settlements","Автосбор в своих поселениях"),
       ("包括普通容器、地面物品和作物。手动收集时单独选择范围。禁收标记始终有效。",
        "Include ordinary containers, loose items and crops in owned settlements. Choose the scope separately for each manual collection. Excluded containers stay protected.",
        "Включает обычные контейнеры, предметы на земле и урожай. При ручном сборе выберите категорию. Запреты для контейнеров сохраняются."), "Loot")
toggle("Steal",("允许收集需偷窃的物品","Allow stealing","Разрешить кражу"),
       ("自动和手动收集均可拿取他人物资，可能触发犯罪反应。仍跳过锁、陷阱、商人库存和任务物品。",
        "Allow automatic and manual collection of owned items. May provoke a crime response. Locks, traps, merchant stock and quest items stay protected.",
        "Разрешает брать чужие вещи при ручном и автосборе. Возможна реакция на кражу. Замки, ловушки, товары торговцев и квестовые предметы защищены."), "Loot")
section(label("Guide","探索辅助","Exploration","Исследование"))
toggle("Locks",("高亮所有上锁物件","Highlight all locked objects","Подсвечивать все запертые объекты"),
       ("包括容器、门和需要破解的终端机。解锁后取消锁高亮。","Includes containers, doors and terminals that require hacking. Clears on unlock.","Включая контейнеры, двери и терминалы. Подсветка снимается после разблокировки."))
content.append(dict(type="slider", id="fDoorRadius:Guide",
    text=label("DoorRadius","找门半径（米）","Door search radius (m)","Радиус поиска дверей (м)"),
    help=label("DoorRadiusHelp","默认 20 米。按直线距离限制门高亮和任务标记，不影响上锁物件高亮。",
        "Default 20 m. Limits door highlights and quest markers by direct distance. Does not limit lock highlights.",
        "По умолчанию 20 м. Ограничивает подсветку дверей и метки задания по прямой. Не ограничивает подсветку запертых объектов."),
    valueOptions=dict(sourceType="ModSettingFloat",min=1,max=100,step=1)))
toggle("Doors",("高亮换场景门","Highlight load doors","Подсвечивать двери перехода"),
       ("仅高亮带传送目的地的门。","Only doors linked to another area glow.","Только двери, ведущие в другую зону."))
toggle("Markers",("将换场景门标为任务目标","Track load doors as quest targets","Показывать двери перехода как цели задания"),
       ("标记找门半径内的换场景门，无需开启高亮。","Mark load doors within the search radius. Independent of highlights.","Двери перехода в радиусе поиска. Работает без подсветки."))
section(label("Keys","快捷键","Hotkeys","Горячие клавиши"))
key("OpenMenu",label("Menu","打开眼球机菜单","Open Eyebot menu","Открыть меню глазобота"),
    label("MenuHelp","支持组合键，无需携带遥控器。","Supports key combinations. No remote required.","Можно назначить сочетание клавиш. Пульт не нужен."))
key("QuickArrange",label("Bodies","直接整理尸体","Gather bodies","Собрать тела"),
    label("BodiesHelp","将范围内的尸体集中到身边，不打开菜单。","Bring nearby bodies to you without opening the menu.","Переместить тела к вам без открытия меню."))
key("QuickCollect",label("Loot","直接搜刮物资","Collect loot","Собрать предметы"),
    label("LootHelp","立即搜刮当前区域和附近物资，仍遵守保护规则。","Collect eligible loot in the current cell and nearby. Protection rules still apply.","Собрать доступные предметы в текущей ячейке и поблизости с учётом правил защиты."))
key("QuickStorage",label("Storage","直接打开仓库","Open storage","Открыть хранилище"),
    label("StorageHelp","直接打开眼球机的物资箱，无需遥控器。","Open the Eyebot stash without the remote.","Открыть хранилище глазобота без пульта."))
section(label("Tools","后勤管理","Logistics","Управление"))
button("GiveRemote",label("Remote","领取眼球机遥控器","Get Eyebot remote","Получить пульт глазобота"),
    label("RemoteHelp","背包中没有遥控器时领取一个。在辅助品栏使用后退出哔哔小子即可打开菜单。","Get a remote if you have none. Use it under Aid and close the Pip-Boy to open the menu.","Получить пульт, если его нет. Используйте его в разделе «Помощь» и закройте Пип-бой, чтобы открыть меню."))
button("ShowCollectionReport",label("Report","查看收集记录","View collection report","Отчёт о сборе"),
    label("ReportHelp","关闭暂停菜单后查看最近的手动收集、自动入库、队列和搬尸结果。","Close the pause menu to see manual and automatic results, pending tasks and body count.","Закройте меню паузы, чтобы увидеть результаты ручного и автоматического сбора, очередь и данные о сборе тел."))

def render(data, lang=None):
    s=json.dumps(data, ensure_ascii=False, indent=4)
    if lang is not None:
        for token, values in labels.items():
            s=s.replace(json.dumps(token),json.dumps(values[lang],ensure_ascii=False))
    return (s+"\n").encode("utf-8")

# The MCM list has one fixed title. Each page binds the same controls.
for language, title in enumerate(("设置", "Settings", "Настройки")):
    fn, caption, hint = (
        ("UseChinese", "切换功能语言为中文", "将眼球机菜单、提示、报告、遥控器、仓库和找门任务切换为中文。"),
        ("UseEnglish", "Use English in game", "Use English for Eyebot menus, notifications, reports, the remote, storage and the door quest."),
        ("UseRussian", "Использовать русский в игре", "Перевести меню, уведомления, отчёты, пульт, хранилище и задание по поиску дверей на русский язык."),
    )[language]
    switch = dict(type="button", text=caption, help=hint, action=action(fn))
    config["pages"].append(dict(pageDisplayName=title, content=[switch] + json.loads(render(content, language))))
(out/base/"config.json").write_bytes(render(config))
(out/base/"keybinds.json").write_bytes(render(keys, 0))
(out/base/"settings.ini").write_bytes(b"[Main]\r\niLanguage=0\r\n[Gather]\r\nfCorpseRadius=10000.000000\r\n[Loot]\r\nbSettlements=0\r\nbSteal=0\r\n[Guide]\r\nbLocks=0\r\nbDoors=0\r\nbMarkers=0\r\nfDoorRadius=20.000000\r\n")
translations=out/"Interface/Translations"
translations.mkdir(parents=True,exist_ok=True)
for i,code in enumerate(("cn","en","ru")):
    text="".join(f"{token}\t{values[i]}\r\n" for token,values in labels.items())
    (translations/f"{name}_{code}.txt").write_bytes(b"\xff\xfe"+text.encode("utf-16le"))
(out/"meta.ini").write_text("[General]\ngameName=Fallout4\nmodid=0\nversion=1.5.18\ncategory=\"-1,\"\ninstallationFile=AutoLootEyebot-1.5.18\nnotes=Area collection + nearby bodies\n",encoding="utf-8")
