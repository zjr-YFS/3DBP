extends SceneTree
## 环境/项目设置能力探针：确认 Godot 4.8 支持哪些画质开关（TAA / DOF / SSIL / SDFGI 参数名），
## 免得写进 project.godot 或 Environment 的键在运行时被静默忽略。

const KEYS := [
	"rendering/anti_aliasing/quality/use_taa",
	"rendering/anti_aliasing/quality/use_debanding",
	"rendering/anti_aliasing/quality/msaa_3d",
	"rendering/anti_aliasing/quality/screen_space_aa",
	"rendering/anti_aliasing/quality/taa_sharpness",
	"rendering/lights_and_shadows/directional_shadow/size",
	"rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality",
	"rendering/lights_and_shadows/positional_shadow/soft_shadow_filter_quality",
	"rendering/lights_and_shadows/positional_shadow/atlas_size",
	"rendering/scaling_3d/mode",
	"rendering/scaling_3d/scale",
	"rendering/environment/screen_space_aa",
	"rendering/environment/ssao/quality",
	"rendering/environment/ssil/quality",
	"rendering/environment/sdfgi/probe_ray_count",
]

func _init() -> void:
	var out: Array = []
	for k in KEYS:
		out.append("%-72s has=%s value=%s" % [k, str(ProjectSettings.has_setting(k)), str(ProjectSettings.get_setting(k, "<none>"))])

	var env := Environment.new()
	var props := env.get_property_list()
	for p in props:
		var nm := String(p["name"])
		if nm.begins_with("dof_") or nm.begins_with("ssao_") or nm.begins_with("ssil_") \
		or nm.begins_with("sdfgi_") or nm.begins_with("ssr_") or nm.begins_with("glow_"):
			out.append("ENV %-46s default=%s" % [nm, str(env.get(nm))])

	out.append("engine " + Engine.get_version_info().string)
	out.append("renderer " + str(RenderingServer.get_video_adapter_name()))

	var path := ProjectSettings.globalize_path("res://").path_join("../capture/env_probe.txt")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(out))
	f.close()
	print("wrote ", path, " lines=", out.size())
	quit()
