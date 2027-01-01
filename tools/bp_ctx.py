import base64, urllib.request, re
u = base64.b64encode(b"BpWindow").decode().replace("+","-").replace("/","_").replace("=","")
txt = urllib.request.urlopen("http://127.0.0.1:19527/api/bootstrap/"+u, timeout=10).read().decode("utf-8")
for key in ["SurPlayerList", "HunPlayer", "Picked"]:
    print("\n==== %s ====" % key)
    for m in list(re.finditer(re.escape(key), txt))[:4]:
        s = max(0, m.start()-160); e = min(len(txt), m.end()+200)
        print("  ...", txt[s:e].replace("\\n"," ")[:360])
