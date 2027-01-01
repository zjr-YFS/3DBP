import json, base64, urllib.request, re
u = base64.b64encode(b"BpWindow").decode().replace("+","-").replace("/","_").replace("=","")
body = urllib.request.urlopen("http://127.0.0.1:19527/api/bootstrap/"+u, timeout=10).read().decode("utf-8")
d = json.loads(body)
# 找 SurPlayerList / HunPlayer 出现的路径
found = []
def walk(o, path=""):
    if isinstance(o, dict):
        for k, v in o.items():
            if k in ("SurPlayerList","HunPlayer","Characters","PickedCharacters","BanCharacters"):
                found.append((path + "/" + k, v))
            walk(v, path + "/" + str(k))
    elif isinstance(o, list):
        for i, v in enumerate(o[:3]):
            walk(v, path + "[%d]" % i)
walk(d)
for p, v in found[:12]:
    s = json.dumps(v, ensure_ascii=False)
    print(p, "=>", s[:400])
print("\n=== Resources 数量 ===", len(d.get("Resources") or {}))
print("=== Layout 顶层键 ===", list((d.get("Layout") or {}).keys())[:15])
