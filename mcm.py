"""Build the MCM resources and language overrides for profiles using a different game language."""
from pathlib import Path
import json, sys, zipfile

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
config = dict(minMcmVersion=4, modName=name, displayName=label("Title","眼球机自动搜刮","AutoLoot Eyebot","Автосбор глазобота"),
              pluginRequirements=[name+".esp"], content=content)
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
    label("ReportHelp","关闭暂停菜单后查看最近的自动入库、排队情况和搬尸结果。","Close the pause menu to see the latest automatic deposit, pending tasks and body count.","Закройте меню паузы, чтобы увидеть результаты автосбора, очередь и данные о сборе тел."))

def render(data, lang=None):
    s=json.dumps(data, ensure_ascii=False, indent=4)
    if lang is not None:
        for token, values in labels.items():
            s=s.replace(json.dumps(token),json.dumps(values[lang],ensure_ascii=False))
    return (s+"\n").encode("utf-8")

files={"config.json":config,"keybinds.json":keys}
for file, data in files.items():
    (out/base/file).write_bytes(render(data))
(out/base/"settings.ini").write_bytes(b"[Gather]\r\nfCorpseRadius=10000.000000\r\n")
translations=out/"Interface/Translations"
translations.mkdir(parents=True,exist_ok=True)
for i,code in enumerate(("cn","en","ru")):
    text="".join(f"{token}\t{values[i]}\r\n" for token,values in labels.items())
    (translations/f"{name}_{code}.txt").write_bytes(b"\xff\xfe"+text.encode("utf-16le"))
    with zipfile.ZipFile(out.parent/f"ALE-MCM-{code}.zip","w",zipfile.ZIP_DEFLATED) as package:
        for file, data in files.items():
            package.writestr((base/file).as_posix(),render(data,i))
(out/"meta.ini").write_text("[General]\ngameName=Fallout4\nmodid=0\nversion=1.4.4\ncategory=\"-1,\"\ninstallationFile=AutoLootEyebot-1.4.4\nnotes=Area collection + nearby bodies\n",encoding="utf-8")
