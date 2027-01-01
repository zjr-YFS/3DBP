"""probe.py —— 注入通道自检：确认能用 Python Console 读运行中 Blender 的实时场景。

产物：capture/_probe.json（版本/场景名/物体数/是否有未保存改动）
"""
import bpy
import json
import os
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
OUT = os.path.join(REPO, "capture", "_probe.json")
os.makedirs(os.path.dirname(OUT), exist_ok=True)

sc = bpy.context.scene
data = {
    "ok": True,
    "at": time.strftime("%Y-%m-%dT%H:%M:%S"),
    "blender": bpy.app.version_string,
    "filepath": bpy.data.filepath,
    "scene": sc.name,
    "is_dirty": bool(bpy.data.is_dirty),
    "objects": len(bpy.data.objects),
    "meshes": len([o for o in bpy.data.objects if o.type == 'MESH']),
    "cameras": [o.name for o in bpy.data.objects if o.type == 'CAMERA'],
    "lights": len([o for o in bpy.data.objects if o.type == 'LIGHT']),
    "collections": [c.name for c in bpy.data.collections][:40],
    "engine": sc.render.engine,
}
with open(OUT, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=1)
print("PROBE OK", OUT)
