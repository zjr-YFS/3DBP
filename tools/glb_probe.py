"""GLB 几何探针：解析 node/mesh 层级 + 每个网格的世界 AABB，输出到 JSON。

用法: python glb_probe.py <file.glb> [out.json]
说明: 只读 accessor 的 min/max（POSITION），不做顶点级变换（假定网格节点无旋转/非均匀缩放时准确；
      有旋转的节点用 AABB 8 角点变换包围）。
"""
import json
import struct
import sys
import os

import numpy as np

fpath = sys.argv[1]
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(fpath), "_glb_probe.json")

with open(fpath, "rb") as f:
    data = f.read()
magic, ver, total = struct.unpack("<III", data[:12])
assert magic == 0x46546C67, "not GLB"
off = 12
js = None
bin_chunk = None
while off < total:
    clen, ctype = struct.unpack("<II", data[off:off + 8])
    off += 8
    chunk = data[off:off + clen]
    off += clen
    if ctype == 0x4E4F534A:
        js = json.loads(chunk.decode("utf-8"))
    elif ctype == 0x004E4942:
        bin_chunk = chunk

nodes = js.get("nodes", [])
meshes = js.get("meshes", [])
accs = js.get("accessors", [])


def quat_to_mat(q):
    x, y, z, w = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w), 0],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w), 0],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y), 0],
        [0, 0, 0, 1]], dtype=np.float64)


def local_mat(n):
    m = np.eye(4)
    if "matrix" in n:
        return np.array(n["matrix"], dtype=np.float64).reshape(4, 4).T
    if "rotation" in n:
        m = m @ quat_to_mat(n["rotation"])
    if "scale" in n:
        s = n["scale"]
        m = m @ np.diag([s[0], s[1], s[2], 1.0])
    if "translation" in n:
        t = np.eye(4)
        t[:3, 3] = n["translation"]
        m = t @ m
    return m


rows = []
scene = js.get("scenes", [{}])[js.get("scene", 0)]
roots = scene.get("nodes", [])


def walk(idx, parent, path):
    n = nodes[idx]
    world = parent @ local_mat(n)
    name = n.get("name", "node%d" % idx)
    if "mesh" in n:
        mesh = meshes[n["mesh"]]
        for pi, prim in enumerate(mesh.get("primitives", [])):
            a = prim.get("attributes", {}).get("POSITION")
            if a is None:
                continue
            acc = accs[a]
            mn = np.array(acc.get("min", [0, 0, 0]), dtype=np.float64)
            mx = np.array(acc.get("max", [0, 0, 0]), dtype=np.float64)
            corners = np.array([[x, y, z, 1.0] for x in (mn[0], mx[0]) for y in (mn[1], mx[1]) for z in (mn[2], mx[2])])
            wc = (world @ corners.T).T
            wmn = wc[:, :3].min(axis=0)
            wmx = wc[:, :3].max(axis=0)
            rows.append({
                "node": name, "node_index": idx, "mesh": mesh.get("name", "mesh%d" % n["mesh"]),
                "prim": pi, "parent_path": path,
                "min": [round(float(v), 3) for v in wmn],
                "max": [round(float(v), 3) for v in wmx],
                "size": [round(float(v), 3) for v in (wmx - wmn)],
            })
    for c in n.get("children", []):
        walk(c, world, path + "/" + name)


for r in roots:
    walk(r, np.eye(4), "")

meta = {
    "file": fpath,
    "node_count": len(nodes),
    "mesh_count": len(meshes),
    "prim_count": len(rows),
    "roots": [nodes[r].get("name", str(r)) for r in roots],
}
with open(out, "w", encoding="utf-8") as f:
    json.dump({"meta": meta, "prims": rows}, f, ensure_ascii=False, indent=1)
print("wrote", out, meta)
