import base64, json, urllib.request
def b64u(s):
    return base64.b64encode(s.encode()).decode().replace("+","-").replace("/","_").replace("=","")
names = ["BpWindow","BpOverviewWindow","CutSceneWindow","MapV2Window"]
for n in names:
    u = b64u(n)
    url = "http://127.0.0.1:19527/api/bootstrap/" + u
    try:
        with urllib.request.urlopen(url, timeout=8) as r:
            body = r.read()
            print(n, u, "->", r.status, len(body))
            if len(body) < 400000:
                d = json.loads(body.decode("utf-8"))
                print("   keys:", list(d.keys())[:10])
                txt = body.decode("utf-8", "ignore")
                for k in ["HunPlayer","SurPlayerList","Character","Picked","Ban"]:
                    if k in txt: print("   contains", k)
    except Exception as e:
        print(n, u, "->", e)
