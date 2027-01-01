"""scene_snapshot.py —— Blender 场景 → 3dbp 引擎资产的公共部分。

被两个入口复用：
  live_capture.py   在「运行中的 Blender」Console 里执行（含未保存改动的实时场景）
  live_export_bg.py `blender -b <file.blend> --python ...` 后台导出（读磁盘上的存档）

只做只读采集 + 导出，不修改场景数据。
"""
import json
import math
import os
import time

import bpy
from mathutils import Matrix, Vector

# Blender(Z-up) -> glTF/引擎(Y-up)：(x, y, z) -> (x, z, -y)
S = Matrix(((1, 0, 0, 0),
            (0, 0, 1, 0),
            (0, -1, 0, 0),
            (0, 0, 0, 1)))
S_INV = S.inverted()


class Logger:
    def __init__(self, path):
        self.path = path
        self.t0 = time.time()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.fh = open(path, "w", encoding="utf-8")

    def __call__(self, msg):
        line = "[%7.1fs] %s" % (time.time() - self.t0, msg)
        print(line)
        try:
            self.fh.write(line + "\n")
            self.fh.flush()
        except Exception:
            pass

    def close(self):
        try:
            self.fh.close()
        except Exception:
            pass


def to_engine(ob):
    m = S @ ob.matrix_world @ S_INV
    loc, quat, scale = m.decompose()
    return {
        "position": [round(v, 5) for v in loc],
        "quaternion": [round(v, 6) for v in (quat.w, quat.x, quat.y, quat.z)],
        "scale": [round(v, 5) for v in scale],
    }


def to_engine_vec(v):
    return [round(v.x, 6), round(v.z, 6), round(-v.y, 6)]


_PARENT_MAP = None


def collection_parents():
    """collection 名 -> 父 collection 名。Blender 5.x 没有 Collection.parent，只能反查 children。"""
    global _PARENT_MAP
    if _PARENT_MAP is None:
        m = {}
        for c in bpy.data.collections:
            for ch in c.children:
                m[ch.name] = c.name
        _PARENT_MAP = m
    return _PARENT_MAP


def shallowest_collection(ob):
    """物体所属最外层集合名（引擎侧当图层分组用）。"""
    parents = collection_parents()
    best = None
    for c in ob.users_collection:
        depth, cur, seen = 0, c.name, set()
        while cur in parents and cur not in seen:
            seen.add(cur)
            depth += 1
            cur = parents[cur]
        key = (depth, c.name)
        if best is None or key < best:
            best = key
    return best[1] if best else "Scene Collection"


def tris_of(ob):
    if ob.type != 'MESH':
        return 0
    try:
        ob.data.calc_loop_triangles()
        return len(ob.data.loop_triangles)
    except Exception:
        return 0


def material_has_image(mat):
    if not mat or not mat.use_nodes or not mat.node_tree:
        return False
    for n in mat.node_tree.nodes:
        if n.type == 'TEX_IMAGE' and n.image is not None:
            return True
    return False


def collect_payload(scene=None, log=lambda m: None):
    sc = scene or bpy.context.scene
    log("source_file=%r scene=%r blender=%s" % (bpy.data.filepath, sc.name, bpy.app.version_string))

    objects = list(bpy.data.objects)
    meshes = [o for o in objects if o.type == 'MESH']
    total_tris = 0
    for o in meshes:
        total_tris += tris_of(o)
    log("objects=%d meshes=%d tris=%s" % (len(objects), len(meshes), format(total_tris, ",")))

    cams = []
    for ob in objects:
        if ob.type != 'CAMERA':
            continue
        cam = ob.data
        rot = ob.matrix_world.to_3x3()
        fwd = rot @ Vector((0, 0, -1))
        upv = rot @ Vector((0, 1, 0))
        cols = [c.name for c in ob.users_collection]
        cams.append({
            "name": ob.name,
            "collections": cols,
            **to_engine(ob),
            "forward": to_engine_vec(fwd),
            "up": to_engine_vec(upv),
            "lens_mm": round(cam.lens, 4),
            "sensor_width": round(cam.sensor_width, 4),
            "sensor_height": round(cam.sensor_height, 4),
            "clip_start": round(cam.clip_start, 3),
            "clip_end": round(cam.clip_end, 3),
            "fov_x_deg": round(math.degrees(cam.angle_x), 4),
            "fov_y_deg": round(math.degrees(cam.angle_y), 4),
            "is_final": ("FINAL" in ob.name.upper()) or any("final" in c.lower() for c in cols),
        })
    cams.sort(key=lambda c: (not c["is_final"], c["name"]))
    log("cameras=%d %s" % (len(cams), [c["name"] for c in cams][:12]))

    lights = []
    for ob in objects:
        if ob.type != 'LIGHT':
            continue
        L = ob.data
        lrot = ob.matrix_world.to_3x3()
        lfwd = lrot @ Vector((0, 0, -1))
        lup = lrot @ Vector((0, 1, 0))
        e = {
            "name": ob.name,
            "collections": [c.name for c in ob.users_collection],
            "light_type": L.type,
            **to_engine(ob),
            "forward": to_engine_vec(lfwd),
            "up": to_engine_vec(lup),
            "energy_w": round(L.energy, 3),
            "color": [round(c, 5) for c in L.color],
            "use_shadow": bool(L.use_shadow),
        }
        if L.type == 'SPOT':
            e["spot_size_deg"] = round(math.degrees(L.spot_size), 3)
            e["spot_blend"] = round(L.spot_blend, 4)
        if L.type in ('AREA', 'POINT'):
            e["soft_size_m"] = round(getattr(L, "shadow_soft_size", 0.0), 4)
        if L.type == 'AREA':
            e["area_size_m"] = round(getattr(L, "size", 0.0), 3)
            e["area_size_y_m"] = round(getattr(L, "size_y", 0.0), 3)
        lights.append(e)
    lights.sort(key=lambda x: -x["energy_w"])
    log("lights=%d types=%s" % (len(lights), sorted({l["light_type"] for l in lights})))

    groups = {}
    group_tris = {}
    bounds_min = [1e18] * 3
    bounds_max = [-1e18] * 3
    mat_report = {}
    for o in meshes:
        g = shallowest_collection(o)
        groups[o.name] = g
        group_tris[g] = group_tris.get(g, 0) + tris_of(o)

        mw = o.matrix_world
        for corner in o.bound_box:
            p = mw @ Vector(corner)
            e = [p.x, p.z, -p.y]
            for i in range(3):
                bounds_min[i] = min(bounds_min[i], e[i])
                bounds_max[i] = max(bounds_max[i], e[i])

        for slot in getattr(o, "material_slots", []):
            m = slot.material
            if m is None:
                continue
            if m.name not in mat_report:
                mat_report[m.name] = {
                    "used": 0,
                    "has_image": material_has_image(m),
                    "blend_method": str(getattr(m, "surface_render_method",
                                                getattr(m, "blend_method", ""))),
                }
            mat_report[m.name]["used"] += 1
    log("groups=%d materials=%d without_image=%d"
        % (len(group_tris), len(mat_report), len([1 for v in mat_report.values() if not v["has_image"]])))

    world = sc.world
    world_color = None
    if world is not None:
        try:
            world_color = [round(c, 4) for c in world.color]
        except Exception:
            world_color = None

    view = sc.view_settings
    return {
        "source_blend": bpy.data.filepath,
        "blender_version": bpy.app.version_string,
        "captured_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "scene_name": sc.name,
        "live_dirty": bool(bpy.data.is_dirty),
        "render": {
            "engine": sc.render.engine,
            "resolution": [sc.render.resolution_x, sc.render.resolution_y],
            "fps": sc.render.fps,
            "frame_range": [sc.frame_start, sc.frame_end],
            "frame_current": sc.frame_current,
            "view_transform": view.view_transform,
            "look": view.look,
            "exposure": round(view.exposure, 4),
            "gamma": round(view.gamma, 4),
        },
        "world_color": world_color,
        "stats": {
            "objects": len(objects),
            "meshes": len(meshes),
            "tris": total_tris,
            "materials": len(mat_report),
            "materials_without_image": len([1 for v in mat_report.values() if not v["has_image"]]),
            "cameras": len(cams),
            "lights": len(lights),
            "images": len([i for i in bpy.data.images if i.name not in ('Render Result', 'Viewer Node')]),
        },
        "bounds_engine": {"min": [round(v, 3) for v in bounds_min],
                          "max": [round(v, 3) for v in bounds_max]},
        "groups": groups,
        "group_tris": group_tris,
        "materials": mat_report,
        "cameras": cams,
        "lights": lights,
    }


def export_glb(path, log, apply_modifiers=True):
    """导出 GLB：Y-up、无 Draco（WPF 侧只认未压缩的 float 顶点）、不含动画/相机/灯光。

    apply_modifiers=False 用于「修饰器已经自己烘过」的路径：这时再让导出器 apply，
    粒子/几何节点的实例会被逐份摊成独立 mesh，文件体积会翻十倍（实测 4.2GB）。
    """
    desired = dict(
        filepath=path,
        export_format='GLB',
        use_selection=False,
        use_visible=False,
        use_renderable=False,
        use_active_collection=False,
        export_apply=apply_modifiers,
        export_texcoords=True,
        export_normals=True,
        export_tangents=False,
        export_materials='EXPORT',
        export_image_format='AUTO',
        export_image_quality=88,
        export_jpeg_quality=88,
        export_animations=False,
        export_skins=False,
        export_morph=False,
        export_cameras=False,
        export_lights=False,
        export_yup=True,
        export_extras=True,
        export_draco_mesh_compression_enable=False,
        export_unused_images=False,
        export_keep_originals=False,
        export_hierarchy_flatten_objs=False,
    )
    props = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
    kwargs = {k: v for k, v in desired.items() if k in props}
    log("gltf kwargs kept=%d dropped=%s" % (len(kwargs), sorted(set(desired) - set(kwargs))))
    log("exporting GLB -> %s" % path)
    t = time.time()
    bpy.ops.export_scene.gltf(**kwargs)
    log("GLB OK %.1f MB in %.1fs" % (os.path.getsize(path) / 1e6, time.time() - t))


def write_json(path, payload, log):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
    log("json OK %.1f KB -> %s" % (os.path.getsize(path) / 1e3, path))
