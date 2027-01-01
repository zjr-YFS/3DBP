"""analyze_instances.py —— 统计依赖图里的实例（粒子/几何节点散布），决定引擎侧怎么降级。

  blender -b <file.blend> --python analyze_instances.py -- <out.json>
"""
import json
import os
import sys
import collections

import bpy

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "capture", "instances.json")
if "--" in sys.argv:
    rest = sys.argv[sys.argv.index("--") + 1:]
    if rest:
        out = os.path.abspath(rest[0])
os.makedirs(os.path.dirname(out), exist_ok=True)

dg = bpy.context.evaluated_depsgraph_get()
per_source = collections.defaultdict(lambda: {"count": 0, "tris": 0, "is_instance": 0, "parent": set()})

for inst in dg.object_instances:
    ob = inst.object
    if ob is None or ob.type != 'MESH':
        continue
    me = ob.data
    try:
        me.calc_loop_triangles()
        tris = len(me.loop_triangles)
    except Exception:
        tris = 0
    key = ob.name
    rec = per_source[key]
    rec["count"] += 1
    rec["tris"] = tris
    if inst.is_instance:
        rec["is_instance"] += 1
    try:
        inst_ob = inst.instance_object
        if inst_ob is not None:
            rec["parent"].add(inst_ob.name)
    except Exception:
        pass

rows = []
for name, rec in per_source.items():
    rows.append({
        "name": name,
        "instances": rec["count"],
        "instanced": rec["is_instance"],
        "tris_each": rec["tris"],
        "tris_total": rec["tris"] * rec["count"],
    })
rows.sort(key=lambda r: -r["tris_total"])

payload = {
    "total_instances": sum(r["instances"] for r in rows),
    "total_tris_if_realized": sum(r["tris_total"] for r in rows),
    "sources": rows[:60],
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=1)

print("INSTANCES total=%d tris_if_realized=%s"
      % (payload["total_instances"], format(payload["total_tris_if_realized"], ",")))
for r in rows[:15]:
    print("  n=%-6d each=%-7d total=%-12s %s" % (r["instances"], r["tris_each"],
                                                 format(r["tris_total"], ","), r["name"]))
print("WROTE", out)
