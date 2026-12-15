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

def remote_item():
    return record(b"ALCH", 0x1000808, sub(b"EDID", "ALE_Remote") +
                  sub(b"OBND", struct.pack("<6h", -6, -13, 0, 6, 5, 23)) +
                  sub(b"PTRN", u32(0x21A158)) + sub(b"FULL", "眼球机遥控器") +
                  sub(b"KSIZ", u32(1)) + sub(b"KWDA", u32(0x1CC46A)) +
                  sub(b"MODL", r"Props\StealthBoy01.nif") +
                  sub(b"DESC", "使用后关闭哔哔小子，打开眼球机后勤菜单。可重复使用。") +
                  sub(b"DATA", bytes(4)) + sub(b"ENIT", struct.pack("<5I", 0, 3, 0, 0, 0)) +
                  sub(b"DNAM", bytes(1)) + sub(b"EFID", u32(0x1000809)) + sub(b"EFIT", bytes(12)))

def message(fid, name, title, buttons):
    body = sub(b"EDID", name) + sub(b"DESC", title)
    body += sub(b"INAM", u32(0)) + sub(b"DNAM", u32(1))
    return record(b"MESG", fid, body + b"".join(sub(b"ITXT", b) for b in buttons))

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
    header = record(b"TES4", 0, sub(b"HEDR", struct.pack("<fII", 1.0, 18, 0x80A)) +
                    sub(b"CNAM", "AutoLootEyebot") + sub(b"MAST", "Fallout4.esm") + sub(b"DATA", bytes(8)))
    plugin = (header + group(b"MGEF", 0, remote_effect()) + group(b"CONT", 0, warehouse(esm)) +
              group(b"ALCH", 0, remote_item()) + cells + group(b"QUST", 0, quest) + group(b"MESG", 0, menu+options))
    (out/"AutoLootEyebot.esp").write_bytes(plugin)
    (out/"Seq").mkdir(exist_ok=True)
    (out/"Seq/AutoLootEyebot.seq").write_bytes(u32(0x1000805))

if __name__ == "__main__":
    with open(sys.argv[1], "rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as esm:
        build(esm, Path(sys.argv[2]))
