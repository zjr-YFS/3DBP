"""analyze_scene.py —— 摸清场景在「导出视角」下的真实体量（修饰器/几何节点展开后）。

  blender -b <file.blend> --python analyze_scene.py -- <out.json>

engine 侧（WPF Media3D）撑不住千万级三角面，所以导出前必须先知道：
  - 基础网格三角面（不含修饰器）
  - 依赖图求值后三角面（= 开了 export_apply 时的真实导出量）
  - 谁把量撑爆的（几何节点散布 / 细分）
"""
import json
import os
import sys

import bpy

out = None
if "--" in sys.argv:
    rest = sys.argv[sys.argv.index("--") + 1:]
    if rest:
        out = os.path.abspath(rest[0])
if not out:
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "capture", "scene_analysis.json")
os.makedirs(os.path.dirname(out), exist_ok=True)

dg = bpy.context.evaluated_depsgraph_get()

rows = []
base_total = 0
eval_total = 0
for ob in bpy.data.objects:
    if ob.type != 'MESH':
        continue
    me = ob.data
    try:
        me.calc_loop_triangles()
        base = len(me.loop_triangles)
    except Exception:
        base = 0
    base_total += base
    ev = 0
    try:
        eob = ob.evaluated_get(dg)
        em = eob.to_mesh()
        if em is not None:
            em.calc_loop_triangles()
            ev = len(em.loop_triangles)
            eob.to_mesh_clear()
    except Exception:
        ev = base
    eval_total += ev
    rows.append({
        "name": ob.name,
        "base": base,
        "eval": ev,
        "mods": [m.type for m in ob.modifiers],
        "hidden": bool(ob.hide_get() or ob.hide_render),
        "users_collection": [c.name for c in ob.users_collection],
    })

rows.sort(key=lambda r: -r["eval"])
inst_count = 0
try:
    inst_count = len(list(dg.object_instances))
except Exception:
    pass

payload = {
    "objects_mesh": len(rows),
    "base_tris": base_total,
    "eval_tris": eval_total,
    "depsgraph_instances": inst_count,
    "gn_objects": len([r for r in rows if "NODES" in r["mods"]]),
    "subsurf_objects": len([r for r in rows if "SUBSURF" in r["mods"]]),
    "top": rows[:30],
    "collections": [{"name": c.name, "objects": len(c.objects)} for c in bpy.data.collections],
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=1)

print("ANALYZE base_tris=%s eval_tris=%s gn_objects=%d instances=%d"
      % (format(base_total, ","), format(eval_total, ","), payload["gn_objects"], inst_count))
for r in rows[:12]:
    print("  %10s -> %10s  mods=%s  %s" % (format(r["base"], ","), format(r["eval"], ","), r["mods"], r["name"]))
print("WROTE", out)
