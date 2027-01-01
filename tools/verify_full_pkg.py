import zipfile, hashlib, os
p = r"C:\Users\win\Downloads\3DBP-中世纪小屋-NeoBP-v22.zip"
z = zipfile.ZipFile(p)
print("testzip:", z.testzip())
names = z.namelist()
print("entries:", len(names))
tops = sorted({n.split("/")[1] for n in names if n.count("/") >= 2})
print("top-level:", tops)
key = [n for n in names if n.endswith("程序/NeoBPSys.AwAUI.exe")][0]
h = hashlib.sha256()
with z.open(key) as f:
    while True:
        b = f.read(1 << 20)
        if not b: break
        h.update(b)
src = r"C:\Users\win\Downloads\NeoBPSys.AwAUI-win-x64-AOT-82276bb\NeoBPSys.AwAUI.exe"
h2 = hashlib.sha256(open(src, "rb").read()).hexdigest()
print("BP exe in zip:", key)
print("  sha256 zip :", h.hexdigest())
print("  sha256 src :", h2)
print("  match:", h.hexdigest() == h2)
sk = [n for n in names if n.endswith("stage/3dbp-stage.pck")][0]
print("stage pck:", sk, z.getinfo(sk).file_size)
