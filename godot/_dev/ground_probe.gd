extends SceneTree
## 地面高度探针：把 Base_Soil（草地/土壤）网格顶点投影成 0.5m 高度网格，
## 打印 5 个角色锚点处的地面高度，确认人物 y=0.15 是不是悬空。
## 用法: godot --headless --path . --script res://_dev/ground_probe.gd

const CELL := 0.5
const ANCHORS := {
	"s0": Vector2(-1.75, -2.05),
	"s1": Vector2(-0.40, -1.60),
	"s2": Vector2(0.95, -2.05),
	"s3": Vector2(2.30, -1.60),
	"hunter": Vector2(3.55, -2.15),
}

func _init() -> void:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path("res://assets/medieval_cottage.glb"), st)
	if err != OK:
		print("load err ", err)
		quit()
		return
	var root := doc.generate_scene(st) as Node3D

	var cells := {}
	var soil_meshes := 0
	var soil_verts := 0
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.mesh == null:
			continue
		var is_soil := false
		for s in range(m.mesh.get_surface_count()):
			var mat := m.get_active_material(s)
			if mat != null and String(mat.resource_name).begins_with("Base_Soil"):
				is_soil = true
				break
		if not is_soil:
			continue
		soil_meshes += 1
		for s in range(m.mesh.get_surface_count()):
			var arr := m.mesh.surface_get_arrays(s)
			var verts = arr[Mesh.ARRAY_VERTEX]
			if verts == null:
				continue
			for v in verts:
				var wp: Vector3 = _world_xf(m) * (v as Vector3)
				var k := Vector2i(floori(wp.x / CELL), floori(wp.z / CELL))
				if not cells.has(k) or float(cells[k]) < wp.y:
					cells[k] = wp.y
				soil_verts += 1
	print("soil meshes=%d verts=%d cells=%d" % [soil_meshes, soil_verts, cells.size()])

	var out: Array = []
	for k in ANCHORS.keys():
		var p: Vector2 = ANCHORS[k]
		var g := _sample(cells, p)
		out.append("%-7s xz=(%.2f,%.2f)  ground_y=%.3f   (角色现在站在 0.150 → 悬空 %.3f m)" % [
			k, p.x, p.y, g, 0.15 - g])
	# 场地范围内地面高度分布
	var lo := 1e9
	var hi := -1e9
	for k2 in cells.keys():
		var c: Vector2i = k2
		if c.x >= -12 and c.x <= 8 and c.y >= -12 and c.y <= 6:
			lo = minf(lo, float(cells[k2]))
			hi = maxf(hi, float(cells[k2]))
	out.append("场地内地面 y 范围 %.3f .. %.3f" % [lo, hi])

	var path := ProjectSettings.globalize_path("res://").path_join("../capture/ground_probe.txt")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(out))
	f.close()
	print("\n".join(out))
	print("wrote ", path)
	quit()


func _world_xf(n: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t


func _sample(cells: Dictionary, xz: Vector2) -> float:
	var cx := floori(xz.x / CELL)
	var cz := floori(xz.y / CELL)
	var best := -1e9
	var n := 0
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var k := Vector2i(cx + dx, cz + dz)
			if cells.has(k):
				best = maxf(best, float(cells[k]))
				n += 1
	if n == 0:
		return 0.0
	return best
