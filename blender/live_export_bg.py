"""live_export_bg.py —— 后台把 .blend 导出成 3dbp 引擎资产（不碰运行中的 Blender 界面）。

  "D:\\SteamLibrary\\steamapps\\common\\Blender\\blender.exe" -b "<file.blend>" \
      --python "<repo>\\3dbp\\blender\\live_export_bg.py" -- \
      --glb  "<repo>\\3dbp\\assets\\build\\live_scene.glb" \
      --json "<repo>\\3dbp\\assets\\build\\live_scene.json" \
      --log  "<repo>\\3dbp\\capture\\bg_export_<stamp>.log" \
      [--copy-blend "<repo>\\3dbp\\capture\\live_<stamp>.blend"]

和 live_capture.py 的区别：这里读的是磁盘上的存档；窗口标题带 `*`（有未保存改动）时，
运行中实例的内存状态会更新一些——需要那一份就走 live_capture.py 注入通道。
"""
import json
import os
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import bpy  # noqa: E402
import scene_snapshot as snap  # noqa: E402


def argval(name, default=None):
    argv = sys.argv
    if "--" not in argv:
        return default
    rest = argv[argv.index("--") + 1:]
    if name in rest:
        i = rest.index(name)
        if i + 1 < len(rest):
            return rest[i + 1]
    return default


repo = os.path.abspath(os.path.join(HERE, ".."))
glb = argval("--glb", os.path.join(repo, "assets", "build", "live_scene.glb"))
out_json = argval("--json", os.path.join(repo, "assets", "build", "live_scene.json"))
stamp = time.strftime("%Y%m%d-%H%M%S")
log_path = argval("--log", os.path.join(repo, "capture", "bg_export_%s.log" % stamp))
copy_blend = argval("--copy-blend")
run_path = os.path.join(repo, "capture", "last_run_bg.json")

os.makedirs(os.path.dirname(glb), exist_ok=True)
log = snap.Logger(log_path)

status, error, payload = "ok", None, None
t0 = time.time()
try:
    log("background export start; file=%r" % bpy.data.filepath)
    if copy_blend:
        try:
            bpy.ops.wm.save_as_mainfile(filepath=copy_blend, copy=True, compress=True)
            log("blend copy OK %.1f MB -> %s" % (os.path.getsize(copy_blend) / 1e6, copy_blend))
        except Exception as ex:
            log("blend copy FAILED: %s" % ex)
    payload = snap.collect_payload(log=log)
    snap.write_json(out_json, payload, log)
    snap.export_glb(glb, log)
except Exception as ex:
    status = "error"
    error = "%s: %s\n%s" % (type(ex).__name__, ex, traceback.format_exc())
    log("ERROR " + error)

run = {
    "status": status,
    "error": error,
    "mode": "background",
    "source_blend": bpy.data.filepath,
    "elapsed_s": round(time.time() - t0, 1),
    "glb": glb if os.path.exists(glb) else None,
    "glb_bytes": os.path.getsize(glb) if os.path.exists(glb) else 0,
    "json": out_json if os.path.exists(out_json) else None,
    "log": log_path,
    "stats": (payload or {}).get("stats"),
}
os.makedirs(os.path.dirname(run_path), exist_ok=True)
with open(run_path, "w", encoding="utf-8") as f:
    json.dump(run, f, ensure_ascii=False, indent=1)
log("DONE status=%s" % status)
log.close()
