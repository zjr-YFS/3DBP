"""build_live_scene.py —— 把任意 .blend 场景「降级烘」成 3dbp（WPF Media3D）能实时跑的资产。

为什么需要这一步：这份场景是给离线渲染用的——底板挂了 4 个粒子系统、树林又挂了 1 个，
依赖图里有 7901 个实例，全展开是 6360 万三角面。直接 export glTF 会得到 4.2GB 的 GLB
（每个实例被摊成一个独立 mesh）。引擎侧不可能吃，必须在这里做「实例 LOD」：

  1) 每个物体先把自己的修饰器烘进网格（SOLIDIFY/MIRROR/SUBSURF/DISPLACE/DECIMATE），
     粒度 = 物体本身，不会把实例摊开；
  2) 粒子/几何节点散布的实例按「模板先减面 → 按份数合并成一个网格」重建，
     每个来源只出一个物体，三角面预算写死在 BUDGET 表里；
  3) 再导出 GLB（此时已无修饰器，export_apply=False 不会再爆）。

用法：
  blender -b "<file.blend>" --python build_live_scene.py -- \
      --glb <repo>/3dbp/assets/build/live_scene.glb \
      --json <repo>/3dbp/assets/build/live_scene.json \
      --log <repo>/3dbp/capture/build_live_scene.log
     [--scatter-scale 1.0]   # 全局面数预算缩放，调试用
"""
import json
import math
import os
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import bpy  # noqa: E402
import bmesh  # noqa: E402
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


# 实例降级预算：模板目标面数 / 保留份数上限
# tris_each 越大 → 越像「大件」，保留份数越少、模板面数给得越多
def budget_for(tris_each):
    if tris_each > 20000:      # 树
        return {"keep": 8, "template": 4000}
    if tris_each > 5000:       # 石头
        return {"keep": 40, "template": 800}
    if tris_each > 1200:       # 草 / 花 / 杂草
        return {"keep": 500, "template": 180}
    return {"keep": 10 ** 9, "template": tris_each}   # 已经很轻，全留


def decimate_to(me, target_tris, log):
    """返回一个「减到 target_tris 左右」的新网格（不动物体数据）。"""
    try:
        me.calc_loop_triangles()
        tris = len(me.loop_triangles)
    except Exception:
        return me, 0
    if tris <= target_tris or tris == 0:
        return me, tris
    ratio = max(0.02, min(1.0, float(target_tris) / tris))
    ob = bpy.data.objects.new("__dec_tmp", me)
    bpy.context.scene.collection.objects.link(ob)
    mod = ob.modifiers.new("dec", 'DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.ratio = ratio
    dg = bpy.context.evaluated_depsgraph_get()
    out = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    bpy.data.objects.remove(ob, do_unlink=True)
    out.calc_loop_triangles()
    return out, len(out.loop_triangles)


def bake_object_modifiers(log):
    """把每个网格物体的修饰器烘进网格数据（粒子/几何节点的实例不会因此被展开）。"""
    dg = bpy.context.evaluated_depsgraph_get()
    done = failed = 0
    targets = [o for o in bpy.data.objects if o.type == 'MESH']
    baked = []
    for ob in targets:
        try:
            eob = ob.evaluated_get(dg)
            me = bpy.data.meshes.new_from_object(eob, preserve_all_data_layers=True, depsgraph=dg)
            baked.append((ob, me))
            done += 1
        except Exception as ex:
            failed += 1
            if failed <= 5:
                log("  bake skip %r: %s" % (ob.name, ex))
    for ob, me in baked:
        ob.modifiers.clear()
        ob.data = me
    log("baked modifiers: ok=%d failed=%d" % (done, failed))


def capture_instances(dg, log):
    """实例按来源分组。模板网格用 new_from_object 拷进主数据库（评价过的 data-block 不能直接建物体）。"""
    groups = {}
    for inst in dg.object_instances:
        if not inst.is_instance:
            continue
        ob = inst.object
        if ob is None or ob.type != 'MESH':
            continue
        name = ob.name
        g = groups.get(name)
        if g is None:
            try:
                me = bpy.data.meshes.new_from_object(ob, preserve_all_data_layers=True, depsgraph=dg)
            except Exception as ex:
                log("  instance template skip %r: %s" % (name, ex))
                continue
            g = {"me": me, "mats": []}
            groups[name] = g
        g["mats"].append(inst.matrix_world.copy())
    return groups


def build_scatter(groups, scale, log):
    """实例 → 每来源一个合并网格。"""
    coll = bpy.data.collections.get("散布物")
    if coll is None:
        coll = bpy.data.collections.new("散布物")
        bpy.context.scene.collection.children.link(coll)

    total_tris = 0
    made = 0
    for name, g in sorted(groups.items(), key=lambda kv: -len(kv[1]["mats"])):
        if name.startswith("TexturesCom_") or "NURBS" in name:
            # 背景天空/远山卡片是被粒子系统撒出去的，位置与缩放都不可控（围到几千单位外），
            # 真正该显示的那几张在「贴图远景」集合里已经有了
            log("  scatter skip (backdrop card / path): %s x%d" % (name, len(g["mats"])))
            continue
        mats = g["mats"]
        src = g["me"]
        try:
            src.calc_loop_triangles()
            tris_each = len(src.loop_triangles)
        except Exception:
            tris_each = 0
        if tris_each == 0 or not mats:
            continue
        b = budget_for(tris_each)
        tpl_target = max(24, int(b["template"] * scale))
        keep = len(mats) if b["keep"] >= len(mats) else max(1, int(b["keep"] * (0.5 + 0.5 * scale)))
        step = max(1, len(mats) // keep)
        chosen = mats[::step][:keep]

        tpl, tpl_tris = decimate_to(src, tpl_target, log)
        merged = merge_copies(tpl, chosen, "SCATTER_" + name)
        if merged is None:
            continue
        ob = bpy.data.objects.new("SCATTER_" + name, merged)
        coll.objects.link(ob)
        merged.calc_loop_triangles()
        n = len(merged.loop_triangles)
        total_tris += n
        made += 1
        log("  scatter %-46s src=%-7d x%-5d -> tpl=%-5d x%-5d = %s tris"
            % (name[:46], tris_each, len(mats), tpl_tris, len(chosen), format(n, ",")))
        if tpl is not src and tpl.users == 0:
            bpy.data.meshes.remove(tpl)
    log("scatter objects=%d tris=%s" % (made, format(total_tris, ",")))
    return total_tris


def merge_copies(template, matrices, name):
    """把同一网格的多份变换副本合成一个网格（保留 UV / 材质索引）。"""
    me = template
    if me is None or len(me.polygons) == 0:
        return None
    has_uv = me.uv_layers.active is not None
    uv_loop = me.uv_layers.active.data if has_uv else None

    verts = []
    faces = []
    face_mats = []
    uvs = []
    mat_slots = list(me.materials)

    for m in matrices:
        base = len(verts)
        for v in me.vertices:
            p = m @ v.co
            verts.append((p.x, p.y, p.z))
        for poly in me.polygons:
            faces.append(tuple(base + i for i in poly.vertices))
            face_mats.append(poly.material_index)
            if has_uv:
                for li in poly.loop_indices:
                    uvs.append((uv_loop[li].uv[0], uv_loop[li].uv[1]))

    out = bpy.data.meshes.new(name)
    out.from_pydata(verts, [], faces)
    out.validate(verbose=False)
    for mat in mat_slots:
        out.materials.append(mat)
    if has_uv and len(uvs) == len(out.loops):
        layer = out.uv_layers.new(name="UVMap")
        for i, uv in enumerate(uvs):
            layer.data[i].uv = uv
    for poly, mi in zip(out.polygons, face_mats):
        poly.material_index = mi
    out.update()
    return out


def guess_color(name):
    """材质贴图缺失时的兜底颜色（按名字猜，宁可难看也别一片白）。"""
    n = name.lower()
    rules = [
        ("purple-hyacinth", (0.52, 0.34, 0.72)),
        ("bellflower", (0.42, 0.44, 0.78)),
        ("daisy", (0.92, 0.90, 0.80)),
        ("crocus", (0.78, 0.66, 0.42)),
        ("flower", (0.74, 0.58, 0.35)),
        ("grass_frosted", (0.34, 0.40, 0.22)),
        ("grass", (0.28, 0.40, 0.16)),
        ("weed", (0.32, 0.42, 0.18)),
        ("leaf", (0.24, 0.36, 0.15)),
        ("bark", (0.24, 0.18, 0.12)),
        ("abies", (0.18, 0.26, 0.14)),
        ("cedrus", (0.20, 0.28, 0.15)),
        ("ivy", (0.22, 0.34, 0.14)),
        ("rock", (0.40, 0.40, 0.37)),
        ("soil", (0.26, 0.20, 0.14)),
        ("wood", (0.34, 0.24, 0.15)),
        ("glass", (0.62, 0.72, 0.78)),
        ("\u73bb\u7483", (0.62, 0.72, 0.78)),   # 玻璃
        ("mmd_tools_rigid", (0.18, 0.18, 0.18)),
    ]
    for key, col in rules:
        if key in n:
            return col
    return (0.52, 0.50, 0.47)


def rebuild_simple_material(m, col, roughness=0.88):
    """重建材质：有可用贴图就「贴图 → Principled」，没有就纯色。

    botaniq 那批材质的 Surface 接在丢失的 node group 上，导出器只能给白色；
    但节点树里往往还留着 Diffuse 贴图节点，直接接回 Base Color 就能保住树皮/叶片/石头。
    """
    nt = m.node_tree
    img = None
    best_px = -1
    for n in nt.nodes:
        if n.type != 'TEX_IMAGE' or n.image is None:
            continue
        try:
            w, h = n.image.size
        except Exception:
            continue
        if w * h > best_px:
            best_px = w * h
            img = n.image

    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = 0.0
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    if img is not None and best_px > 0:
        n = m.name.lower()
        cutout = any(k in n for k in ("leaf", "ivy", "grass", "weed", "flower"))
        if cutout and getattr(img, "channels", 3) == 4:
            # 叶片/花是「带 alpha 的卡片」：Media3D 没有 alpha test，贴图会变成一片碎白噪点。
            # 与其糊成噪点，不如给一个纯色（远看就是树冠剪影，和 Blender 里的观感更接近）。
            bsdf.inputs["Base Color"].default_value = (col[0], col[1], col[2], 1.0)
            return bsdf
        tex = nt.nodes.new('ShaderNodeTexImage')
        tex.image = img
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        try:
            if getattr(img, "channels", 3) == 4:
                nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
                if hasattr(m, "surface_render_method"):
                    m.surface_render_method = 'DITHERED'
                elif hasattr(m, "blend_method"):
                    m.blend_method = 'CLIP'
        except Exception:
            pass
        return bsdf

    bsdf.inputs["Base Color"].default_value = (col[0], col[1], col[2], 1.0)
    return bsdf


def fix_missing_materials(log):
    """贴图/节点组丢失的材质 → 按名字给一个纯色，避免草地花丛整片白。

    判据：Principled 的 Base Color 没接任何东西，且默认值接近白色。
    这类材质在 Blender 里靠的是 botaniq 的 node group（本机没装素材库），
    glTF 导出后只剩白色 BSDF；改成按名字猜的颜色，最多是不准，不会糊成一片。
    只改内存里的着色参数，不写回 .blend。
    """
    fixed = 0
    names = []
    for m in bpy.data.materials:
        try:
            if not m.use_nodes or m.node_tree is None:
                continue
            nodes = list(m.node_tree.nodes)
            bsdf = None
            for n in nodes:
                if n.type == 'BSDF_PRINCIPLED':
                    bsdf = n
                    break
            if bsdf is None:
                # botaniq 的材质根本没有 Principled，Surface 直接连到丢失的 node group，
                # glTF 导出器只能给白色 —— 直接重建。
                col = guess_color(m.name)
                rebuild_simple_material(m, col)
                fixed += 1
                names.append(m.name + "*")
                continue
            has_tex = any(n.type == 'TEX_IMAGE' and n.image is not None for n in nodes)
            bc = bsdf.inputs.get("Base Color")
            if bc is None:
                continue

            white = (not bc.is_linked) and min(bc.default_value[0], bc.default_value[1], bc.default_value[2]) >= 0.72
            # 链接还在、但整条链里没有任何可用的贴图节点 = 指向丢失的 node group（botaniq 素材库）
            dangling = bc.is_linked and not has_tex
            if not (white or dangling):
                continue

            col = guess_color(m.name)
            if has_tex:
                bc.default_value = (col[0], col[1], col[2], 1.0)
            else:
                # 直接重建一个最简材质：删掉指向丢失节点组的连线，导出器才认得
                rebuild_simple_material(m, col)
            fixed += 1
            names.append(m.name)
        except Exception as ex:
            log("  material fix skip %r: %s" % (m.name, ex))
    log("materials fixed (white/dangling BSDF -> palette color): %d %s" % (fixed, names[:16]))
    return fixed


def add_scene_camera(payload, log):
    """给引擎侧补一个「自动构图机位」：以主建筑集合的包围盒为准，斜 3/4 视角。

    作者那几台相机（人物/封面/移动人物）是给特写和动画用的，引擎里当默认视角不一定合适；
    这个机位保证一打开就能看到主体。
    """
    coll = bpy.data.collections.get("房子")
    objs = [o for o in (coll.all_objects if coll else bpy.data.objects) if o.type == 'MESH']
    if not objs:
        return
    mn = [1e18] * 3
    mx = [-1e18] * 3
    for o in objs:
        for c in o.bound_box:
            p = o.matrix_world @ __import__("mathutils").Vector(c)
            e = (p.x, p.z, -p.y)
            for i in range(3):
                mn[i] = min(mn[i], e[i])
                mx[i] = max(mx[i], e[i])
    center = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3))
    dist = max(size * 2.2, 9.0)
    pos = [center[0] + dist * 0.62, center[1] + dist * 0.34, center[2] + dist * 1.00]
    fwd = [center[i] - pos[i] for i in range(3)]
    n = math.sqrt(sum(v * v for v in fwd)) or 1.0
    fwd = [round(v / n, 6) for v in fwd]

    payload["cameras"].insert(0, {
        "name": "场景机位",
        "collections": ["auto"],
        "position": [round(v, 4) for v in pos],
        "quaternion": [1.0, 0.0, 0.0, 0.0],
        "scale": [1, 1, 1],
        "forward": fwd,
        "up": [0.0, 1.0, 0.0],
        "lens_mm": 35.0,
        "fov_x_deg": 55.0,
        "fov_y_deg": 38.0,
        "is_final": True,
    })
    log("auto camera: center=%s dist=%.1f pos=%s"
        % ([round(v, 2) for v in center], dist, [round(v, 2) for v in pos]))


SKIP_COLLECTIONS = {"雾气", "粒子雾气", "云"}


def drop_volume_fakes(log):
    """体积雾/云是给 Cycles 用的「大壳子」，Media3D 没有体积着色，只会糊成一片灰把场景挡住。"""
    doomed = []
    for ob in bpy.data.objects:
        try:
            cols = {c.name for c in ob.users_collection}
        except Exception:
            continue
        if cols & SKIP_COLLECTIONS:
            doomed.append(ob)
    for ob in doomed:
        bpy.data.objects.remove(ob, do_unlink=True)
    log("dropped volume/fog/cloud objects: %d" % len(doomed))
    return len(doomed)


def main():
    repo = os.path.abspath(os.path.join(HERE, ".."))
    glb = argval("--glb", os.path.join(repo, "assets", "build", "live_scene.glb"))
    out_json = argval("--json", os.path.join(repo, "assets", "build", "live_scene.json"))
    log_path = argval("--log", os.path.join(repo, "capture", "build_live_scene.log"))
    scale = float(argval("--scatter-scale", "1.0"))
    run_path = os.path.join(repo, "capture", "last_build.json")

    os.makedirs(os.path.dirname(glb), exist_ok=True)
    log = snap.Logger(log_path)
    t0 = time.time()
    status, error, payload = "ok", None, None

    try:
        log("build start file=%r scene=%r blender=%s scatter_scale=%.2f"
            % (bpy.data.filepath, bpy.context.scene.name, bpy.app.version_string, scale))

        dg = bpy.context.evaluated_depsgraph_get()
        groups = capture_instances(dg, log)
        log("captured instance sources=%d instances=%d"
            % (len(groups), sum(len(g["mats"]) for g in groups.values())))

        drop_volume_fakes(log)
        bake_object_modifiers(log)
        scatter_tris = build_scatter(groups, scale, log)
        fix_missing_materials(log)

        payload = snap.collect_payload(log=log)
        payload["scatter"] = {"sources": len(groups), "tris": scatter_tris, "scale": scale}
        payload["mode"] = "baked+scatter-lod"
        add_scene_camera(payload, log)
        snap.write_json(out_json, payload, log)
        snap.export_glb(glb, log, apply_modifiers=False)
    except Exception as ex:
        status = "error"
        error = "%s: %s\n%s" % (type(ex).__name__, ex, traceback.format_exc())
        log("ERROR " + error)

    run = {
        "status": status,
        "error": error,
        "mode": "baked+scatter-lod",
        "source_blend": bpy.data.filepath,
        "elapsed_s": round(time.time() - t0, 1),
        "glb": glb if os.path.exists(glb) else None,
        "glb_bytes": os.path.getsize(glb) if os.path.exists(glb) else 0,
        "json": out_json if os.path.exists(out_json) else None,
        "log": log_path,
        "stats": (payload or {}).get("stats"),
        "scatter": (payload or {}).get("scatter"),
    }
    os.makedirs(os.path.dirname(run_path), exist_ok=True)
    with open(run_path, "w", encoding="utf-8") as f:
        json.dump(run, f, ensure_ascii=False, indent=1)
    log("DONE status=%s" % status)
    log.close()


main()
