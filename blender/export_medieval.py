"""3DBP 场景移植 —— 把「草地中世纪小房子」导出成引擎可用资产（只读，不改 .blend）

用法：
  blender -b "<草地中世纪小房子.blend>" --python export_medieval.py -- <out_glb> <assets_dir>
产出：
  <out_glb>                     静态 GLB（贴图内嵌，应用修改器到当前帧）
  <assets_dir>/medieval_cameras.json   3 个原始摄像机（position/forward/up/fov）
  <assets_dir>/medieval_lights.json    SUN 光（方向/能量/颜色/角度）
  <assets_dir>/medieval_meta.json      包围盒 / 世界色 / 计数
"""
import bpy
import json
import math
import os
import sys
import time

from mathutils import Matrix, Vector

argv = sys.argv
rest = argv[argv.index("--") + 1:] if "--" in argv else []
out_glb = os.path.abspath(rest[0]) if len(rest) > 0 else os.path.join(os.path.dirname(__file__), "..", "godot", "assets", "medieval_cottage.glb")
assets_dir = os.path.abspath(rest[1]) if len(rest) > 1 else os.path.dirname(out_glb)
os.makedirs(assets_dir, exist_ok=True)
os.makedirs(os.path.dirname(out_glb), exist_ok=True)

# Blender(Z-up) -> glTF/Godot(Y-up): (x, y, z) -> (x, z, -y)
S = Matrix(((1, 0, 0, 0),
            (0, 0, 1, 0),
            (0, -1, 0, 0),
            (0, 0, 0, 1)))
S_inv = S.inverted()


def eng_pos(v):
    return [round(v.x, 5), round(v.z, 5), round(-v.y, 5)]


def eng_dir(v):
    v = v.normalized()
    return [round(v.x, 6), round(v.z, 6), round(-v.y, 6)]


def log(*a):
    print("[medieval]", *a, flush=True)


sc = bpy.context.scene
t0 = time.time()

# ---------------------------------------------------------------- 场景体量 / 包围盒
mn = [1e18] * 3
mx = [-1e18] * 3
mesh_n = tris = 0
for ob in bpy.data.objects:
    if ob.type != 'MESH' or ob.hide_render:
        continue
    mesh_n += 1
    m = ob.matrix_world
    for c in ob.bound_box:
        w = S @ (m @ Vector(c))
        for i in range(3):
            mn[i] = min(mn[i], w[i])
            mx[i] = max(mx[i], w[i])
    try:
        tris += sum(max(1, len(p.vertices) - 2) for p in ob.data.polygons)
    except Exception:
        pass
log("meshes", mesh_n, "tris~", tris, "bounds", [round(v, 2) for v in mn], [round(v, 2) for v in mx])

# ---------------------------------------------------------------- 相机
cams = []
for ob in bpy.data.objects:
    if ob.type != 'CAMERA':
        continue
    cam = ob.data
    m = ob.matrix_world
    rot = m.to_3x3()
    cams.append({
        "name": ob.name,
        "position": eng_pos(m.translation),
        "forward": eng_dir(rot @ Vector((0, 0, -1))),
        "up": eng_dir(rot @ Vector((0, 1, 0))),
        "lens_mm": round(cam.lens, 4),
        "fov_x_deg": round(math.degrees(cam.angle_x), 4),
        "fov_y_deg": round(math.degrees(cam.angle_y), 4),
        "clip_start": round(cam.clip_start, 3),
        "clip_end": round(cam.clip_end, 3),
        "is_final": ob.name.startswith("封面"),
        "collections": [c.name for c in ob.users_collection],
    })
cams.sort(key=lambda c: (not c["is_final"], c["name"]))
with open(os.path.join(assets_dir, "medieval_cameras.json"), "w", encoding="utf-8") as f:
    json.dump({"cameras": cams}, f, ensure_ascii=False, indent=1)
log("cameras", [c["name"] for c in cams])

# ---------------------------------------------------------------- 灯光
lights = []
for ob in bpy.data.objects:
    if ob.type != 'LIGHT':
        continue
    L = ob.data
    rot = ob.matrix_world.to_3x3()
    lights.append({
        "name": ob.name,
        "light_type": L.type,
        "position": eng_pos(ob.matrix_world.translation),
        "forward": eng_dir(rot @ Vector((0, 0, -1))),
        "up": eng_dir(rot @ Vector((0, 1, 0))),
        "energy": round(L.energy, 4),
        "color": [round(float(c), 5) for c in L.color],
        "angle": round(getattr(L, "angle", 0.0), 5),
        "use_shadow": bool(getattr(L, "use_shadow", True)),
    })
with open(os.path.join(assets_dir, "medieval_lights.json"), "w", encoding="utf-8") as f:
    json.dump({"lights": lights}, f, ensure_ascii=False, indent=1)
log("lights", [(l["name"], l["light_type"], l["energy"]) for l in lights])

# ---------------------------------------------------------------- 世界 / 色彩
world_bg = [0.05, 0.08, 0.14, 1.0]
world_strength = 1.0
if sc.world and sc.world.use_nodes and sc.world.node_tree:
    for n in sc.world.node_tree.nodes:
        if n.type == 'BACKGROUND':
            world_bg = [round(float(v), 4) for v in n.inputs[0].default_value]
            world_strength = round(float(n.inputs[1].default_value), 4)
meta = {
    "source": bpy.data.filepath,
    "blender_version": bpy.app.version_string,
    "meshes": mesh_n,
    "triangles_estimate": tris,
    "bounds_min": [round(v, 3) for v in mn],
    "bounds_max": [round(v, 3) for v in mx],
    "world_background": world_bg,
    "world_strength": world_strength,
    "view_transform": sc.view_settings.view_transform,
    "view_look": sc.view_settings.look,
    "view_exposure": round(sc.view_settings.exposure, 4),
    "images": len([i for i in bpy.data.images if i.type == 'IMAGE']),
    "materials": len(bpy.data.materials),
    "exported_at": time.strftime("%Y-%m-%d %H:%M:%S"),
}
with open(os.path.join(assets_dir, "medieval_meta.json"), "w", encoding="utf-8") as f:
    json.dump(meta, f, ensure_ascii=False, indent=1)

# ---------------------------------------------------------------- 减面（仅内存，不保存 .blend）
# 场景真实面数 63.6M：其中 500 棵松树（粒子散布）=44.5M、749 块石头=8.4M。
# 对「模板对象」加 Decimate，所有散布实例共享同一份减面结果；目标是渲染 ~19M 面、可交互。
DECIMATE_RULES = [
    ("Tree_Abies-concolor_B_spring-summer-autumn", 0.08),      # 123k -> ~10k  (x253)
    ("Tree_Abies-concolor_A_spring-summer-autumn.001", 0.16),   # 56k  -> ~9k   (x249)
    ("Tree_Abies-concolor_A_spring-summer-autumn", 0.30),       # 单棵 112k -> ~34k
    ("Tree_Cedrus-deodara_A_spring-summer-autumn", 0.35),       # 175k -> ~61k (x2)
    ("Ivy_Corner-out_B_spring-summer-autumn", 0.30),
    ("Ivy_Loose_C_spring-summer-autumn", 0.30),
    ("Ivy_Wire_B_spring-summer-autumn", 0.45),
    ("rock_moss_set_01_rock", 0.35),                            # 6 种石头 x~125
]


def _decimate_templates():
    changed = 0
    for ob in bpy.data.objects:
        if ob.type != 'MESH':
            continue
        for pref, ratio in DECIMATE_RULES:
            hit = ob.name == pref or (pref.endswith("_rock") and ob.name.startswith(pref))
            if not hit:
                continue
            m = ob.modifiers.new("3dbp_decimate", 'DECIMATE')
            m.decimate_type = 'COLLAPSE'
            m.ratio = ratio
            m.use_collapse_triangulate = True
            changed += 1
            log("decimate", ob.name, "ratio", ratio)
            break
    log("decimate templates", changed)


_decimate_templates()

# ---------------------------------------------------------------- GLB 导出
props = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
want = dict(
    filepath=out_glb,
    export_format='GLB',
    export_apply=True,
    export_yup=True,
    export_texcoords=True,
    export_normals=True,
    export_tangents=False,
    export_materials='EXPORT',
    export_image_format='AUTO',
    export_cameras=False,
    export_lights=False,
    export_animations=False,
    export_skins=False,
    export_morph=False,
    export_extras=False,
    use_visible=False,
    use_renderable=True,       # 只导参与渲染的
    use_active_collection=False,
    export_vertex_color='MATERIAL',
)
kwargs = {k: v for k, v in want.items() if k in props}
skipped = [k for k in want if k not in props]
log("gltf export skipped-args", skipped)
t1 = time.time()
bpy.ops.export_scene.gltf(**kwargs)
log("exported", out_glb, "%.1f MB" % (os.path.getsize(out_glb) / 1048576.0), "in %.0fs" % (time.time() - t1), "total %.0fs" % (time.time() - t0))
