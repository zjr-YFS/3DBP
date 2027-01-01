import json, re
p = r"C:\Users\win\WorkBuddy\2026-12-13-20-01-43\3dbp\capture\bp_bootstrap.json"
raw = open(p, encoding="utf-8").read()
print("bytes", len(raw))
d = json.loads(raw)
print("top keys:", list(d.keys())[:20])
def walk(o, path="", depth=0, out=None):
    if out is None: out=[]
    if depth > 3: return out
    if isinstance(o, dict):
        for k, v in list(o.items())[:40]:
            walk(v, path + "/" + str(k), depth+1, out)
    elif isinstance(o, list):
        out.append(("LIST[%d] %s" % (len(o), path), ""))
        if o: walk(o[0], path + "[0]", depth+1, out)
    else:
        s = str(o)
        out.append((path, s[:60]))
    return out
rows = walk(d)
for k, v in rows[:80]:
    print("%-70s %s" % (k, v))
# 找角色名相关字段
print("\n=== 含 Hun/Sur/Pick 的键 ===")
for m in sorted(set(re.findall(r'"[A-Za-z]*(?:Hun|Sur|Pick|Character|Ban)[A-Za-z]*"', raw)))[:40]:
    print("  ", m)
