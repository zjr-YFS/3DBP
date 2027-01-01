extends SceneTree
func _init() -> void:
	var ca := CameraAttributesPractical.new()
	var out: Array = []
	for p in ca.get_property_list():
		var nm := String(p["name"])
		if nm.begins_with("dof_") or nm.begins_with("auto_exposure"):
			out.append("%-40s default=%s" % [nm, str(ca.get(nm))])
	var f := FileAccess.open(ProjectSettings.globalize_path("res://").path_join("../capture/camattr_probe.txt"), FileAccess.WRITE)
	f.store_string("\n".join(out)); f.close()
	print("wrote ", out.size())
	quit()
