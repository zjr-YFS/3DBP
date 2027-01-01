extends Node
#
# 3DBP 中世纪小屋 · 画质优先的内存优化脚本
#
# 默认 quality / high：
#   - 100% 内部分辨率、4x MSAA + FXAA、SDFGI / SSR / SSIL / SSAO / 体积雾 / 泛光全开
#   - 完整 4 级级联、45m、全场景投射阴影
#   - SDFGI 的远景级联由 3 级收为 1 级，并把第一级覆盖范围从 6m 扩到 8m，
#     以保留小屋周围（约 24m）的间接光，只减少更远处的间接光计算。
# 可切换模式（环境变量 STAGE_OPT_QUALITY）：
#   quality / high : 上述画质优先（默认）
#   fsr2           : 保留全部效果和完整阴影，FSR 2.2 77% 超分、关 MSAA/FXAA
#   60fps          : 旧 60 帧模式（FSR1 45%、关重型后处理和静态场景投影）
#
# STAGE_OPT_MAX_FPS 可覆盖帧率上限；STAGE_OPT_SDFGI_CASCADES 可覆盖 quality/fsr2 的 SDFGI 级联数。

const DEFAULT_MAX_FPS := 60
const QUALITY_SDFGI_CASCADES := 1
const QUALITY_SDFGI_CASCADE0 := 8.0
const FSR2_SDFGI_CASCADES := 2
const FSR2_RENDER_SCALE := 0.77
const FAST_RENDER_SCALE := 0.45

var _mode := "quality"
var _max_fps := DEFAULT_MAX_FPS
var _sdfgi_cascades_override := -1
var _start_ms := 0
var _next_poll_ms := 0
var _applied_env_ids: Array = []
var _applied_light_ids: Array = []
var _scene_tuned := false
var _reported := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_start_ms = Time.get_ticks_msec()

	_mode = OS.get_environment("STAGE_OPT_QUALITY").to_lower()
	if _mode == "" or _mode == "high":
		_mode = "quality"
	if _mode != "quality" and _mode != "fsr2" and _mode != "60fps":
		_mode = "quality"

	var fps_override := OS.get_environment("STAGE_OPT_MAX_FPS")
	if fps_override != "":
		_max_fps = int(fps_override)
	Engine.max_fps = _max_fps
	_sdfgi_cascades_override = int(OS.get_environment("STAGE_OPT_SDFGI_CASCADES"))

	var vp := get_viewport()
	vp.use_taa = false
	if _mode == "quality":
		vp.msaa_3d = Viewport.MSAA_4X
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		vp.scaling_3d_scale = 1.0
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		print("[3dbp] quality mode: 100%% scale, MSAA 4x + FXAA, all post effects, full 4-split shadows, SDFGI cascade=1 (8m start); max_fps=%d" % _max_fps)
	elif _mode == "fsr2":
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		vp.scaling_3d_scale = FSR2_RENDER_SCALE
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		vp.fsr_sharpness = 0.2
		print("[3dbp] fsr2 mode: %.0f%% scale + FSR2.2, all post effects, full 4-split shadows; max_fps=%d" % [
			FSR2_RENDER_SCALE * 100.0, _max_fps
		])
	else:
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		vp.scaling_3d_scale = FAST_RENDER_SCALE
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		print("[3dbp] 60fps mode: %.0f%% FSR1, MSAA off, FXAA on, heavy post effects off, character-only single-split shadows; max_fps=%d" % [
			FAST_RENDER_SCALE * 100.0, _max_fps
		])


func _apply_environment() -> void:
	var full_fx := _mode != "60fps"
	var nodes := get_tree().root.find_children("*", "WorldEnvironment", true, false)
	for node in nodes:
		if node == null or not is_instance_valid(node) or _applied_env_ids.has(node.get_instance_id()):
			continue
		var env: Environment = node.environment
		if env == null:
			continue
		env.sdfgi_enabled = full_fx
		env.ssil_enabled = full_fx
		env.ssr_enabled = full_fx
		env.ssao_enabled = full_fx
		env.volumetric_fog_enabled = true
		env.glow_enabled = true
		if full_fx:
			var cascades := QUALITY_SDFGI_CASCADES if _mode == "quality" else FSR2_SDFGI_CASCADES
			if _sdfgi_cascades_override > 0:
				cascades = _sdfgi_cascades_override
			env.sdfgi_cascades = cascades
			env.sdfgi_cascade0_distance = QUALITY_SDFGI_CASCADE0
		_applied_env_ids.append(node.get_instance_id())

	var lights := get_tree().root.find_children("*", "DirectionalLight3D", true, false)
	for light in lights:
		if light == null or not is_instance_valid(light) or _applied_light_ids.has(light.get_instance_id()):
			continue
		light.shadow_enabled = true
		if full_fx:
			light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			light.directional_shadow_blend_splits = true
			light.directional_shadow_max_distance = 45.0
		else:
			light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			light.directional_shadow_blend_splits = false
			light.directional_shadow_max_distance = 30.0
		_applied_light_ids.append(light.get_instance_id())


func _try_tune_shadow_casters() -> void:
	if _scene_tuned or _mode != "60fps":
		return
	var stage := get_tree().root.get_node_or_null("Stage")
	if stage == null:
		return
	var meshes := stage.find_children("*", "MeshInstance3D", true, false)
	if meshes.size() < 100:
		return
	_scene_tuned = true
	var shadowless := 0
	for mi in meshes:
		var p: Node = mi
		var is_character := false
		while p != null:
			if str(p.name).begins_with("CHAR_"):
				is_character = true
				break
			p = p.get_parent()
		if not is_character:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			shadowless += 1
	print("[3dbp] 60fps mode: %d static meshes excluded from shadow casting" % shadowless)


func _process(_delta: float) -> void:
	var now_ms := Time.get_ticks_msec()
	if now_ms < _next_poll_ms:
		return
	_next_poll_ms = now_ms + 300
	_apply_environment()
	_try_tune_shadow_casters()
	if _reported:
		return
	if now_ms - _start_ms < 12000:
		return
	if not _applied_env_ids.is_empty() and (_scene_tuned or _mode != "60fps"):
		_reported = true
		var vp := get_viewport()
		var video_mb := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
		var texture_mb := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
		print("[3dbp] runtime mode=%s fps=%.1f msaa=%d scale=%.2f video=%.0fMB tex=%.0fMB" % [
			_mode, Engine.get_frames_per_second(), vp.msaa_3d, vp.scaling_3d_scale, video_mb, texture_mb
		])
		set_process(false)
