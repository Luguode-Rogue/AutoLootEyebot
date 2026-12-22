"""Build a non-localized FO4 plugin. Keep the legacy storage FormIDs."""
import mmap
from pathlib import Path
import struct
import sys

def u32(value):
    return struct.pack("<I", value)

def sub(tag, value=b""):
    if isinstance(value, str):
        value = value.encode("utf-8") + b"\0"
    return tag + struct.pack("<H", len(value)) + value

def record(tag, fid, data, flags=0):
    return struct.pack("<4sIIIIHH", tag, len(data), flags, fid, 0, 131, 0) + data

def group(label, kind, body):
    if isinstance(label, int):
        label = u32(label)
    return struct.pack("<4sI4sIII", b"GRUP", len(body)+24, label, kind, 0, 0) + body

def warehouse(esm):
    pos = esm.find(b"EDID\x10\x00WoodCrate_Empty\x00")
    if pos < 24 or esm[pos-24:pos-20] != b"CONT" or esm[pos-12:pos-8] != u32(0x4424D):
        raise ValueError("Fallout4.esm storage template missing")
    end = pos + struct.unpack_from("<I", esm, pos-20)[0]
    data = sub(b"EDID", "ALE_LootBin")
    while pos < end:
        tag, size = struct.unpack_from("<4sH", esm, pos)
        value = esm[pos+6:pos+6+size]
        if tag == b"FULL":
            data += sub(tag, "眼球机 · 物资仓库")
        elif tag == b"DATA":
            data += sub(tag, bytes([value[0] & ~2]) + value[1:])
        elif tag in (b"OBND", b"MODL", b"MODT", b"SNAM", b"QNAM"):
            data += sub(tag, value)
        pos += 6+size
    return record(b"CONT", 0x1000801, data)

def remote_effect():
    script = b"ALE_RemoteEffect"
    vmad = struct.pack("<4H", 6, 2, 1, len(script)) + script + bytes(3)
    data = bytearray(152)
    struct.pack_into("<I", data, 0, 0x00400002)
    struct.pack_into("<I", data, 64, 1)  # Script archetype
    struct.pack_into("<I", data, 80, 1)
    struct.pack_into("<f", data, 112, 1.0)
    struct.pack_into("<I", data, 140, 1)
    return record(b"MGEF", 0x1000809, sub(b"EDID", "ALE_RemoteMenuEffect") +
                  sub(b"VMAD", vmad) + sub(b"DATA", bytes(data)) +
                  sub(b"SNDD") + sub(b"DNAM", "打开眼球机后勤菜单"))

def remote_item(fid=0x1000808, name="ALE_Remote", description="使用后关闭哔哔小子，打开眼球机后勤菜单。可重复使用。"):
    return record(b"ALCH", fid, sub(b"EDID", name) +
                  sub(b"OBND", struct.pack("<6h", -6, -13, 0, 6, 5, 23)) +
                  sub(b"PTRN", u32(0x21A158)) + sub(b"FULL", "眼球机遥控器") +
                  sub(b"KSIZ", u32(1)) + sub(b"KWDA", u32(0x1CC46A)) +
                  sub(b"MODL", r"Props\StealthBoy01.nif") +
                  sub(b"DESC", description) +
                  sub(b"DATA", bytes(4)) + sub(b"ENIT", struct.pack("<5I", 0, 3, 0, 0, 0)) +
                  sub(b"DNAM", bytes(1)) + sub(b"EFID", u32(0x1000809)) + sub(b"EFIT", bytes(12)))

def message(fid, name, title, buttons):
    body = sub(b"EDID", name) + sub(b"DESC", title)
    body += sub(b"INAM", u32(0)) + sub(b"DNAM", u32(1))
    return record(b"MESG", fid, body + b"".join(sub(b"ITXT", b) for b in buttons))

def door_quest():
    # Fallout4.esm CZ uses QSTA -> ALCS with the same collection and reference ID.
    # Optional, initially empty collection like WorkshopParent. Start on demand.
    return record(b"QUST", 0x100080A, sub(b"EDID", "ALE_DoorGuide") +
                  sub(b"FULL", "眼球机 · 区域出入口") +
                  sub(b"DNAM", struct.pack("<HBBII", 0, 10, 0, 0, 6)) + sub(b"NEXT") +
                  sub(b"QOBJ", struct.pack("<H", 10)) + sub(b"FNAM", u32(0)) +
                  sub(b"NNAM", "查看附近可切换场景的门") + sub(b"QSTA", bytes(12)) +
                  sub(b"ANAM", u32(1)) + sub(b"ALCS", u32(0)) + sub(b"ALMI", bytes(1)) +
                  sub(b"ALST", u32(0)) + sub(b"ALID", "Doors") + sub(b"FNAM", u32(2)) +
                  sub(b"VTCK", u32(0)) + sub(b"ALED"))

def guide_shader(esm, source, name, fid):
    # Separate effects so Stop never removes a vanilla detection effect.
    key = sub(b"EDID", source)
    pos = esm.find(key)
    if pos < 24 or esm[pos-24:pos-20] != b"EFSH":
        raise ValueError("Missing shader " + source)
    size = struct.unpack_from("<I", esm, pos-20)[0]
    return record(b"EFSH", fid, sub(b"EDID", name) + esm[pos+len(key):pos+size])

def build(esm, out):
    cell_id = 0x1000800
    cell = record(b"CELL", cell_id, sub(b"EDID", "ALE_HoldingCell")+sub(b"DATA", b"\x01\x00"))
    box = record(b"REFR", 0x1000802, sub(b"EDID", "ALE_LootBinRef") +
                 sub(b"NAME", u32(0x1000801)) + sub(b"DATA", bytes(24)), 0x400)
    children = group(cell_id, 6, group(cell_id, 8, box))
    cells = group(b"CELL", 0, group(8, 2, group(4, 3, cell + children)))
    script = b"ALE_Logistics"
    vmad = struct.pack("<4H", 5, 2, 1, len(script)) + script + bytes(3)
    quest = record(b"QUST", 0x1000805, sub(b"EDID", "ALE_LogisticsQuest") +
                   sub(b"VMAD", vmad) + sub(b"DNAM", b"\x11"+bytes(11)) +
                   sub(b"NEXT") + sub(b"ANAM", u32(0)))
    menu = message(0x1000806, "ALE_Main", "眼球机 · 后勤管理",
                   ["查看仓库", "收集当前区域物资", "整理当前区域尸体", "更多功能", "关闭"])
    options = message(0x1000807, "ALE_Options", "眼球机 · 更多功能",
                      ["禁止收集指定容器", "允许收集指定容器", "返回"])
    menu += message(0x100080D, "ALE_Main_EN", "Eyebot · Logistics",
                    ["Open storage", "Collect nearby loot", "Gather nearby bodies", "More options", "Close"])
    options += message(0x100080E, "ALE_Options_EN", "Eyebot · More options",
                       ["Exclude targeted container", "Allow collection from targeted container", "Back"])
    menu += message(0x100080F, "ALE_Main_RU", "Глазобот · Управление",
                    ["Открыть хранилище", "Собрать предметы поблизости", "Собрать тела поблизости", "Другие действия", "Закрыть"])
    options += message(0x1000810, "ALE_Options_RU", "Глазобот · Другие действия",
                       ["Исключить выбранный контейнер", "Разрешить сбор из выбранного контейнера", "Назад"])
    # Button indexes are shared with ALE_Logistics.QueueManual and the native source filter.
    confirm = message(0x1000814, "ALE_CollectHome_CN",
                      "这是你的聚落。本次收集哪些物资？禁收标记和偷窃设置仍然有效。",
                      ["全部收集（含聚落物资）", "只收本聚落物资（不搜尸体）", "只搜尸体", "只搜容器", "只收地面物品", "只采植物",
                       "常规收集（跳过聚落物资）", "取消本次操作"])
    confirm += message(0x1000815, "ALE_CollectHome_EN",
                       "You own this settlement. What should the Eyebot collect? Container exclusions and theft settings still apply.",
                       ["Everything including settlement supplies", "This settlement's supplies only (no bodies)", "Bodies only",
                        "Containers only", "Loose items only", "Plants only", "Regular loot (skip settlement supplies)", "Cancel"])
    confirm += message(0x1000816, "ALE_CollectHome_RU",
                       "Это ваше поселение. Что собрать? Запреты для контейнеров и настройки кражи сохраняются.",
                       ["Всё, включая запасы поселения", "Только запасы поселения (без тел)", "Только с тел",
                        "Только из контейнеров", "Только предметы на земле", "Только растения", "Сбор без запасов поселения", "Отмена"])
    header = record(b"TES4", 0, sub(b"HEDR", struct.pack("<fII", 1.0, 32, 0x817)) +
                    sub(b"CNAM", "AutoLootEyebot") + sub(b"MAST", "Fallout4.esm") + sub(b"DATA", bytes(8)))
    plugin = (header + group(b"MGEF", 0, remote_effect()) + group(b"CONT", 0, warehouse(esm)) +
              group(b"ALCH", 0, remote_item() +
                    remote_item(0x1000811, "ALE_DescCN") +
                    remote_item(0x1000812, "ALE_DescEN", "Use this remote and close the Pip-Boy to open the Eyebot menu. Reusable.") +
                    remote_item(0x1000813, "ALE_DescRU", "Используйте пульт и закройте Пип-бой, чтобы открыть меню глазобота. Пульт многоразовый.")) + cells + group(b"QUST", 0, quest + door_quest()) +
              group(b"EFSH", 0, guide_shader(esm, "DetectLifePATargetFXS", "ALE_LockFX", 0x100080B) +
                    guide_shader(esm, "DetectLifeFXS", "ALE_DoorFX", 0x100080C)) +
              group(b"MESG", 0, menu+options+confirm))
    (out/"AutoLootEyebot.esp").write_bytes(plugin)
    (out/"Seq").mkdir(exist_ok=True)
    (out/"Seq/AutoLootEyebot.seq").write_bytes(u32(0x1000805))

if __name__ == "__main__":
    with open(sys.argv[1], "rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as esm:
        build(esm, Path(sys.argv[2]))
