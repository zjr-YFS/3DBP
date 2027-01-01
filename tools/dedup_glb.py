"""GLB 去重：Blender 导出实例化散布（502 棵树 × 同一模型）时每个实例都写了一份网格。
本工具把内容完全相同的 mesh 合并成一个（节点只改 mesh 索引），并压缩 accessors/bufferViews/BIN。
用法: python tools/dedup_glb.py <in.glb> <out.glb>
"""
import hashlib
import json
import struct
import sys

COMP = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
NCOMP = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT2': 4, 'MAT3': 9, 'MAT4': 16}


def read_glb(path):
    with open(path, 'rb') as f:
        data = f.read()
    magic, ver, total = struct.unpack_from('<III', data, 0)
    assert magic == 0x46546C67, 'not glb'
    pos = 12
    js = None
    bn = b''
    while pos < total:
        ln, typ = struct.unpack_from('<II', data, pos)
        chunk = data[pos + 8: pos + 8 + ln]
        pos += 8 + ln
        if typ == 0x4E4F534A:
            js = json.loads(chunk.decode('utf-8'))
        elif typ == 0x004E4942:
            bn = chunk
    return js, bn


def main(src, dst):
    j, bn = read_glb(src)
    acc = j.get('accessors', [])
    bvs = j.get('bufferViews', [])

    def acc_sig(ai):
        a = acc[ai]
        if 'bufferView' not in a:
            return ('nobv', a.get('componentType'), a.get('type'), a.get('count'))
        bv = bvs[a['bufferView']]
        off = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
        n = a['count'] * COMP[a['componentType']] * NCOMP[a['type']]
        h = hashlib.sha1(bn[off:off + n]).hexdigest()
        return (a['componentType'], a['type'], a['count'], bool(a.get('normalized', False)), h)

    def mesh_sig(m):
        parts = []
        for pr in m['primitives']:
            attrs = tuple(sorted((k, acc_sig(v)) for k, v in pr['attributes'].items()))
            idx = acc_sig(pr['indices']) if 'indices' in pr else None
            parts.append((pr.get('material'), pr.get('mode', 4), attrs, idx))
        return tuple(parts)

    meshes = j.get('meshes', [])
    sig_to_new = {}
    old_to_new = {}
    new_meshes = []
    for i, m in enumerate(meshes):
        sig = mesh_sig(m)
        if sig in sig_to_new:
            old_to_new[i] = sig_to_new[sig]
        else:
            old_to_new[i] = len(new_meshes)
            sig_to_new[sig] = len(new_meshes)
            new_meshes.append(m)

    remapped = 0
    for n in j.get('nodes', []):
        if 'mesh' in n:
            n['mesh'] = old_to_new[n['mesh']]
            remapped += 1

    # 收集保留的 accessor / bufferView
    used_acc = set()
    for m in new_meshes:
        for pr in m['primitives']:
            used_acc.update(pr['attributes'].values())
            if 'indices' in pr:
                used_acc.add(pr['indices'])
            for tgt in pr.get('targets', []):
                used_acc.update(tgt.values())
    old_accs = [i for i in sorted(used_acc)]
    acc_map = {old: new for new, old in enumerate(old_accs)}
    new_accs = []
    used_bv = set()
    for old in old_accs:
        a = dict(acc[old])
        if 'bufferView' in a:
            used_bv.add(a['bufferView'])
            a['bufferView'] = None  # 下面回填
        if 'sparse' in a:
            raise RuntimeError('sparse accessor not supported')
        new_accs.append(a)
    for img in j.get('images', []):
        if 'bufferView' in img:
            used_bv.add(img['bufferView'])

    # 重建 BIN
    new_bin = bytearray()
    bv_map = {}
    new_bvs = []
    for old in sorted(used_bv):
        bv = bvs[old]
        off = bv.get('byteOffset', 0)
        ln = bv['byteLength']
        while len(new_bin) % 4:
            new_bin.append(0)
        nb = dict(bv)
        nb['byteOffset'] = len(new_bin)
        new_bin += bn[off:off + ln]
        bv_map[old] = len(new_bvs)
        new_bvs.append(nb)

    for new, old in enumerate(old_accs):
        if 'bufferView' in acc[old]:
            new_accs[new]['bufferView'] = bv_map[acc[old]['bufferView']]
    for img in j.get('images', []):
        if 'bufferView' in img:
            img['bufferView'] = bv_map[img['bufferView']]

    for m in new_meshes:
        for pr in m['primitives']:
            pr['attributes'] = {k: acc_map[v] for k, v in pr['attributes'].items()}
            if 'indices' in pr:
                pr['indices'] = acc_map[pr['indices']]
            if 'targets' in pr:
                pr['targets'] = [{k: acc_map[v] for k, v in t.items()} for t in pr['targets']]

    j['meshes'] = new_meshes
    j['accessors'] = new_accs
    j['bufferViews'] = new_bvs
    j['buffers'] = [{'byteLength': len(new_bin)}]
    # 清理不再使用的字段
    for k in ('skins', 'animations'):
        if k in j and not j[k]:
            j.pop(k)

    while len(new_bin) % 4:
        new_bin.append(0)
    js_bytes = json.dumps(j, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    while len(js_bytes) % 4:
        js_bytes += b' '
    total = 12 + 8 + len(js_bytes) + 8 + len(new_bin)
    with open(dst, 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2, total))
        f.write(struct.pack('<II', len(js_bytes), 0x4E4F534A))
        f.write(js_bytes)
        f.write(struct.pack('<II', len(new_bin), 0x004E4942))
        f.write(new_bin)
    print(f"meshes {len(meshes)} -> {len(new_meshes)} (dedup {len(meshes) - len(new_meshes)}), nodes remapped {remapped}")
    print(f"accessors {len(acc)} -> {len(new_accs)}, bufferViews {len(bvs)} -> {len(new_bvs)}")
    print(f"size {len(open(src,'rb').read())/1048576:.1f} MB -> {total/1048576:.1f} MB")


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
