extends SceneTree
## 草/花/叶 几何探针：确认「每丛草是不是独立 MeshInstance3D、本地原点是否在根部」，
## 决定风吹 shader 的遮挡（mask）用本地 Y 还是世界高度。
## 用法: godot --headless --path . --script res://_dev/grass_probe.gd

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var path := ProjectSettings.globalize_path("res://assets/medieval_cottage.glb")
	var err := doc.append_from_file(path, st)
	if err != OK:
		print("load err ", err)
		quit()
		return
	var root := doc.generate_scene(st) as Node3D
	print("loaded in ", Time.get_ticks_msec() - t0, " ms")

	var by_mat := {}
	var samples := {}
	var order: Array = []
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var mname := "-"
		var mat := mi.get_active_material(0)
		if mat != null:
			mname = mat.resource_name
		if not (mname.begins_with("bq_") or mname.begins_with("Base_Soil")):
			continue
		if not by_mat.has(mname):
			by_mat[mname] = 0
			samples[mname] = []
			order.append(mname)
		by_mat[mname] += 1
		if samples[mname].size() < 3:
			samples[mname].append(mi)

	var out: Array = []
	for k in order:
		out.append("== %s  x%d ==" % [k, by_mat[k]])
		for mi in samples[k]:
			var m := mi as MeshInstance3D
			var aabb := m.mesh.get_aabb()
			var ys := _vertex_y_range(m.mesh)
			var xf := _world_xf(m)
			out.append("  %-30s gp=(%.2f,%.2f,%.2f) scale=%.3f  aabbY %.2f..%.2f  vertsY %.2f..%.2f  surf=%d" % [
				String(m.name).substr(0, 30),
				xf.origin.x, xf.origin.y, xf.origin.z, xf.basis.get_scale().x,
				aabb.position.y, aabb.position.y + aabb.size.y,
				ys.x, ys.y, m.mesh.get_surface_count()])

	var out_path := ProjectSettings.globalize_path("res://").path_join("../capture/grass_probe.txt")
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		print("open fail ", out_path)
	else:
		f.store_string("\n".join(out))
		f.close()
		print("wrote ", out_path, "  lines=", out.size())
	quit()


func _world_xf(n: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t


func _vertex_y_range(mesh: Mesh) -> Vector2:
	var lo := 1e9
	var hi := -1e9
	for s in range(mesh.get_surface_count()):
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for v in verts:
			lo = minf(lo, v.y)
			hi = maxf(hi, v.y)
	if lo > hi:
		return Vector2.ZERO
	return Vector2(lo, hi)
