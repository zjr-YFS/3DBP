"""校验发布 zip：完整性 + 包内 pck 的 sha256 + 使用说明是否已追加更新段。"""
import hashlib
import sys
import zipfile

zip_path = sys.argv[1]
ROOT = "3DBP-中世纪小屋-BP-v20/"
z = zipfile.ZipFile(zip_path)
print("testzip(坏文件):", z.testzip())
names = z.namelist()
print("entries:", len(names))
pck = [n for n in names if n.endswith("stage/3dbp-stage.pck")][0]
h = hashlib.sha256()
size = 0
with z.open(pck) as f:
    while True:
        b = f.read(1 << 20)
        if not b:
            break
        size += len(b)
        h.update(b)
print("pck entry:", pck)
print("pck bytes:", size)
print("pck sha256:", h.hexdigest().upper())
readme = [n for n in names if n.endswith("使用说明.txt")][0]
txt = z.read(readme).decode("utf-8")
print("readme 已含更新段:", "2026-12-28 修正" in txt)
print("readme bytes:", len(txt.encode("utf-8")))
