"""live_capture.py —— 在「正在运行的 Blender」里就地抓取实时场景（含未保存改动）。

为什么不用 `blender -b xxx.blend`：那个读的是磁盘上最后一次保存，窗口标题带 `*` 时
（有未保存改动）就和用户看到的不是同一个场景。本脚本靠 Python Console 注入到跑着的
实例里，直接读内存中的 bpy 数据。

注入方式（Blender 里 Shift+F4 打开 Console，粘贴一行）：
  exec(compile(open(r"<repo>/3dbp/blender/live_capture.py", encoding="utf-8").read(),
               "live_capture", "exec"))

产物（仓库内）：
  capture/live_<stamp>.blend        现场 .blend 副本（copy=True，不动原文件）
  assets/build/live_scene.glb       引擎用 GLB（Y-up / 无 Draco / 无动画）
  assets/build/live_scene.json      机位、灯光、分组、统计、色彩管理
  capture/live_capture_<stamp>.log  过程日志（外部轮询这个文件判断进度）
  capture/last_run.json             最近一次结果（成功/失败、产物、耗时）

只读：不保存原文件、不改场景数据（唯一的写操作是 `save_as_mainfile(copy=True)` 到别处）。
"""
import bpy
import json
import math
import os
import shutil
import sys
import time
import traceback

from mathutils import Matrix, Vector

# ------------------------------------------------------------------ 路径
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
CAP_DIR = os.path.join(REPO, "capture")
BUILD_DIR = os.path.join(REPO, "assets", "build")
os.makedirs(CAP_DIR, exist_ok=True)
os.makedirs(BUILD_DIR, exist_ok=True)

STAMP = time.strftime("%Y%m%d-%H%M%S")
LOG_PATH = os.path.join(CAP_DIR, "live_capture_%s.log" % STAMP)
GLB_PATH = os.path.join(BUILD_DIR, "live_scene.glb")
JSON_PATH = os.path.join(BUILD_DIR, "live_scene.json")
BLEND_COPY = os.path.join(CAP_DIR, "live_%s.blend" % STAMP)
RUN_PATH = os.path.join(CAP_DIR, "last_run.json")

T0 = time.time()
_log_fh = open(LOG_PATH, "w", encoding="utf-8")


def log(msg):
    line = "[%7.1fs] %s" % (time.time() - T0, msg)
    print(line)
    try:
        _log_fh.write(line + "\n")
        _log_fh.flush()
    except Exception:
        pass


# Blender(Z-up) -> glTF/引擎(Y-up)：(x, y, z) -> (x, z, -y)
S = Matrix(((1, 0, 0, 0),
            (0, 0, 1, 0),
            (0, -1, 0, 0),
            (0, 0, 0, 1)))
S_INV = S.inverted()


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


def shallowest_collection(ob):
    """物体所属最外层集合名（引擎侧当图层分组用）。"""
    best = None
    for c in ob.users_collection:
        depth = 0
        p = c.parent
        while p is not None:
            depth += 1
            p = p.parent
        key = (depth, c.name)
        if best is None or key < best:
            best = key
    return best[1] if best else "Scene Collection"


def tris_of(ob):
    if ob.type != 'MESH':
        return 0
    try:
        me = ob.data
        me.calc_loop_triangles()
        return len(me.loop_triangles)
    except Exception:
        return 0


def material_has_image(mat):
    if not mat or not mat.use_nodes or not mat.node_tree:
        return False
    for n in mat.node_tree.nodes:
        if n.type == 'TEX_IMAGE' and n.image is not None:
            return True
    return False


def main():
    sc = bpy.context.scene
    log("source_file=%r" % bpy.data.filepath)
    log("scene=%r blender=%s objects=%d" % (sc.name, bpy.app.version_string, len(bpy.data.objects)))

    objects = list(bpy.data.objects)
    meshes = [o for o in objects if o.type == 'MESH']
    total_tris = sum(tris_of(o) for o in meshes)
    log("meshes=%d tris=%s" % (len(meshes), format(total_tris, ",")))

    # ---------------------------------------------------------- 0) 现场副本
    blend_note = None
    try:
        bpy.ops.wm.save_as_mainfile(filepath=BLEND_COPY, copy=True, compress=True)
        blend_note = BLEND_COPY
        log("blend copy OK %.1f MB -> %s" % (os.path.getsize(BLEND_COPY) / 1e6, BLEND_COPY))
    except Exception as ex:
        blend_note = "FAILED: %s" % ex
        log("blend copy FAILED: %s" % ex)

    # ---------------------------------------------------------- 1) 机位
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
    log("cameras=%d" % len(cams))

    # ---------------------------------------------------------- 2) 灯光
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

    # ---------------------------------------------------------- 3) 分组 / 统计 / 包围盒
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
            e = [p.x, p.z, -p.y]  # 引擎坐标系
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
                    "blend_method": getattr(m, "surface_render_method", getattr(m, "blend_method", "")),
                }
            mat_report[m.name]["used"] += 1
    log("groups=%d materials=%d" % (len(group_tris), len(mat_report)))

    mats_no_tex = [k for k, v in mat_report.items() if not v["has_image"]]
    log("materials_without_image=%d/%d" % (len(mats_no_tex), len(mat_report)))

    world = sc.world
    world_color = None
    if world is not None:
        try:
            world_color = [round(c, 4) for c in world.color]
        except Exception:
            world_color = None

    view = sc.view_settings
    payload = {
        "source_blend": bpy.data.filepath,
        "blender_version": bpy.app.version_string,
        "captured_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "scene_name": sc.name,
        "live_dirty": bool(bpy.data.is_dirty),
        "blend_copy": blend_note,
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
            "materials_without_image": len(mats_no_tex),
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
    with open(JSON_PATH, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
    log("json OK %.1f KB -> %s" % (os.path.getsize(JSON_PATH) / 1e3, JSON_PATH))

    # ---------------------------------------------------------- 4) GLB 导出
    desired = dict(
        filepath=GLB_PATH,
        export_format='GLB',
        use_selection=False,
        use_visible=False,
        use_renderable=False,
        use_active_collection=False,
        export_apply=True,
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
        # WPF 侧只认未压缩的 float 顶点/索引，Draco 一定不能开
        export_draco_mesh_compression_enable=False,
        export_unused_images=False,
        export_keep_originals=False,
        export_hierarchy_flatten_objs=False,
    )
    props = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
    kwargs = {k: v for k, v in desired.items() if k in props}
    dropped = sorted(set(desired) - set(kwargs))
    log("gltf kwargs kept=%d dropped=%s" % (len(kwargs), dropped))
    log("exporting GLB ...")
    t = time.time()
    bpy.ops.export_scene.gltf(**kwargs)
    log("GLB OK %.1f MB in %.1fs -> %s" % (os.path.getsize(GLB_PATH) / 1e6, time.time() - t, GLB_PATH))

    return payload


status = "ok"
error = None
payload = None
try:
    payload = main()
except Exception as ex:
    status = "error"
    error = "%s: %s\n%s" % (type(ex).__name__, ex, traceback.format_exc())
    log("ERROR " + error)

run = {
    "status": status,
    "error": error,
    "started": time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(T0)),
    "elapsed_s": round(time.time() - T0, 1),
    "glb": GLB_PATH if os.path.exists(GLB_PATH) else None,
    "glb_bytes": os.path.getsize(GLB_PATH) if os.path.exists(GLB_PATH) else 0,
    "json": JSON_PATH if os.path.exists(JSON_PATH) else None,
    "blend_copy": BLEND_COPY if os.path.exists(BLEND_COPY) else None,
    "log": LOG_PATH,
    "stats": (payload or {}).get("stats"),
}
with open(RUN_PATH, "w", encoding="utf-8") as f:
    json.dump(run, f, ensure_ascii=False, indent=1)
log("DONE status=%s" % status)
try:
    _log_fh.close()
except Exception:
    pass
