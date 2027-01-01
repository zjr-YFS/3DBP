extends SceneTree
## 找出「远景大地」到底是哪个节点/网格/材质（按世界 AABB 水平面积排序）。

func _init() -> void:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path("res://assets/medieval_cottage.glb"), st)
	if err != OK:
		print("load err ", err)
		quit()
		return
	var root := doc.generate_scene(st) as Node3D
	var rows: Array = []
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var ab: AABB = _world_xf(mi) * mi.mesh.get_aabb()
		var area: float = ab.size.x * ab.size.z
		if area < 800.0:
			continue
		var mats: Array = []
		for i in range(mini(mi.mesh.get_surface_count(), 3)):
			var mt := mi.get_active_material(i)
			if mt != null:
				mats.append(String(mt.resource_name))
		rows.append({
			"area": area,
			"node": String(mi.name),
			"mesh": String(mi.mesh.resource_name),
			"vis": mi.visible,
			"surfs": mi.mesh.get_surface_count(),
			"mats": mats,
		})
	rows.sort_custom(func(a, b): return a["area"] > b["area"])
	var out: Array = []
	for r in rows.slice(0, 10):
		out.append("area=%9.0f  node=%-22s mesh=%-22s vis=%s surfs=%d mats=%s" % [
			r["area"], r["node"], r["mesh"], str(r["vis"]), r["surfs"], str(r["mats"])])
	var path := ProjectSettings.globalize_path("res://").path_join("../capture/terrain_probe.txt")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(out))
	f.close()
	print("\n".join(out))
	quit()


func _world_xf(n: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t
