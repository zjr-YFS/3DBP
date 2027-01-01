import json, struct
p = r"C:\Users\win\WorkBuddy\2026-12-13-20-01-43\3dbp\godot\assets\medieval_cottage.glb"
d = open(p, "rb").read()
off = 12
js = None
while off < len(d):
    clen, ctype = struct.unpack("<II", d[off:off+8]); off += 8
    if ctype == 0x4E4F534A:
        js = json.loads(d[off:off+clen].decode("utf-8")); break
    off += clen
mats = [m.get("name", "?") for m in js.get("materials", [])]
print("materials:", len(mats))
for n in mats: print("  ", n)
