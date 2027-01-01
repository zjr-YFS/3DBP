import re
p = r"C:\Users\win\Downloads\NeoBPSys.AwAUI-win-x64-AOT-82276bb\NeoBPSys.AwAUI.exe"
data = open(p, "rb").read()
toks = [b"--web", b"--port", b"--address", b"--pipe", b"webstream", b"WebStream", b"--autoweb", b"--no-web", b"web-renderer", b"WebRenderer"]
for t in toks:
    hits = [m.start() for m in re.finditer(re.escape(t), data)][:5]
    print("%-14s %d %s" % (t.decode(), len(hits), hits))
# 打印 --port / --pipe 附近字符串
for t in (b"--port", b"--pipe"):
    m = re.search(re.escape(t), data)
    if m:
        seg = data[max(0,m.start()-300):m.start()+400]
        print("\n== ctx", t.decode(), "==")
        for s in re.findall(rb"[\x20-\x7e]{4,90}", seg)[:22]:
            print("  ", s.decode())
