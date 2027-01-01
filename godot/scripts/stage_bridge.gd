extends Node3D
## 3DBP Stage —— RFS 电竞馆实时舞台（Godot 4.8 / Forward+）
##
## 功能总览：
##  - 载入 Blender 场馆（97 盏实时灯 + 体积雾 + 27 机位，原有能力保留）
##  - 用 4 间高精度 PBR 木屋替换低模 GEO-Audience-Hut*，舱内射灯实时摆动 + 交替闪烁
##  - 5 个选手工位：桌面摇头风扇 + 带实时 UI 屏幕的手机
##  - BP 选人后角色（4 求生 + 1 监管）从走道入场 → 和观众打招呼 → 走到椅子后拉椅 → 坐下 → 各自玩手机/调设备/聊天
##  - 自动导播 CamDirector：推拉、环绕、跟拍、摇臂、低机位细节；选人/事件即时给特写
##  - IPC 127.0.0.1:45700（JSON 行，兼容原有指令并扩展 director / shot / light_show / debug）

const CharActor := preload("res://scripts/char_actor.gd")
const DeskProps := preload("res://scripts/desk_props.gd")
const PhoneUI := preload("res://scripts/phone_ui.gd")
const CabinManager := preload("res://scripts/cabin_manager.gd")
const CamDirector := preload("res://scripts/camera_director.gd")
const CoachActor := preload("res://scripts/coach_actor.gd")
const VenueLights := preload("res://scripts/venue_lights.gd")
const ShowTour := preload("res://scripts/show_tour.gd")
const ModelFit := preload("res://scripts/model_fit.gd")

@export_group("资产")
## 场景档案：arena = RFS 电竞馆（旧，已备份）；cottage = 草地中世纪小房子（新）
@export var scene_profile := "arena"
@export var glb_path := "res://assets/rfs_stage_shell.glb"
@export var cameras_json := "res://assets/cameras.json"
@export var lights_json := "res://assets/lights.json"
@export var cottage_cameras_json := "res://assets/medieval_cameras.json"
@export var cottage_lights_json := "res://assets/medieval_lights.json"

@export_group("新场景：草地中世纪小房子（cottage）")
## Blender SUN 能量 → Godot 方向光强度的系数
@export var sun_gain := 0.62
@export var cottage_exposure := 1.0
## 色调映射：true = AGX（电影感，高光不切白）；false = LINEAR（与 .blend 直出对齐）
## 色调映射：aces（默认，电影感）/ agx（最平）/ linear（与 .blend 对齐）
@export var tonemap_mode_name := "aces"
## 曝光增益（配合色调映射；ACES 1.0 / AGX 1.25 / LINEAR 1.0）
@export var tonemap_exposure_gain := 0.62
## 天光（环境光）强度：调低让太阳成为主光，明暗关系才立得住
@export var cottage_ambient := 0.50
## 屏幕空间间接光 / 景深开关（性能与观感 A/B 用）
@export var cottage_ssil := true
@export var cottage_dof := true
@export var cottage_sdfgi := true
@export var cottage_vol_fog := 0.006
@export var cottage_mist_density := 0.010
## 草地/树叶实时风（顶点位移）：关掉就退回静态材质
@export var wind_enabled := true
@export var wind_strength := 1.0
@export var wind_speed := 1.0
@export var wind_direction := Vector3(0.86, 0.0, 0.51)
## 小屋镜头：只用中近景（不展示全景/全镜），选人时自动推成特写
@export var orbit_enabled := true
@export var orbit_target := Vector3(-2.05, 1.60, -4.20)
@export var cu_idle_shot_time := 7.0
@export var cu_closeup_time := 4.6
@export var cu_group_time := 6.0
## 人物目标身高（米）：按门前 0.60m 低石墙的腰线比例定，四求生 + 监管全员同高
@export var cottage_char_height := 1.46
## 监管者相对求生者的身高倍率（居中后略放大，气场足一点）
@export var hunter_height_scale := 1.11

@export_group("渲染标定（对齐 Blender）")
@export var light_gain := 0.012
@export var exposure := 0.45
@export var dynamic_prefixes: PackedStringArray = ["LGT_Mover_", "RF_BeamIn", "LGT_Strobe", "LGT_Blind"]
@export var load_all_lights := true
@export var volumetric_fog_density := 0.006

@export_group("机位")
@export var default_camera := "CAM_FinalWide"
@export var blend_seconds := 1.2
@export var auto_director := true

@export_group("IPC")
@export var ipc_enable := true
@export var ipc_port := 45700

@export_group("新版宿主 NeoBPSys.AwAUI")
## 新宿主不再加载 WPF 插件，但自带 Web Renderer（前台管理 → Web 推流）。
## 打开它，舞台直连 ws://127.0.0.1:<port>/ws 拿选人，不再需要 Python 桥。
@export var neobp_enable := true
@export var neobp_port := 19527
## 左上角状态条：连接状态 / 选人 / 每个槽位模型加载结果（排查用，直播时 --hud off 关掉）
@export var hud_enabled := true

@export_group("BP 人物（馆内）")
@export var character_model_root := ""
@export var survivor_height := 1.72
@export var hunter_height := 1.78
## 全员默认待机：true=所有角色站桩循环播放模型自带默认待机动作（不进场/不拉椅/不入座/不玩手机）
@export var actor_idle_only := true

const GROUND_Y := 1.08
const STAGE_CENTER := Vector3(0.0, 2.05, 0.0)
const DEMO_HUNTER := "厂长"
const DEMO_SURVIVORS := ["园丁", "医生", "律师", "慈善家"]

## 5 个工位：椅子初始位置/朝向取自原场景 GLB；greet 是面向观众打招呼的位置
const STATION_DEFS := [
	{
		"slot": 0, "role": "survivor", "style": "garden", "chair": "CHR_Esports_01",
		"idle_pos": Vector3(-2.30, 1.08, 2.10), "idle_yaw": 0.0,
		"seat_pos": Vector3(-3.2269, 1.08, 3.6571), "seat_yaw": 0.0,
		"desk_edge": 0.4429, "stand_lat": 0.26,
		"greet": Vector3(-0.95, 1.08, 4.56),
		"entry": [Vector3(5.05, 1.08, 2.42), Vector3(4.05, 1.08, 3.10), Vector3(2.55, 1.08, 3.92)],
		"approach": [Vector3(-1.75, 1.08, 2.10)],
		"wait": Vector3(-1.75, 1.08, 2.10),
		"pull_off": Vector2(0.55, -0.835),
	},
	{
		"slot": 1, "role": "survivor", "style": "doctor", "chair": "CHR_Esports_02",
		"idle_pos": Vector3(-1.15, 1.08, 1.55), "idle_yaw": 0.0,
		"seat_pos": Vector3(-2.4481, 1.08, 3.9722), "seat_yaw": -0.2442,
		"desk_edge": 0.1317, "stand_lat": 0.0,
		"greet": Vector3(-0.18, 1.08, 4.44),
		"entry": [Vector3(5.05, 1.08, 2.56), Vector3(3.92, 1.08, 3.26), Vector3(2.20, 1.08, 4.04)],
		"approach": [Vector3(0.45, 1.08, 3.05)],
		"wait": Vector3(0.45, 1.08, 3.05),
		"pull_off": Vector2(0.35, -0.94),
	},
	{
		"slot": 2, "role": "survivor", "style": "lawyer", "chair": "CHR_Esports_03",
		"idle_pos": Vector3(0.05, 1.08, 2.05), "idle_yaw": 0.0,
		"seat_pos": Vector3(-3.7403, 1.08, 3.1266), "seat_yaw": -1.6760,
		"desk_edge": 0.4017, "stand_lat": 0.3,
		"greet": Vector3(0.58, 1.08, 4.34),
		"entry": [Vector3(5.05, 1.08, 2.70), Vector3(3.80, 1.08, 3.42), Vector3(1.85, 1.08, 4.12)],
		"approach": [Vector3(-0.75, 1.08, 2.35)],
		"wait": Vector3(-0.75, 1.08, 2.35),
		"pull_off": Vector2(0.95, -0.31),
	},
	{
		"slot": 3, "role": "survivor", "style": "philanthropist", "chair": "CHR_Esports_04",
		"idle_pos": Vector3(1.25, 1.08, 1.55), "idle_yaw": 0.0,
		"seat_pos": Vector3(-3.8497, 1.08, 2.3428), "seat_yaw": -1.4490,
		"desk_edge": 0.2924, "stand_lat": 0.0,
		"greet": Vector3(1.34, 1.08, 4.25),
		"entry": [Vector3(5.05, 1.08, 2.84), Vector3(3.70, 1.08, 3.55), Vector3(2.25, 1.08, 4.05)],
		"approach": [Vector3(0.75, 1.08, 1.15)],
		"wait": Vector3(0.75, 1.08, 1.15),
		"pull_off": Vector2(0.90, -0.44),
	},
	{
		"slot": 4, "role": "hunter", "style": "hunter", "chair": "CHR_Esports_05",
		"idle_pos": Vector3(3.05, 1.08, 1.25), "idle_yaw": 0.0,
		"seat_pos": Vector3(3.9296, 1.08, -3.8253), "seat_yaw": 2.3562,
		"desk_edge": 0.5515, "stand_lat": 0.0,
		"greet": Vector3(3.05, 1.08, 1.95),
		"entry": [Vector3(5.05, 1.08, -1.70), Vector3(4.35, 1.08, -0.20), Vector3(3.82, 1.08, 1.05)],
		"approach": [Vector3(2.72, 1.08, 0.55), Vector3(2.90, 1.08, -1.62)],
		"wait": Vector3(2.90, 1.08, -1.62),
		"pull_off": Vector2(-0.7071, 0.7071),
	},
]

var _cam: Camera3D
var _presets: Dictionary = {}
var _env: Environment
var _tween: Tween
var _server: TCPServer
var _peers: Array[StreamPeerTCP] = []
var _tint := Color(1, 1, 1)
var _stage_root: Node3D
var _cabins: Node3D
var _director
var _venue
var _screens
var _crowd: Node3D
var _actors_root: Node3D
var _props_root: Node3D
var _coaches_root: Node3D
var _stations: Array = []
var _picks_sig := ""
var _actors: Array = []
var _coaches: Array = []
var _desired_hunter := ""
var _desired_survivors: Array = ["", "", "", ""]
var _slot_actors: Array = [null, null, null, null, null]
## 每个工位「已确认不可用」的模型名：模型库没有该角色（如尚未收录的「心兽」）/ 解析失败时记住，
## 同一角色不再重复尝试，避免“生成→失败→再生成”的无限重试把主线程/内存拖死（选「心兽」卡死机）
var _slot_fail: Array = ["", "", "", "", ""]
## 当前正在加载期间又有新选人/重置：加载完当前角色后立刻按最新期望再同步一轮
var _sync_pending := false
## 选人代数：每次选人/重置自增；旧的 async 加载结果回来时代数不一致就丢弃（防止旧角色“复活”）
var _roster_gen := 0
## 拉椅区互斥：同一时刻只让一名选手在椅区拉椅/落座，其余在等待位排队（避免 4 人挤在 1m 内互相穿模、也方便导播逐个给镜头）
var _chair_zone_survivors: Dictionary = {"busy": null, "queue": []}
var _chair_zone_hunter: Dictionary = {"busy": null, "queue": []}
var _sync_busy := false
var _sim_t := 0.0
var _debug_shot_enabled := false

# CLI 调试参数
var _cli_auto_picks := false
var _cli_force_shot := ""
var _cli_force_at := 8.0
var _force_applied := false
var _cli_no_coaches := false
var _cli_eye := ""
var _cli_look := ""
var _cli_fov := 36.0
var _cli_light_show := true
var _cli_tour_dir := ""
var _cli_quit_sim := 0.0
var _cur_exposure := -1.0
var _expo_scale := 1.0
var _cut_t := 0.0
var _sun: DirectionalLight3D
var _cottage_chars_root: Node3D
var _cottage_chars: Dictionary = {}
var _cottage_names: Dictionary = {}
## 每个槽位的加载结果（给 HUD 显示 园丁✓ / 医生✗）
var _char_status: Dictionary = {}
var _cottage_picks_sig := ""
# —— 小屋镜头状态机（idle=只拍屋子 / closeup=选人特写 / group=全员中景）——
var _cu_mode := "idle"
var _cu_t := 0.0
var _cu_shot: Dictionary = {}
var _cu_queue: Array = []
var _cu_idle_idx := 0
var _cu_rot := 0
var _cu_pos := Vector3.ZERO
var _cu_look := Vector3.ZERO
var _cu_prev_names: Dictionary = {}
var _cu_force := ""


func _ready() -> void:
	randomize()
	_apply_overrides()
	if _cli_force_at > 0.0:
		pass
	_load_stage()
	await get_tree().process_frame
	if scene_profile == "cottage":
		_run_cottage()
		return
	_setup_environment()
	_build_screens()
	_fix_desk_materials()
	if not _cli_no_cabins():
		_build_cabins()
	_build_audience()
	_build_stations_and_props()
	_load_cameras()
	_load_lights()
	_actors_root = Node3D.new()
	_actors_root.name = "BpActors"
	add_child(_actors_root)
	_coaches_root = Node3D.new()
	_coaches_root.name = "Coaches"
	add_child(_coaches_root)
	_setup_director()
	_build_coaches()
	if ipc_enable:
		_start_ipc()
	if _cli_eye != "":
		auto_director = false
		_director.enabled = false
		var eye := _parse_vec3(_cli_eye, Vector3(0, 4, 10))
		var look := _parse_vec3(_cli_look, Vector3(0, 2, 4))
		# 12-29 镜头整体调整：沿视线拉远至 1.667 倍（画面内容 60%）+ 相机与注视点同步下移 30% 高度
		var __zd: Vector3 = (eye) - (look)
		var __zdy: float = (eye).y * 0.3
		var __zshift: Vector3 = Vector3(0.0, __zdy, 0.0)
		var __zpos: Vector3 = (look) + __zd * 1.66666667 - __zshift
		var __zlook: Vector3 = (look) - __zshift
		_cam.global_position = __zpos
		_cam.look_at(__zlook, Vector3.UP)
		_cam.fov = _cli_fov
		print("[stage] debug camera eye=%s look=%s fov=%.1f" % [str(eye), str(look), _cli_fov])
	elif auto_director:
		_director.start()
	else:
		goto_camera(default_camera, true)
	print("[stage] ready %dx%d presets=%d director=%s cabins=%s" % [
		DisplayServer.window_get_size().x, DisplayServer.window_get_size().y, _presets.size(),
		str(auto_director), str(_cabins != null)])
	if _cli_auto_picks:
		call_deferred("_apply_picks", {"hunter": DEMO_HUNTER, "survivors": DEMO_SURVIVORS})
	_maybe_shot()
	if _cli_tour_dir != "":
		if not _cli_auto_picks:
			call_deferred("_apply_picks", {"hunter": DEMO_HUNTER, "survivors": DEMO_SURVIVORS})
		auto_director = false
		if _director:
			_director.set_enabled(false)
		var tour := ShowTour.new()
		tour.name = "ShowTour"
		add_child(tour)
		tour.start(self, _cli_tour_dir)


## 新场景（草地中世纪小房子）的独立启动路径：只做 环境 + 太阳光 + 机位 + IPC + 截图，
## 不加载任何电竞馆专用的灯光秀/木屋/选手/导播模块。
## Blender 里「纯透明 BSDF / 体积」的雾气与天空卡片，glTF 导出后会变成不透明灰板挡住房子：
## 材质=Transparent BSDF -> 平面.004/005/006/007；材质.016=Principled Volume -> 雾气。渲染色里它们本来就不可见，这里直接隐藏。
## 源场景的远景是两张贴图「纸板山」+ 若干天空卡片：天空卡片已经在 平面.004~007 里一起隐藏，
## 纸板山（TexturesCom_LandscapeMountains*）在真实光照下就是一个大平面，特别假 —— 一起隐藏，
## 改用下面 _build_far_ridge() 生成的程序化远山轮廓。
const COTTAGE_HIDE_CARDS := ["平面.004", "平面.005", "平面.006", "平面.007", "雾气", "球体", "TexturesCom_LandscapeMountains"]


func _hide_cottage_cards() -> void:
	if _stage_root == null:
		return
	var hidden := 0
	var cands: Array = []
	for node in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var nm := String(node.name)
		if nm.contains("平面") or nm.contains("雾") or nm.contains("球体"):
			cands.append(nm)
		for pref in COTTAGE_HIDE_CARDS:
			if nm == pref or nm.begins_with(pref + ".") or nm.begins_with(pref + "_") or nm.begins_with(pref + "00") or nm.begins_with(pref.replace(".", "_")):
				(node as MeshInstance3D).visible = false
				hidden += 1
				break
	print("[stage] cottage 隐藏透明雾气/天空卡片 %d 个  候选=%s" % [hidden, str(cands)])


func _run_cottage() -> void:
	_hide_cottage_cards()
	_beautify_cottage_materials()
	_fix_cottage_terrain()
	_setup_cottage_world()
	_setup_cottage_mist()
	_build_far_ridge()
	_build_clouds()
	_build_cottage_tv()
	_apply_cottage_lights()
	_build_ground_cells()
	_load_cameras()
	_neobp_start()
	_build_hud()
	if ipc_enable:
		_start_ipc()
	if _cli_eye != "":
		auto_director = false
		var eye := _parse_vec3(_cli_eye, Vector3(0, 4, 10))
		var look := _parse_vec3(_cli_look, Vector3(0, 2, 4))
		# 12-29 镜头整体调整：沿视线拉远至 1.667 倍（画面内容 60%）+ 相机与注视点同步下移 30% 高度
		var __zd: Vector3 = (eye) - (look)
		var __zdy: float = (eye).y * 0.3
		var __zshift: Vector3 = Vector3(0.0, __zdy, 0.0)
		var __zpos: Vector3 = (look) + __zd * 1.66666667 - __zshift
		var __zlook: Vector3 = (look) - __zshift
		_cam.global_position = __zpos
		_cam.look_at(__zlook, Vector3.UP)
		_cam.fov = _cli_fov
		print("[stage] debug camera eye=%s look=%s fov=%.1f" % [str(eye), str(look), _cli_fov])
	else:
		goto_camera(default_camera, true)
	print("[stage] ready %dx%d profile=cottage presets=%d orbit=%s" % [
		DisplayServer.window_get_size().x, DisplayServer.window_get_size().y, _presets.size(),
		str(auto_director and orbit_enabled)])
	if _cli_auto_picks:
		call_deferred("_cottage_apply_picks", {"hunter": DEMO_HUNTER, "survivors": DEMO_SURVIVORS})
	_maybe_shot()


## 源 .blend 里 botaniq 植被材质全部缺贴图（库路径 C:/Users/Administrator/... 不存在）→ 导出成纯白。
## 这里按材质名整套换成程序化 PBR 材质：真实叶绿/树皮/花色 + 噪声色差 + 背光透射，让草地/树林不再是"雪景"。
const COTTAGE_FOLIAGE_COLORS := {
	"bq_Leaf_Abies-concolor": Color(0.075, 0.185, 0.080),
	"bq_Leaf_Cedrus-deodara": Color(0.110, 0.250, 0.100),
	"bq_Leaf_Ivy-assets": Color(0.130, 0.280, 0.100),
	"bq_Leaf_Autumn": Color(0.420, 0.300, 0.100),
	"bq_Leaf_Crocus-hybridus": Color(0.190, 0.340, 0.110),
	"bq_Leaf_Thymus-serpyllum": Color(0.210, 0.350, 0.115),
	"bq_Bark_Abies-concolor": Color(0.200, 0.140, 0.100),
	"bq_Bark_Cedrus-deodara": Color(0.220, 0.160, 0.110),
	"bq_Bark_Ivy-assets": Color(0.190, 0.145, 0.100),
	"bq_Grass": Color(0.190, 0.350, 0.105),
	"bq_Grass_Frosted": Color(0.390, 0.420, 0.230),
	"bq_Weed": Color(0.230, 0.330, 0.125),
	"bq_Weed_White_Dead_Nettle": Color(0.250, 0.330, 0.145),
	"bq_Flower_Bellflower": Color(0.450, 0.420, 0.780),
	"bq_Flower_Crocus-hybridus": Color(0.660, 0.550, 0.800),
	"bq_Flower_Daisy": Color(0.860, 0.860, 0.800),
	"bq_Flower_Purple-hyacinth": Color(0.500, 0.380, 0.740),
	"bq_Flower_Thymus-serpyllum": Color(0.640, 0.380, 0.520),
	"bq_Flower_Atlas": Color(0.800, 0.720, 0.620),
	"bq_Basic_Metal-rusted": Color(0.240, 0.140, 0.080),
	"Base_Soil-rough": Color(0.200, 0.165, 0.115),
	"Base_Soil-dry": Color(0.235, 0.185, 0.125),
}

var _cottage_mat_cache: Dictionary = {}
var _wind_mats: Array = []
const WIND_FOLIAGE_SHADER := preload("res://shaders/wind_foliage.gdshader")


## 每种植被的「本地叶尖高度 / 世界摆幅 / 抖动 / 边缘光 / 自发光」。
## 实测（capture/grass_probe.txt）：草 bq_Grass 网格本地 Y 0→0.21（原点在根部），
## 芦苇/白荨麻 0.26、花 0.17~0.19、树冠 11~12.7、常春藤 2.4、落叶卡片 0.04。
## 返回空字典 = 不参与风（树皮、土壤、铁器保持静止，免得整棵树连根摇）。
func _wind_params(mname: String) -> Dictionary:
	if mname.begins_with("bq_Bark") or mname.begins_with("Base_Soil") or mname == "bq_Basic_Metal-rusted":
		return {}
	if mname == "bq_Grass":
		return {"tip": 0.22, "sway": 0.115, "flutter": 0.024, "rim": 0.09, "emit": 0.0}
	if mname.begins_with("bq_Grass_Frosted"):
		return {"tip": 0.11, "sway": 0.070, "flutter": 0.016, "rim": 0.09, "emit": 0.0}
	if mname.begins_with("bq_Weed_White"):
		return {"tip": 0.27, "sway": 0.100, "flutter": 0.021, "rim": 0.09, "emit": 0.0}
	if mname.begins_with("bq_Weed"):
		return {"tip": 0.26, "sway": 0.094, "flutter": 0.019, "rim": 0.09, "emit": 0.0}
	if mname.begins_with("bq_Flower"):
		return {"tip": 0.19, "sway": 0.055, "flutter": 0.014, "rim": 0.12, "emit": 0.05}
	if mname.begins_with("bq_Leaf_Crocus") or mname.begins_with("bq_Leaf_Thymus"):
		return {"tip": 0.16, "sway": 0.058, "flutter": 0.014, "rim": 0.09, "emit": 0.0}
	if mname.begins_with("bq_Leaf_Ivy"):
		return {"tip": 2.40, "sway": 0.045, "flutter": 0.010, "rim": 0.07, "emit": 0.0}
	if mname.begins_with("bq_Leaf_Autumn"):
		return {"tip": 0.09, "sway": 0.020, "flutter": 0.006, "rim": 0.06, "emit": 0.0}
	if mname.begins_with("bq_Leaf"):
		return {"tip": 9.0, "sway": 0.110, "flutter": 0.014, "rim": 0.06, "emit": 0.0}
	return {}


func _make_wind_material(mname: String, noise_tex: NoiseTexture2D) -> ShaderMaterial:
	var col: Color = COTTAGE_FOLIAGE_COLORS.get(mname, Color(0.21, 0.34, 0.13))
	var p := _wind_params(mname)
	var m := ShaderMaterial.new()
	m.resource_name = mname + "_wind3dbp"
	m.shader = WIND_FOLIAGE_SHADER
	m.set_shader_parameter("albedo", col)
	m.set_shader_parameter("detail_noise", noise_tex)
	m.set_shader_parameter("noise_scale", 0.55)
	m.set_shader_parameter("detail_strength", 0.16)
	m.set_shader_parameter("tip_height", float(p.get("tip", 0.2)))
	m.set_shader_parameter("sway_meters", float(p.get("sway", 0.08)) * wind_strength)
	m.set_shader_parameter("flutter_meters", float(p.get("flutter", 0.015)) * wind_strength)
	m.set_shader_parameter("rim_amount", float(p.get("rim", 0.2)))
	m.set_shader_parameter("emit_amount", float(p.get("emit", 0.0)))
	m.set_shader_parameter("wind_speed", wind_speed)
	m.set_shader_parameter("wind_dir", wind_direction.normalized())
	_wind_mats.append(m)
	return m


## 改风参数（IPC / 命令行）：只更新已建好的材质，不重建模型
func apply_wind(strength: float, speed: float, dir: Vector3) -> void:
	wind_strength = clampf(strength, 0.0, 4.0)
	wind_speed = clampf(speed, 0.0, 4.0)
	if dir.length() > 0.001:
		wind_direction = dir.normalized()
	for m in _wind_mats:
		if not (m is ShaderMaterial):
			continue
		var sm := m as ShaderMaterial
		# 用原名反查摆幅，保证「强度」是乘法缩放
		var base_sway := _wind_params(String(sm.resource_name).replace("_wind3dbp", ""))
		sm.set_shader_parameter("sway_meters", float(base_sway.get("sway", 0.08)) * wind_strength)
		sm.set_shader_parameter("flutter_meters", float(base_sway.get("flutter", 0.015)) * wind_strength)
		sm.set_shader_parameter("wind_speed", wind_speed)
		sm.set_shader_parameter("wind_dir", wind_direction)
	print("[stage] wind strength=%.2f speed=%.2f dir=%s mats=%d" % [wind_strength, wind_speed, str(wind_direction), _wind_mats.size()])


func _beautify_cottage_materials() -> void:
	if _stage_root == null:
		return
	var noise_tex := NoiseTexture2D.new()
	noise_tex.width = 256
	noise_tex.height = 256
	noise_tex.seamless = true
	noise_tex.as_normal_map = false
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.028
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = 4
	noise_tex.noise = fn
	var coarse := NoiseTexture2D.new()
	coarse.width = 256
	coarse.height = 256
	coarse.seamless = true
	var fn2 := FastNoiseLite.new()
	fn2.noise_type = FastNoiseLite.TYPE_SIMPLEX
	fn2.frequency = 0.012
	fn2.fractal_octaves = 2
	coarse.noise = fn2
	var replaced := 0
	var made := 0
	var wind_made := 0
	for mi in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		for i in range(mesh_inst.mesh.get_surface_count()):
			var mat := mesh_inst.get_active_material(i)
			if mat == null:
				continue
			var mname := mat.resource_name
			if not (mname.begins_with("bq_") or mname.begins_with("Base_Soil")):
				continue
			if not _cottage_mat_cache.has(mname):
				# 草/花/树叶 → 会随风摆的 ShaderMaterial；树皮/土壤/铁器 → 静态 StandardMaterial3D
				if wind_enabled and not _wind_params(mname).is_empty():
					_cottage_mat_cache[mname] = _make_wind_material(mname, noise_tex)
					wind_made += 1
				else:
					_cottage_mat_cache[mname] = _make_cottage_material(mname, noise_tex, coarse)
				made += 1
			mesh_inst.set_surface_override_material(i, _cottage_mat_cache[mname])
			replaced += 1
	print("[stage] cottage 植被材质替换 %d 个表面（新建 %d 种材质，其中 %d 种带风）" % [replaced, made, wind_made])


func _make_cottage_material(mname: String, noise_tex: NoiseTexture2D, coarse: NoiseTexture2D) -> StandardMaterial3D:
	var col: Color = COTTAGE_FOLIAGE_COLORS.get(mname, Color(0.21, 0.34, 0.13))
	var m := StandardMaterial3D.new()
	m.resource_name = mname + "_3dbp"
	m.albedo_color = col
	m.roughness = 0.86
	m.metallic_specular = 0.25
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if mname.begins_with("Base_Soil"):
		# 地面：原贴图在远景尺度下就是一块平板色，这里压暗 + 放大噪声尺度，远山前的中景才不"塑料"
		m.albedo_color = Color(col.r * 0.62, col.g * 0.66, col.b * 0.52)
		m.albedo_texture = coarse
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3(0.22, 0.22, 0.22)
		m.roughness = 0.98
		m.metallic_specular = 0.05
		return m
	if mname.begins_with("bq_Bark"):
		m.albedo_texture = coarse
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3(0.6, 0.6, 0.6)
		m.roughness = 0.95
		return m
	if mname.begins_with("bq_Flower") or mname == "bq_Basic_Metal-rusted":
		m.albedo_texture = noise_tex
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3(0.8, 0.8, 0.8)
		if mname == "bq_Basic_Metal-rusted":
			m.metallic = 0.45
			m.roughness = 0.62
		else:
			m.emission_enabled = true
			m.emission = Color(col.r * 0.35, col.g * 0.35, col.b * 0.35)
			m.emission_energy_multiplier = 0.25
		return m
	# 叶/草：噪声色差 + 背光透射（阳光穿过叶片）
	m.albedo_texture = noise_tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.9, 0.9, 0.9)
	m.backlight_enabled = true
	m.backlight = Color(0.34, 0.46, 0.16)
	m.rim_enabled = true
	m.rim = 0.22
	m.rim_tint = 0.6
	return m


## 从 lights.json 读太阳方向（与 _apply_cottage_lights 用同一份数据）
func _cottage_sun_fwd() -> Vector3:
	var fallback := Vector3(0.5, -0.65, -0.56).normalized()
	if not FileAccess.file_exists(cottage_lights_json):
		return fallback
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(cottage_lights_json))
	if typeof(parsed) != TYPE_DICTIONARY:
		return fallback
	for L in parsed.get("lights", []):
		if String(L.get("light_type", "")) == "SUN":
			var f: Array = L.get("forward", [0.5, -0.6, 0.3])
			return Vector3(float(f[0]), float(f[1]), float(f[2])).normalized()
	return fallback


## 把 HDRI 里"太阳"的方位角对齐到场景太阳方位（仰角改不了，只能转方位）
func _sky_sun_alignment(tex: Texture2D, sun_fwd: Vector3) -> float:
	var img := tex.get_image()
	if img == null:
		return 0.0
	var w := 256
	var h := 128
	img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var best := -1.0
	var bu := 0.5
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			if l > best:
				best = l
				bu = float(x) / float(w)
	var hdri_az := (bu - 0.5) * TAU
	var sun_az := atan2(-sun_fwd.x, -sun_fwd.z)
	var rot := sun_az - hdri_az
	print("[stage] 天空对齐：HDRI 太阳方位 %.1f° / 场景太阳方位 %.1f° → sky_rotation %.1f°" % [
		rad_to_deg(hdri_az), rad_to_deg(sun_az), rad_to_deg(rot)])
	return rot


## 远景山脊：两层程序化环带（半径 210/320m，噪声高度），配合指数雾做空气透视，
## 替代源场景那两张贴图"纸板山"（已在 _hide_cottage_cards 里隐藏）。
func _build_far_ridge() -> void:
	var root := Node3D.new()
	root.name = "FarRidge"
	add_child(root)
	var layers: Array = [
		{"r": 210.0, "h": 30.0, "y": -8.0, "col": Color(0.46, 0.52, 0.62), "freq": 0.0075, "seed": 11},
		{"r": 330.0, "h": 60.0, "y": -12.0, "col": Color(0.58, 0.63, 0.72), "freq": 0.0045, "seed": 37},
	]
	for L in layers:
		var segs := 160
		var r: float = L["r"]
		var hgt: float = L["h"]
		var y0: float = L["y"]
		var noise := FastNoiseLite.new()
		noise.seed = int(L["seed"])
		noise.frequency = float(L["freq"])
		noise.fractal_type = FastNoiseLite.FRACTAL_FBM
		noise.fractal_octaves = 4
		var verts := PackedVector3Array()
		var idx := PackedInt32Array()
		for i in range(segs + 1):
			var a := TAU * float(i) / float(segs)
			var x := cos(a) * r
			var z := sin(a) * r
			var n := noise.get_noise_2d(x, z)
			var ridge := 0.55 + 0.45 * n
			ridge += 0.35 * (0.5 + 0.5 * sin(a * 2.7 + float(L["seed"]) * 0.7))
			verts.append(Vector3(x, y0 - 8.0, z))
			verts.append(Vector3(x, y0 + hgt * ridge, z))
		for i in range(segs):
			var b := i * 2
			idx.append_array([b, b + 1, b + 2, b + 1, b + 3, b + 2])
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = L["col"]
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.disable_receive_shadows = true
		mat.disable_ambient_light = false
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	print("[stage] 远景山脊 2 层（r=210/330m）")


## 云层：两张平面 + FBM 滚动 shader，给天空一点层次和运动
## 房子的右边放一台电视（大小约为房子的一半），屏幕上显示"直播画面"：
##   ① 默认：镜像主摄像机（相当于实时监看本场景，OBS 里看到的就是它 + 叠加层）
##   ② 如果有程序往 127.0.0.1:45820 推 OBS 虚拟摄像头的原始帧（tools/obs_cam.py），
##      自动切换成真·OBS 画面
@export var tv_enabled := true
@export var tv_screen_width := 2.10
@export var tv_pos := Vector3(0.95, 0.0, -5.55)
@export var tv_yaw_deg := -14.0
@export var tv_obs_port := 45820
## true = 尝试从 OBS WebSocket（4455）取节目画面；默认关：镜像主相机已经能当直播监看
@export var tv_obs_ws := true

var _tv_root: Node3D = null
var _tv_viewport: SubViewport = null
var _tv_cam: Camera3D = null
var _tv_screen_mat: ShaderMaterial = null
var _tv_tex: ImageTexture = null
var _tv_peer: StreamPeerTCP = null
var _tv_hdr_done := false
var _tv_w := 0
var _tv_h := 0
var _tv_buf := PackedByteArray()
var _tv_live := false


func _build_cottage_tv() -> void:
	if not tv_enabled:
		return
	var sw: float = tv_screen_width
	var sh: float = sw * 9.0 / 16.0
	if sh > 1.35:
		sh = 1.35
		sw = sh * 16.0 / 9.0
	var bezel := 0.055
	var body_w := sw + bezel * 2.0
	var body_h := sh + bezel * 2.0
	var base_y: float = _ground_at(tv_pos.x, tv_pos.z) 
	_tv_root = Node3D.new()
	_tv_root.name = "CottageTV"
	_tv_root.position = Vector3(tv_pos.x, base_y, tv_pos.z)
	_tv_root.rotation.y = deg_to_rad(tv_yaw_deg)
	add_child(_tv_root)

	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.055, 0.055, 0.062)
	dark.roughness = 0.42
	dark.metallic = 0.35
	dark.metallic_specular = 0.45

	# 机身（边框）
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(body_w, body_h, 0.085)
	body.mesh = bm
	body.material_override = dark
	body.position = Vector3(0.0, body_h * 0.5 + 0.62, 0.0)
	_tv_root.add_child(body)

	# 支架
	var stand := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.035
	cm.bottom_radius = 0.035
	cm.height = 0.62
	stand.mesh = cm
	stand.material_override = dark
	stand.position = Vector3(0.0, 0.31, 0.0)
	_tv_root.add_child(stand)
	var foot := MeshInstance3D.new()
	var fm := CylinderMesh.new()
	fm.top_radius = 0.20
	fm.bottom_radius = 0.24
	fm.height = 0.035
	foot.mesh = fm
	foot.material_override = dark
	foot.position = Vector3(0.0, 0.018, 0.0)
	_tv_root.add_child(foot)

	# 屏幕：SubViewport 实时画面
	_tv_viewport = SubViewport.new()
	_tv_viewport.size = Vector2i(640, 360)
	_tv_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_tv_viewport.transparent_bg = false
	_tv_root.add_child(_tv_viewport)
	_tv_cam = Camera3D.new()
	_tv_cam.fov = 60.0
	_tv_cam.near = 0.05
	_tv_cam.far = 600.0
	_tv_viewport.add_child(_tv_cam)
	# 让 SubViewport 里的相机看到同一个 3D 世界
	_tv_cam.global_transform = Transform3D(Basis(), Vector3(0, 2, 8))

	_tv_screen_mat = ShaderMaterial.new()
	_tv_screen_mat.shader = load("res://shaders/tv_screen.gdshader")
	_tv_screen_mat.set_shader_parameter("screen_tex", _tv_viewport.get_texture())
	_tv_screen_mat.set_shader_parameter("u_live", 1.0)
	var screen := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(sw, sh)
	screen.mesh = qm
	screen.material_override = _tv_screen_mat
	screen.position = Vector3(0.0, body_h * 0.5 + 0.62, 0.046)
	_tv_root.add_child(screen)

	# 指示灯
	var led := MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = 0.012
	lm.height = 0.024
	led.mesh = lm
	var led_mat := StandardMaterial3D.new()
	led_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_mat.albedo_color = Color(1.0, 0.25, 0.2)
	led.material_override = led_mat
	led.position = Vector3(body_w * 0.5 - 0.09, 0.60, 0.05)
	_tv_root.add_child(led)
	print("[stage] 电视：屏幕 %.2f×%.2fm，站位 %s，朝向 %.0f°" % [sw, sh, str(tv_pos), tv_yaw_deg])


## 每帧：电视相机跟着主相机走（实时监看）；有 OBS 帧流/OBS WebSocket 时优先用 OBS 画面
func _process_cottage_tv(delta: float) -> void:
	if _tv_root == null:
		return
	if _cam != null and _tv_cam != null:
		_tv_cam.global_transform = _cam.global_transform
		_tv_cam.fov = _cam.fov
	_tv_poll_obs(delta)
	_tv_obs_ws_poll(delta)


# ---------------------------------------------------------------- OBS WebSocket 画面源
## OBS 自带的 obs-websocket v5：读 OBS 自己的 config.json（端口/密码），
## 认证后每 ~8Hz 发 GetSourceScreenshot，拿当前节目场景的 JPEG 当电视画面。
## 没开 WS 时自动退回"镜像主相机"。
var _tv_ws: WebSocketPeer = null
var _tv_ws_state := 0
var _tv_ws_pwd := ""
var _tv_ws_retry := 0.0
var _tv_req_id := 0
var _tv_pending := false
var _tv_scene_name := ""
var _tv_poll_t := 0.0
var _tv_obs_frames := 0
var _tv_obs_dbg := false


func _tv_obs_config() -> Dictionary:
	var path := OS.get_environment("APPDATA").path_join("obs-studio/plugin_config/obs-websocket/config.json")
	if not FileAccess.file_exists(path):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		return {}
	return d


func _tv_obs_ws_poll(delta: float) -> void:
	if not tv_obs_ws:
		return
	if not _tv_obs_dbg:
		_tv_obs_dbg = true
		var c0 := _tv_obs_config()
		print("[tvobs] cfg ok=%s enabled=%s port=%s pdlen=%d" % [str(not c0.is_empty()), str(c0.get("server_enabled", false)), str(c0.get("server_port", 0)), String(c0.get("server_password", "")).length()])
	if _tv_ws == null:
		_tv_ws_retry += delta
		if _tv_ws_retry < 6.0:
			return
		_tv_ws_retry = 0.0
		var cfg := _tv_obs_config()
		if cfg.is_empty() or not bool(cfg.get("server_enabled", false)):
			return
		_tv_ws_pwd = String(cfg.get("server_password", ""))
		var port := int(cfg.get("server_port", 4455))
		_tv_ws = WebSocketPeer.new()
		_tv_ws.inbound_buffer_size = 16 * 1024 * 1024
		_tv_ws.connect_to_url("ws://127.0.0.1:%d" % port)
		_tv_ws_state = 1
		return
	_tv_ws.poll()
	var st := _tv_ws.get_ready_state()
	if st == WebSocketPeer.STATE_CLOSED or st == WebSocketPeer.STATE_CLOSING:
		_tv_ws = null
		_tv_ws_state = 0
		_tv_pending = false
		return
	if st != WebSocketPeer.STATE_OPEN:
		return
	while _tv_ws.get_available_packet_count() > 0:
		var raw := _tv_ws.get_packet().get_string_from_utf8()
		var msg = JSON.parse_string(raw)
		if typeof(msg) != TYPE_DICTIONARY:
			continue
		var op := int(msg.get("op", -1))
		if op != 7:
			print("[stage] 电视：OBS WS 收到 op=%d" % op)
		var d = msg.get("d", {})
		if typeof(d) != TYPE_DICTIONARY:
			d = {}
		if op == 0:
			_tv_obs_identify(d)
		elif op == 2:
			_tv_ws_state = 2
			_tv_obs_send_request("GetCurrentProgramScene", {})
		elif op == 7:
			_tv_pending = false
			_tv_obs_on_response(d)
	if _tv_ws_state != 2:
		return
	_tv_poll_t += delta
	if _tv_poll_t < 0.125 or _tv_pending:
		return
	_tv_poll_t = 0.0
	var src: String = _tv_scene_name
	if src == "":
		return
	_tv_obs_send_request("GetSourceScreenshot", {
		"sourceName": src,
		"imageFormat": "jpg",
		"imageWidth": 640,
		"imageHeight": 360,
		"imageCompressionQuality": 70,
	})


func _tv_obs_identify(hello: Dictionary) -> void:
	var payload: Dictionary = {"rpcVersion": 1, "eventSubscriptions": 0}
	var auth = hello.get("authentication", null)
	if typeof(auth) == TYPE_DICTIONARY and not auth.is_empty():
		var salt := String(auth.get("salt", ""))
		var challenge := String(auth.get("challenge", ""))
		# obs-websocket v5：secret = b64(sha256(password+salt))；auth = b64(sha256(secret+challenge))
		var secret := _sha256_b64((_tv_ws_pwd + salt).to_utf8_buffer())
		payload["authentication"] = _sha256_b64((secret + challenge).to_utf8_buffer())
	_tv_obs_send({"op": 1, "d": payload})


static func _sha256_b64(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return Marshalls.raw_to_base64(ctx.finish())


func _tv_obs_send(o: Dictionary) -> void:
	if _tv_ws != null and _tv_ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_tv_ws.send_text(JSON.stringify(o))


func _tv_obs_send_request(req_type: String, data: Dictionary) -> void:
	_tv_req_id += 1
	_tv_pending = true
	_tv_obs_send({
		"op": 6,
		"d": {
			"requestType": req_type,
			"requestId": str(_tv_req_id),
			"requestData": data,
		},
	})


func _tv_obs_on_response(d: Dictionary) -> void:
	var status = d.get("requestStatus", null)
	if typeof(status) == TYPE_DICTIONARY and not bool(status.get("result", false)):
		return
	var rd = d.get("responseData", {})
	if typeof(rd) != TYPE_DICTIONARY:
		return
	if rd.has("sceneName"):
		_tv_scene_name = String(rd["sceneName"])
		print("[stage] 电视：OBS 当前场景 = %s" % _tv_scene_name)
		return
	if not rd.has("imageData"):
		return
	var s := String(rd["imageData"])
	var comma := s.find(",")
	if comma > 0:
		s = s.substr(comma + 1)
	var bytes := Marshalls.base64_to_raw(s)
	if bytes.is_empty():
		return
	var img := Image.new()
	if img.load_jpg_from_buffer(bytes) != OK:
		return
	if _tv_tex == null:
		_tv_tex = ImageTexture.create_from_image(img)
	elif _tv_tex.get_width() != img.get_width() or _tv_tex.get_height() != img.get_height():
		_tv_tex = ImageTexture.create_from_image(img)
	else:
		_tv_tex.update(img)
	if _tv_screen_mat != null:
		_tv_screen_mat.set_shader_parameter("screen_tex", _tv_tex)
		_tv_screen_mat.set_shader_parameter("u_live", 1.0)
	_tv_obs_frames += 1
	if _tv_obs_frames == 1:
		print("[stage] 电视：已接上 OBS 画面（%dx%d JPEG）" % [img.get_width(), img.get_height()])


func _tv_poll_obs(delta: float) -> void:
	if _tv_peer == null:
		var tcp := StreamPeerTCP.new()
		if tcp.connect_to_host("127.0.0.1", tv_obs_port) != OK:
			return
		_tv_peer = tcp
		_tv_hdr_done = false
		_tv_buf = PackedByteArray()
		return
	_tv_peer.poll()
	if _tv_peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_tv_peer = null
		_tv_live = false
		if _tv_screen_mat != null:
			_tv_screen_mat.set_shader_parameter("u_live", 0.0)
		return
	var avail := _tv_peer.get_available_bytes()
	if avail <= 0:
		return
	_tv_buf.append_array(_tv_peer.get_data(avail)[1])
	# 帧协议：8 字节头 "TV1 w h\n"（w/h 各 4 位十进制），随后 w*h*4 字节 RGBA
	if not _tv_hdr_done:
		if _tv_buf.size() < 12:
			return
		var hdr := _tv_buf.slice(0, 12).get_string_from_ascii()
		var parts := hdr.strip_edges().split(" ", false)
		if parts.size() >= 3:
			_tv_w = int(parts[1])
			_tv_h = int(parts[2])
		_tv_buf = _tv_buf.slice(12)
		_tv_hdr_done = _tv_w > 0 and _tv_h > 0
		if not _tv_hdr_done:
			_tv_buf = PackedByteArray()
			return
	var need := _tv_w * _tv_h * 4
	if _tv_buf.size() < need:
		return
	var frame := _tv_buf.slice(0, need)
	_tv_buf = _tv_buf.slice(need)
	var img := Image.create_from_data(_tv_w, _tv_h, false, Image.FORMAT_RGBA8, frame)
	if img != null:
		if _tv_tex == null:
			_tv_tex = ImageTexture.create_from_image(img)
		else:
			_tv_tex.update(img)
		if _tv_screen_mat != null:
			_tv_screen_mat.set_shader_parameter("screen_tex", _tv_tex)
			_tv_screen_mat.set_shader_parameter("u_live", 1.0)
		if not _tv_live:
			_tv_live = true
			print("[stage] 电视：已接上 OBS 画面 %dx%d" % [_tv_w, _tv_h])


func _build_clouds() -> void:
	var shader := load("res://shaders/cloud_layer.gdshader")
	if shader == null:
		return
	var root := Node3D.new()
	root.name = "Clouds"
	add_child(root)
	var layers: Array = [
		{"y": 120.0, "size": 1100.0, "speed": 0.0035, "opacity": 0.55, "tiling": 13.0, "tint": Color(1.0, 0.985, 0.96), "shadow": Color(0.70, 0.74, 0.84)},
		{"y": 175.0, "size": 1700.0, "speed": 0.0018, "opacity": 0.34, "tiling": 9.0, "tint": Color(1.0, 0.97, 0.93), "shadow": Color(0.64, 0.68, 0.80)},
	]
	for L in layers:
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(float(L["size"]), float(L["size"]))
		pm.subdivide_width = 1
		pm.subdivide_depth = 1
		mi.mesh = pm
		mi.position = Vector3(0.0, float(L["y"]), 0.0)
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("u_speed", float(L["speed"]))
		mat.set_shader_parameter("u_opacity", float(L["opacity"]))
		mat.set_shader_parameter("u_tiling", float(L["tiling"]))
		mat.set_shader_parameter("u_tint", L["tint"])
		mat.set_shader_parameter("u_shadow_tint", L["shadow"])
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	print("[stage] 云层 2 层")


## 远景/中景的大地（mesh 名 Landscape*，节点 树林）：源文件那张草地贴图在这个尺度下就是一块
## 高饱和黄绿塑料板。换一套：压暗 + 世界坐标三平面噪声（约 3m 一块的明暗差）+ 全粗糙，
## 这样远处坡面才有"草地"的颗粒，而不是一块涂色。
func _fix_cottage_terrain() -> void:
	if _stage_root == null:
		return
	var detail := NoiseTexture2D.new()
	detail.width = 256
	detail.height = 256
	detail.seamless = true
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.02
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = 5
	detail.noise = fn
	var mat := StandardMaterial3D.new()
	mat.resource_name = "terrain_3dbp"
	mat.albedo_color = Color(0.30, 0.40, 0.16)
	mat.albedo_texture = detail
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(0.33, 0.33, 0.33)
	mat.roughness = 0.98
	mat.metallic = 0.0
	mat.metallic_specular = 0.05
	var n := 0
	for mi in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.visible:
			continue
		# 实测：远景大地是节点「树林」的 mesh `medieval_cottage_Landscape_001`（材质 材质.017），
		# 水平面积 3.2 万 m²；纸板山叫 …LandscapeMountains…（已隐藏，这里也排除）
		var mn := String(m.mesh.resource_name)
		if not mn.contains("Landscape") or mn.contains("Mountains"):
			continue
		for i in range(m.mesh.get_surface_count()):
			m.set_surface_override_material(i, mat)
		n += 1
		print("[stage] cottage 大地材质：%s（%s）" % [String(m.name), mn])
	print("[stage] cottage 大地材质替换 %d 个网格" % n)


func _setup_cottage_world() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky := Sky.new()
	var sky_tex := load("res://assets/medieval_sky.hdr") as Texture2D
	if sky_tex != null:
		# 与 .blend 世界节点一致：可见天空与照明都来自 industrial_sunset_puresky_4k.hdr
		# （Blender 里：相机射线走 Value=1.0 分支、Z 旋转 15°；照明射线走 Value=0.8 分支）
		var pm := PanoramaSkyMaterial.new()
		pm.panorama = sky_tex
		pm.filter = true
		sky.sky_material = pm
	else:
		var sm := ProceduralSkyMaterial.new()
		sm.sky_top_color = Color(0.16, 0.34, 0.62)
		sm.sky_horizon_color = Color(0.66, 0.78, 0.92)
		sm.sky_curve = 0.10
		sm.ground_bottom_color = Color(0.20, 0.22, 0.15)
		sm.ground_horizon_color = Color(0.56, 0.62, 0.50)
		sm.sun_angle_max = 16.0
		sm.sun_curve = 0.08
		sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_512
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	# HDRI 是拍回来的天空：它自带的"太阳"方位和场景里的太阳不一定对得上，
	# 对不上就会出现「影子往左、天上太阳在右」那种假。这里算一下 HDRI 最亮点方位，
	# 把天空转到场景太阳的方位角上（仰角改不了，只能对齐方位）。
	if "sky_rotation" in _env:
		var rot_y := deg_to_rad(-15.0)
		if sky_tex != null:
			rot_y = _sky_sun_alignment(sky_tex, _cottage_sun_fwd())
		_env.set("sky_rotation", Vector3(0.0, rot_y, 0.0))
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_sky_contribution = 1.0
	_env.ambient_light_energy = cottage_ambient
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	# 色调：Blender 侧是 Standard（Godot 的 LINEAR：高光直接切白、远景糊成一片白）。
	# 直播观感要"真实光影"→ 默认 ACES（高光滚降 + 保饱和），备选 agx/linear。
	# 要回到与 .blend 逐像素对齐的直出观感：-- --tonemap linear
	var tm := tonemap_mode_name.to_lower()
	if tm == "linear" and ClassDB.class_has_integer_constant("Environment", "TONE_MAPPER_LINEAR"):
		_env.tonemap_mode = ClassDB.class_get_integer_constant("Environment", "TONE_MAPPER_LINEAR")
		_env.tonemap_white = 1.0
	elif tm == "agx" and ClassDB.class_has_integer_constant("Environment", "TONE_MAPPER_AGX"):
		_env.tonemap_mode = ClassDB.class_get_integer_constant("Environment", "TONE_MAPPER_AGX")
		_env.tonemap_white = 6.0
	else:
		_env.tonemap_mode = Environment.TONE_MAPPER_ACES
		_env.tonemap_white = 1.0
	_env.tonemap_exposure = cottage_exposure * tonemap_exposure_gain * (1.25 if tm == "agx" else 1.0)
	_cur_exposure = _env.tonemap_exposure
	_env.glow_enabled = true
	_env.glow_intensity = 0.40
	_env.glow_bloom = 0.05
	_env.glow_hdr_threshold = 0.95
	# —— 屏幕空间环境光遮蔽：半径按「门前石阶/鞋底」这种尺度给（1.6m 太大，压不出接触阴影）——
	_env.ssao_enabled = true
	_env.ssao_radius = 0.75
	_env.ssao_intensity = 2.2
	_env.ssao_power = 1.6
	_env.ssao_detail = 0.6
	_env.ssao_sharpness = 0.98
	_env.ssao_light_affect = 0.15
	# —— SSIL：屏幕空间间接光（SDFGI 已给全局反弹，这里默认关掉换帧率；需要墙根 bounce 可开）——
	_env.ssil_enabled = cottage_ssil
	_env.ssil_intensity = 1.2
	_env.ssil_radius = 2.5
	_env.ssil_sharpness = 0.98
	if cottage_sdfgi:
		# 场地只有 ±10m，SDFGI 用细格子；cell 0.15 + 5 级级联 → 墙根/树影里有真实反弹光
		_env.sdfgi_enabled = true
		_env.sdfgi_use_occlusion = true
		_env.sdfgi_read_sky_light = true
		_env.sdfgi_energy = 1.0
		_env.sdfgi_cascades = 3
		_env.sdfgi_min_cell_size = 0.16
		_env.sdfgi_cascade0_distance = 12.8
		_env.sdfgi_bounce_feedback = 0.5
		_env.sdfgi_normal_bias = 1.05
		_env.sdfgi_probe_bias = 1.05
		_env.sdfgi_max_distance = 48.0
		_env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	_env.ssr_enabled = true
	_env.ssr_max_steps = 48
	_env.ssr_fade_in = 0.2
	_env.ssr_fade_out = 2.0
	_env.ssr_depth_tolerance = 0.4
	_env.volumetric_fog_enabled = cottage_vol_fog > 0.0
	_env.volumetric_fog_density = cottage_vol_fog * 0.85
	_env.volumetric_fog_albedo = Color(0.95, 0.96, 1.0)
	_env.volumetric_fog_anisotropy = 0.60
	_env.volumetric_fog_length = 110.0
	_env.volumetric_fog_detail_spread = 1.2
	_env.volumetric_fog_ambient_inject = 0.9
	_env.volumetric_fog_gi_inject = 0.6
	_env.volumetric_fog_sky_affect = 0.12
	_env.fog_enabled = true
	_env.fog_light_color = Color(0.80, 0.84, 0.90)
	_env.fog_density = 0.0010
	_env.fog_sky_affect = 0.0
	_env.fog_aerial_perspective = 0.70
	_env.adjustment_enabled = true
	# 远景偏黄偏艳会显得像画上去的：提对比、压饱和、略降亮
	_env.adjustment_contrast = 1.12
	_env.adjustment_saturation = 1.02
	_env.adjustment_brightness = 1.0
	we.environment = _env
	add_child(we)
	print("[stage] cottage 天空 %s（HDRI 与 .blend 世界同源）" % ("HDRI" if sky_tex != null else "ProceduralSky(缺 medieval_sky.hdr)"))


## 源场景的「雾气」是一个 Principled Volume 网格（材质.016）包住房子后方 25m 范围；
## glTF 导不出体积，这里用同位置的 FogVolume 还原（HDRI 天光穿过 → 雾发亮、有体积感）
func _setup_cottage_mist() -> void:
	if cottage_vol_fog <= 0.0:
		return
	var fv := FogVolume.new()
	fv.name = "CottageMist"
	fv.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	fv.size = Vector3(26.0, 8.0, 26.0)
	fv.position = Vector3(-4.0, 3.2, -12.8)
	var fm := FogMaterial.new()
	fm.density = cottage_mist_density
	fm.albedo = Color(0.95, 0.96, 1.0)
	fm.edge_fade = 0.35
	fm.height_falloff = 0.0
	fv.material = fm
	add_child(fv)


func _apply_cottage_lights() -> void:
	var data: Dictionary = {}
	if FileAccess.file_exists(cottage_lights_json):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(cottage_lights_json))
		if typeof(parsed) == TYPE_DICTIONARY:
			data = parsed
	else:
		push_warning("[stage] 缺 %s，用默认太阳光" % cottage_lights_json)
	var lights: Array = data.get("lights", [])
	if lights.is_empty():
		lights = [{"name": "Sun", "light_type": "SUN", "forward": [-0.5, -0.56, 0.66],
				   "energy": 4.0, "color": [1.0, 1.0, 1.0]}]
	var n := 0
	var last_fwd := Vector3.ZERO
	for L in lights:
		if String(L.get("light_type", "SUN")) != "SUN":
			continue
		var f: Array = L.get("forward", [0.5, -0.6, 0.3])
		var fwd := Vector3(float(f[0]), float(f[1]), float(f[2])).normalized()
		last_fwd = fwd
		var sun := DirectionalLight3D.new()
		sun.name = String(L.get("name", "Sun")).replace(" ", "_")
		# 方向光沿自身 -Z 照射：放在 -fwd 远处看向原点，-Z 即 fwd
		add_child(sun)
		sun.look_at_from_position(-fwd * 60.0, Vector3.ZERO, Vector3.UP)
		var c: Array = L.get("color", [1.0, 1.0, 1.0])
		sun.light_color = Color(float(c[0]) * 1.0, float(c[1]) * 0.965, float(c[2]) * 0.90)
		sun.light_energy = float(L.get("energy", 4.0)) * sun_gain * 0.95
		sun.light_angular_distance = 0.55
		sun.light_volumetric_fog_energy = 4.0
		# —— 阴影：机位离人 3~7m，把方向光阴影距离收到 45m，级联按近景重分，
		#    4096 贴图下第一级 ≈ 3.6m 覆盖 → 鞋底/草丛/石缝都能落出接触阴影 ——
		sun.shadow_enabled = true
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun.directional_shadow_max_distance = 45.0
		sun.directional_shadow_split_1 = 0.08
		sun.directional_shadow_split_2 = 0.22
		sun.directional_shadow_split_3 = 0.48
		sun.directional_shadow_fade_start = 0.92
		sun.directional_shadow_blend_splits = true
		# 偏置给得小一点：草叶这种极细几何才不会被"推离"地面（peter-panning）
		sun.shadow_bias = 0.015
		sun.shadow_normal_bias = 0.7
		sun.shadow_blur = 1.6
		_sun = sun
		n += 1
	print("[stage] cottage sun %d 盏 energy=%.2f dir=%s" % [n, _sun.light_energy if _sun else 0.0, str(last_fwd)])


# ---------------------------------------------------------------- 小屋镜头库（只用中近景）
## 小屋实测量（GLB 节点包围盒，引擎坐标 Y 向上 / +Z 朝观众）：
##   墙体 x -3.90..-0.15，前墙 z=-4.04，屋檐 ~3.0m，屋脊 3.44m，烟囱顶 4.42m；
##   门前低石墙顶 y=0.60（z -4.68..-2.28，x -4.31..-0.81）；草地地面 y≈0。
## 所以「只包含屋子那个区域」= 机位放在门前 4~7m、眼高 1.35~2.0m、fov 30~40°，
## 画幅上边界压在屋檐/屋脊附近，不把天空/远山/树林带进画面（旧版 7m 半径 + 3.4m 高机位是全景）。
const CU_HOUSE_EYE := 1.55

## 空闲时（还没选人）在小屋正面来回的三档中近景：门廊 / 右前 3-4 / 门窗细节
## 机位都压在门前 3~4m、眼高 1.4~1.9m：画面里只有墙、门、窗、台阶，天空和远山基本出画
func _cu_idle_shots() -> Array:
	return [
		{"pos": Vector3(0.087, 1.50, 1.241), "look": Vector3(-1.70, 0.63, -4.05), "fov": 36.0, "kind": "porch"},
		{"pos": Vector3(2.526, 1.85, 2.056), "look": Vector3(-2.05, 0.175, -4.45), "fov": 35.0, "kind": "three_quarter"},
		{"pos": Vector3(-0.821, 1.42, 0.24), "look": Vector3(-1.25, 0.783, -4.05), "fov": 33.0, "kind": "door"},
	]


## 全员中景：按实际站位算画幅（左右各留 0.85m 余量，谁也不许裁出画），机位仍在门前，不后退成全景
func _cu_group_shot() -> Dictionary:
	var mn := Vector2(1e9, 1e9)
	var mx := Vector2(-1e9, -1e9)
	var n := 0
	for k in _cottage_chars.keys():
		if not is_instance_valid(_cottage_chars[k]):
			continue
		# 注意：holder 的原点被 bbox 偏移过（脚底对齐锚点），站位一律用 COTTAGE_ANCHORS
		var p: Vector3 = COTTAGE_ANCHORS.get(k, Vector3.ZERO)
		mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.z))
		mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.z))
		n += 1
	if n == 0:
		return {}
	if n == 1:
		# 只有一个人时给特写（不要专门给电视的镜头）
		for k in _cottage_chars.keys():
			return _cu_closeup_shot(k)
		return {}
	var cx := (mn.x + mx.x) * 0.5
	var cz := (mn.y + mx.y) * 0.5
	var fov := 31.0
	# 16:9 + fov_y=31 → 半个水平视场的 tan = tan(15.5°)*16/9 ≈ 0.4922
	var half_tan := tan(deg_to_rad(fov * 0.5)) * 16.0 / 9.0
	var half_w := maxf((mx.x - mn.x) * 0.5 + 0.72, 2.0)
	var dist := clampf(half_w / half_tan, 4.4, 7.6)
	var eye := Vector3(cx + 0.55, 1.88, cz + dist)
	var look := Vector3(cx + 0.08, 1.24, cz - 0.90)
	return {"pos": eye, "look": look, "fov": fov, "dur": cu_group_time, "kind": "group"}


## 每个槽位的目标身高：监管者 = 求生者 × hunter_height_scale
func _cu_height(key: String) -> float:
	return cottage_char_height * (hunter_height_scale if key == "hunter" else 1.0)


## 单人特写：人物居中、背景是小屋墙体/门廊（不露远景）；右侧两位用 3/4 机位把屋子拉进画面
func _cu_closeup_shot(key: String) -> Dictionary:
	if not _cottage_chars.has(key) or not is_instance_valid(_cottage_chars[key]):
		return {}
	var p: Vector3 = COTTAGE_ANCHORS.get(key, Vector3(1.0, 0.15, -1.8))
	var gy := _ground_at(p.x, p.z)
	var side := -0.50
	var fov := 27.0
	var dist := 3.55
	var look_k := 0.58
	var lateral := 0.08
	if key == "s1":
		side = 0.40
		lateral = -0.05
	elif key == "s2":
		side = 0.60
		lateral = -0.05
	elif key == "s3":
		side = 1.05
		fov = 28.0
	elif key == "hunter":
		side = 0.45
		fov = 28.0
		dist = 4.30
		look_k = 0.63
	var h := _cu_height(key)
	var eye := Vector3(p.x + side, gy + h * 0.80, p.z + dist)
	var look := Vector3(p.x + lateral, gy + h * look_k, p.z)
	return {"pos": eye, "look": look, "fov": fov, "dur": cu_closeup_time, "kind": "closeup:" + key}


## 展示镜头：小屋 + 队伍 + 右边那台电视一起入画（只框这块场地，不是以前那种全景）
func _cu_showcase_shot() -> Dictionary:
	var left := -3.9
	var right := float(tv_pos.x) + 1.0
	var cx := (left + right) * 0.5
	var half_w := (right - left) * 0.5 + 0.35
	var fov := 34.0
	var half_tan := tan(deg_to_rad(fov * 0.5)) * 16.0 / 9.0
	var dist := clampf(half_w / half_tan, 5.0, 9.5)
	var eye := Vector3(cx + 0.25, 2.25, -3.0 + dist)
	var look := Vector3(cx + 0.10, 1.35, -3.35)
	return {"pos": eye, "look": look, "fov": fov, "dur": 5.2, "kind": "showcase"}


func _cu_keys() -> Array:
	var out: Array = []
	for k in ["s0", "s1", "s2", "s3", "hunter"]:
		var h = _cottage_chars.get(k, null)
		if h != null and is_instance_valid(h):
			out.append(k)
	return out


func _cu_play(shot: Dictionary) -> void:
	if shot.is_empty():
		return
	_cu_shot = shot
	_cu_t = 0.0
	_cu_mode = String(shot.get("kind", "idle")).split(":")[0]


## 当前镜头播完 / 需要换镜头时决定下一个：选人特写优先，其次全员中景，再退回小屋空镜
func _cu_advance() -> void:
	var keys := _cu_keys()
	if keys.is_empty():
		var shots := _cu_idle_shots()
		_cu_idle_idx = (_cu_idle_idx + 1) % shots.size()
		_cu_play(shots[_cu_idle_idx])
		return
	if _cu_mode == "closeup":
		# 特写之后接全员中景（用户要求：不要专门给电视的镜头）
		var g := _cu_group_shot()
		if not g.is_empty():
			_cu_play(g)
			return
	var k := String(keys[_cu_rot % keys.size()])
	_cu_rot += 1
	var s := _cu_closeup_shot(k)
	if not s.is_empty():
		_cu_play(s)
		return
	var g2 := _cu_group_shot()
	if not g2.is_empty():
		_cu_play(g2)


func _process_cottage_orbit(delta: float) -> void:
	if _cam == null:
		return
	var forced := _cu_force != ""
	if forced:
		var cur_kind := String(_cu_shot.get("kind", ""))
		if _cu_shot.is_empty() or (cur_kind != _cu_force and cur_kind.get_slice(":", 1) != _cu_force):
			var f := _cu_shot_by_name(_cu_force)
			if not f.is_empty():
				_cu_play(f)
	if forced:
		_cu_t += delta
	else:
		if not auto_director or not orbit_enabled:
			return
		_cu_t += delta
		# 1) 刚选中的角色排队 → 逐个推特写（当前镜至少先停 1.2s，别乱抢）
		if not _cu_queue.is_empty() and _cu_t > 1.2:
			var key := String(_cu_queue.pop_front())
			var shot := _cu_closeup_shot(key)
			if not shot.is_empty():
				_cu_play(shot)
		# 2) 当前镜头到时 → 换下一个
		if _cu_t >= float(_cu_shot.get("dur", cu_idle_shot_time)):
			_cu_advance()
	if _cu_shot.is_empty():
		_cu_play(_cu_idle_shots()[0])
	if _cu_shot.is_empty():
		return
	var t := _cu_t
	var pos0: Vector3 = _cu_shot["pos"]
	var look0: Vector3 = _cu_shot["look"]
	var dur := maxf(float(_cu_shot.get("dur", cu_idle_shot_time)), 0.1)
	# 缓慢推拉 + 呼吸，避免死机位；特写幅度更小，别把人物晃出画
	var amp := 0.32 if _cu_mode == "closeup" else 1.0
	var drift := Vector3(sin(t * 0.29) * 0.11, sin(t * 0.21) * 0.05, sin(t * 0.17) * 0.16) * amp
	var want_pos := pos0 + drift
	var want_look := look0 + Vector3(sin(t * 0.19) * 0.05, sin(t * 0.13) * 0.03, 0.0) * amp
	# 特写/中景在镜头时长内做一次缓慢推近（0.38m），是"放大给特写"最直接的画面语言
	var push := smoothstep(0.0, dur, t) * (0.38 if _cu_mode != "idle" else 0.16)
	if want_pos.distance_to(want_look) > 0.4:
		want_pos += (want_look - want_pos).normalized() * push
	if _cu_pos == Vector3.ZERO:
		_cu_pos = want_pos
		_cu_look = want_look
	# 平滑速度按距离自适应：短推慢、长跨快（6~7m 的换镜约 0.9s 到位，不会甩）
	var dist_to_go := _cu_pos.distance_to(want_pos)
	var k := 1.0 - exp(-clampf(2.2 + dist_to_go * 0.55, 2.2, 5.2) * delta)
	_cu_pos = _cu_pos.lerp(want_pos, k)
	_cu_look = _cu_look.lerp(want_look, k)
	if _cu_pos.distance_to(_cu_look) < 0.2:
		return
	# 12-29 镜头整体调整：拉远 1.667 倍 + 下移 30% 高度
	var __zd: Vector3 = (_cu_pos) - (_cu_look)
	var __zdy: float = (_cu_pos).y * 0.3
	var __zshift: Vector3 = Vector3(0.0, __zdy, 0.0)
	var __zpos: Vector3 = (_cu_look) + __zd * 1.66666667 - __zshift
	var __zlook: Vector3 = (_cu_look) - __zshift
	var want_xf := Transform3D(Basis(), __zpos).looking_at(__zlook, Vector3.UP)
	var basis := _cam.global_transform.basis.slerp(want_xf.basis, k).orthonormalized()
	_cam.global_transform = Transform3D(basis, __zpos)
	_cam.fov = lerpf(_cam.fov, float(_cu_shot.get("fov", 34.0)), k)


## 调试/验收用：按名字直接取某一档镜头（--cu porch|three_quarter|door|group|s0..s3|hunter）
func _cu_shot_by_name(nm: String) -> Dictionary:
	match nm:
		"porch", "three_quarter", "door":
			for s in _cu_idle_shots():
				if String(s["kind"]) == nm:
					return s
		"group":
			return _cu_group_shot()
		"showcase":
			return _cu_showcase_shot()
		_:
			if COTTAGE_KEYS.has(nm):
				return _cu_closeup_shot(nm)
	return {}


# ---------------------------------------------------------------- BP 人物（小屋场景：门前草地站一排）
## 锚点（世界坐标 = 脚底）。实测前院安全区：左侧雪松占 x -6.5..-1.8 / z -5.9..-1.2，
## 门前低石墙（顶 0.60m，最近边 z=-2.28）在人身后当腰线，小屋前墙 z=-4.04。
## 所以这一排站在石墙外侧的草地开阔带：x -1.75..3.55（横距 1.35m，旧 1.05m 且贴着墙根），
## z 前后交错 0.45m 做层次，谁都不挡谁，也不进树冠/石墙里。
const COTTAGE_ANCHORS := {
	# 监管者居中（略靠后），四求生者左右各两个，形成对称扇形
	"hunter": Vector3(0.55, 0.15, -1.30),
	"s0": Vector3(-1.70, 0.15, -2.05),
	"s1": Vector3(-0.60, 0.15, -1.55),
	"s2": Vector3(1.70, 0.15, -1.55),
	"s3": Vector3(2.85, 0.15, -2.05),
}
## 全员同高（旧 1.72 站在屋前像大人站在玩具屋前）：1.46m ≈ 门前 0.60m 石墙到腰线，
## 与屋门/窗台比例协调，五个人并排也不再各顶一块画面。数值由 cottage_char_height 统一控制。
const COTTAGE_KEYS := ["s0", "s1", "s2", "s3", "hunter"]


static func _clean_pick_name(n: String) -> String:
	var t := n.strip_edges()
	const Q := "\"'\u201c\u201d\u2018\u2019"
	while t.length() > 0 and Q.contains(t[0]):
		t = t.substr(1)
	while t.length() > 0 and Q.contains(t[t.length() - 1]):
		t = t.substr(0, t.length() - 1)
	return t.strip_edges()


## 余弦：BP 选人（插件 BpBridge 推来 {cmd:picks, hunter, survivors}）→ 小屋草地加载对应 3D 人物
func _cottage_apply_picks(msg: Dictionary) -> void:
	if msg.has("model_root"):
		var mr := String(msg["model_root"])
		if mr != "":
			character_model_root = mr
	if character_model_root == "":
		character_model_root = OS.get_environment("APPDATA").path_join("neo-bpsys-wpf/Plugins/3DViewerIDV/wwwroot")
	var hunter := _clean_pick_name(String(msg.get("hunter", "")))
	var survivors: Array = []
	var raw = msg.get("survivors", [])
	if raw is Array:
		for x in raw:
			survivors.append(_clean_pick_name(String(x)))
	while survivors.size() < 4:
		survivors.append("")
	if survivors.size() > 4:
		survivors.resize(4)
	var desired := {"hunter": hunter, "s0": survivors[0], "s1": survivors[1], "s2": survivors[2], "s3": survivors[3]}
	var sig := JSON.stringify(desired)
	if sig == _cottage_picks_sig:
		return
	_cottage_picks_sig = sig
	# 谁是新选出来的 → 按选人顺序（s0→s3→监管）排队等特写；同一位置换人也会重拍一次特写
	for key in COTTAGE_KEYS:
		var nm2: String = String(desired.get(key, ""))
		if nm2 != "" and nm2 != String(_cu_prev_names.get(key, "")):
			if not _cu_queue.has(key):
				_cu_queue.append(key)
	_cu_prev_names = desired.duplicate()
	if _cottage_chars_root == null:
		_cottage_chars_root = Node3D.new()
		_cottage_chars_root.name = "CottageCharacters"
		add_child(_cottage_chars_root)
	# 逐槽位增量：BP 是一个一个选的，这里只重建「变了」的人，没变的原地保留（不然每来一个选人都闪一下）
	var loaded := 0
	var changed := false
	for key in COTTAGE_KEYS:
		var nm: String = String(desired.get(key, ""))
		var cur = _cottage_chars.get(key, null)
		var cur_name := String(_cottage_names.get(key, ""))
		var alive := cur != null and is_instance_valid(cur)
		if nm == "":
			if alive:
				(cur as Node3D).queue_free()
				_cottage_chars.erase(key)
				_cottage_names.erase(key)
				_char_status.erase(key)
				changed = true
			continue
		if alive and cur_name == nm:
			loaded += 1
			continue
		if alive:
			(cur as Node3D).queue_free()
			_cottage_chars.erase(key)
			_cottage_names.erase(key)
		var type_dir := "hunters" if key == "hunter" else "survivors"
		if _cottage_spawn_char(key, type_dir, nm):
			loaded += 1
			changed = true
	if changed and loaded > 0 and _cu_shot.is_empty():
		_cu_advance()
	if loaded == 0:
		_cu_queue.clear()
		_cu_shot = {}
		_cu_advance()
	print("[stage] cottage picks hunter=%s survivors=%s -> %d 人  closeup队列=%s" % [
		hunter, str(survivors), loaded, str(_cu_queue)])


## 角色名归一化：新宿主图片名可能带后缀（园丁_2 / 园丁(奇珍) / 厂长-XX），去装饰再比
static func _norm_char(nm: String) -> String:
	var s := nm.strip_edges().to_lower()
	for pair in [["（", "）"], ["(", ")"], ["【", "】"], ["[", "]"]]:
		var a: String = pair[0]
		var b: String = pair[1]
		while true:
			var i := s.find(a)
			if i < 0:
				break
			var j := s.find(b, i + 1)
			if j < 0:
				s = s.substr(0, i)
				break
			s = s.substr(0, i) + s.substr(j + 1)
	for ch in [" ", "　", "_", "-", "·", "."]:
		s = s.replace(ch, "")
	return s


## 在 wwwroot/<survivors|hunters>/ 下按名字找目录：精确 → 归一化相等 → 包含关系最长匹配
func _resolve_char_dir(type_dir: String, nm: String) -> Dictionary:
	var base := character_model_root.path_join(type_dir)
	if nm != "" and DirAccess.dir_exists_absolute(base.path_join(nm)):
		return {"dir": base.path_join(nm), "name": nm}
	var want := _norm_char(nm)
	if want == "":
		return {}
	var da := DirAccess.open(base)
	if da == null:
		return {}
	var best := ""
	var best_name := ""
	var best_score := 0
	for d in da.get_directories():
		var k := _norm_char(d)
		if k == want:
			return {"dir": base.path_join(d), "name": d}
		var hit := k.contains(want) or want.contains(k)
		if hit:
			var score := mini(k.length(), want.length())
			if score > best_score:
				best_score = score
				best = d
				best_name = d
	if best != "":
		return {"dir": base.path_join(best), "name": best_name}
	return {}


func _cottage_spawn_char(key: String, type_dir: String, nm: String) -> bool:
	var hit := _resolve_char_dir(type_dir, nm)
	if hit.is_empty():
		push_warning("[stage] 找不到人物模型目录: %s/%s（模型库=%s）" % [type_dir, nm, character_model_root])
		_char_status[key] = "%s ✗" % nm
		return false
	var dir: String = hit["dir"]
	var real_name: String = hit["name"]
	var path := dir.path_join(real_name + ".gltf")
	if not FileAccess.file_exists(path):
		path = dir.path_join(real_name + ".glb")
		if not FileAccess.file_exists(path):
			# 目录里换过文件名：抓第一个 gltf/glb
			var found := ""
			var d2 := DirAccess.open(dir)
			if d2 != null:
				for f in d2.get_files():
					var lf := f.to_lower()
					if lf.ends_with(".gltf") or lf.ends_with(".glb"):
						found = f
						break
			if found == "":
				push_warning("[stage] 模型目录里没有 gltf/glb: %s" % dir)
				_char_status[key] = "%s ✗(空目录)" % nm
				return false
			path = dir.path_join(found)
			real_name = found.get_basename()
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var err := doc.append_from_file(path, st, 0, dir)
	if err != OK:
		push_warning("[stage] 人物模型解析失败 %s err=%d" % [path, err])
		_char_status[key] = "%s ✗(解析失败)" % nm
		return false
	var inst := doc.generate_scene(st) as Node3D
	if inst == null:
		_char_status[key] = "%s ✗(场景为空)" % nm
		return false
	var holder := Node3D.new()
	holder.name = "CHAR_" + key + "_" + real_name
	_cottage_chars_root.add_child(holder)
	holder.add_child(inst)
	# 播模型自带的第一段动画（待机）
	for apn in inst.find_children("*", "AnimationPlayer", true, false):
		var ap := apn as AnimationPlayer
		var list := ap.get_animation_list()
		if list.size() > 0:
			var anim := ap.get_animation(list[0])
			if anim != null:
				anim.loop_mode = Animation.LOOP_LINEAR
			ap.play(list[0])
		break
	_cottage_chars[key] = holder
	_cottage_names[key] = real_name
	_char_status[key] = "%s ✓" % real_name if real_name == nm else "%s→%s ✓" % [nm, real_name]
	_fit_cottage_char(holder, inst, key)
	return true


## 脚底贴地：这批 gltf 的顶点在骨空间，骨头最低点不是鞋底（鞋底比脚踝骨还低），
## 之前用「骨架包围盒底 + 固定 y=0.15」→ 实测人物浮在地面上 0.17m（`_dev/ground_probe.gd`：
## 场地草地 y≈-0.026，石墙外的路上 y≈0.112）。现在改成：
##   1) ModelFit.visual_bounds() 做 CPU 蒙皮，量出真正的“渲染包围盒”（含鞋底/头顶）；
##   2) 用地面高度网格（Base_Soil 顶点投到 0.5m 格子）取该站位的地面 y；
##   3) scale 后把包围盒最低点精确落到地面，XZ 中心对准锚点。
const GROUND_CELL := 0.5
var _ground_cells: Dictionary = {}


## 只取 Base_Soil（草地/土壤）网格的顶点，按 0.5m 格子记录最高点 → 地面高度图
func _build_ground_cells() -> void:
	_ground_cells.clear()
	if _stage_root == null:
		return
	var n_mesh := 0
	var n_vert := 0
	for mi in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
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
		n_mesh += 1
		var xf := m.global_transform
		for s in range(m.mesh.get_surface_count()):
			var arr := m.mesh.surface_get_arrays(s)
			var verts = arr[Mesh.ARRAY_VERTEX]
			if verts == null:
				continue
			for v in verts:
				var wp: Vector3 = xf * (v as Vector3)
				var kk := Vector2i(floori(wp.x / GROUND_CELL), floori(wp.z / GROUND_CELL))
				if not _ground_cells.has(kk) or float(_ground_cells[kk]) < wp.y:
					_ground_cells[kk] = wp.y
				n_vert += 1
	print("[stage] cottage 地面高度图：%d 个土壤网格 / %d 顶点 → %d 格" % [n_mesh, n_vert, _ground_cells.size()])


## 取 (x,z) 处地面高度：邻域 9 格的最高值（宁可略高一点也不要陷进草里）
func _ground_at(x: float, z: float) -> float:
	if _ground_cells.is_empty():
		return 0.0
	var cx := floori(x / GROUND_CELL)
	var cz := floori(z / GROUND_CELL)
	var best := -1e9
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var kk := Vector2i(cx + dx, cz + dz)
			if _ground_cells.has(kk):
				best = maxf(best, float(_ground_cells[kk]))
	return best if best > -1e8 else 0.0


func _fit_cottage_char(holder: Node3D, inst: Node3D, key: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_instance_valid(holder):
		return
	# 主骨架 = 骨头最多的那个（这些模型还带独立小骨架做手持道具，量身高要排除）
	var main_skel: Skeleton3D = null
	for sk in inst.find_children("*", "Skeleton3D", true, false):
		var sk3 := sk as Skeleton3D
		if main_skel == null or sk3.get_bone_count() > main_skel.get_bone_count():
			main_skel = sk3
	var bmin := Vector3(1e9, 1e9, 1e9)
	var bmax := Vector3(-1e9, -1e9, -1e9)
	var has := false
	if main_skel != null:
		var vb: Dictionary = ModelFit.visual_bounds(inst, main_skel, 3, true)
		if not vb.is_empty():
			bmin = vb["min"]
			bmax = vb["max"]
			has = true
	if not has:
		# 退路：骨架骨头包围盒（旧做法）
		for sk in inst.find_children("*", "Skeleton3D", true, false):
			var sk3 := sk as Skeleton3D
			for bi in range(sk3.get_bone_count()):
				var wp: Vector3 = sk3.global_transform * sk3.get_bone_global_pose(bi).origin
				bmin = bmin.min(wp)
				bmax = bmax.max(wp)
				has = true
	if not has or (bmax.y - bmin.y) < 0.01:
		return
	var target_h: float = _cu_height(key)
	var anchor: Vector3 = COTTAGE_ANCHORS.get(key, Vector3(0.5, 0.15, -1.0))
	var vis_h := bmax.y - bmin.y
	var sc := target_h / vis_h
	# 统一面向观众区（+Z 侧），左右两端朝中间收一点，避免侧脸/背面
	# 模型默认面向 -Z：转过 π 才朝 +Z，再按站位做小角度内收
	var face := Vector3(0.15, 0.0, 4.20)
	var d := face - Vector3(anchor.x, 0.0, anchor.z)
	var yaw := atan2(d.x, d.z) + PI
	holder.scale = Vector3(sc, sc, sc)
	holder.rotation.y = yaw
	# 中心点绕 Y 转过的偏移（缩放后再转）
	var c3 := (bmin + bmax) * 0.5 * sc
	var rc: Vector3 = Basis(Vector3.UP, yaw) * c3
	var ground := _ground_at(anchor.x, anchor.z)
	holder.position = Vector3(anchor.x - rc.x, ground - bmin.y * sc, anchor.z - rc.z)
	var feet := holder.position.y + bmin.y * sc
	print("[stage] cottage char %s/%s 视觉身高=%.3fm -> scale=%.2f 站位=(%.2f, %.2f) 地面=%.3f 脚底=%.3f 间隙=%+.3f" % [
		key, holder.name, vis_h, sc, anchor.x, anchor.z, ground, feet, feet - ground])


func _cli_no_cabins() -> bool:
	return OS.get_cmdline_user_args().has("--no-cabins")


# ---------------------------------------------------------------- 新版宿主桥（NeoBPSys.AwAUI）
## 新版宿主是 Native AOT，不再加载 WPF 插件，但它自带 Web Renderer：
##   ws://127.0.0.1:<port>/ws  ← {"type":"page.attach","fullWindowType":"BpWindow"}
##   ← snapshot.payload.Values（2.5MB JSON）里：
##       CurrentGame.SurPlayerList[0..3].Character.BigImage → …/surBig/园丁.png
##       CurrentGame.HunPlayer.Character.BigImage           → …/hunBig/厂长.png
## 角色名就在图片 basename 上。snapshot 有 2.5MB，不做整包 JSON 解析，直接找 5 个键再读到引号。
var _neobp_ws: WebSocketPeer = null
var _neobp_attached := false
var _neobp_retry := 0.0
var _neobp_sig := ""
var _neobp_msgs := 0
var _neobp_live_port := 0
var _neobp_live_hint := 0
var _neobp_last_error := ""
var _neobp_scan_cd := 0.0
## 旧插件（BpBridge）通过 IPC 推过选人：说明是旧宿主，不需要 Web 推流桥
var _neobp_ipc_picks := 0


func _neobp_start() -> void:
	if not neobp_enable:
		print("[stage] neobp 桥关闭（--neobp off）")
		return
	_neobp_connect()


func _neobp_connect() -> void:
	if _neobp_ws != null:
		_neobp_ws.close()
		_neobp_ws = null
	# 先找端口：宿主「Web 推流」端口可改，找不到配置端口就扫一段
	if not _neobp_find_port():
		_neobp_last_error = "宿主 Web 推流没开（前台管理 → Web 推流 → 启动）"
		_neobp_retry = 0.0
		return
	_neobp_ws = WebSocketPeer.new()
	# 宿主的 bootstrap.replace 单包 9.6MB、snapshot 2.5MB，默认 64KB 入站缓冲会直接断开
	_neobp_ws.inbound_buffer_size = 33554432
	_neobp_ws.outbound_buffer_size = 1048576
	_neobp_ws.max_queued_packets = 64
	# 4.8 的 connect_to_url 只吃 (url[, tls])，自定义头走 handshake_headers
	if "handshake_headers" in _neobp_ws:
		_neobp_ws.set("handshake_headers", PackedStringArray(["Origin: http://127.0.0.1:%d" % _neobp_live_port]))
	var err := _neobp_ws.connect_to_url("ws://127.0.0.1:%d/ws" % _neobp_live_port)
	_neobp_attached = false
	_neobp_retry = 0.0
	_neobp_last_error = "" if err == OK else ("WS 连接失败 err=%d" % err)
	print("[stage] neobp 连接 ws://127.0.0.1:%d/ws err=%d" % [_neobp_live_port, err])


## 探测端口：上次的端口 → 配置端口 → 扫 19527..19600（扫描有 12s 冷却，别每 3s 卡一次）
func _neobp_find_port() -> bool:
	if _neobp_live_port > 0 and _neobp_probe_port(_neobp_live_port):
		return true
	_neobp_live_port = 0
	if _neobp_scan_cd > 0.0:
		if _neobp_probe_port(neobp_port):
			_neobp_live_port = neobp_port
			return true
		return false
	_neobp_scan_cd = 12.0
	var ports: Array = [neobp_port]
	for p in range(19527, 19601):
		if not ports.has(p):
			ports.append(p)
	for p in ports:
		if _neobp_probe_port(p):
			_neobp_live_port = p
			print("[stage] neobp 自动发现 Web 推流端口 %d" % p)
			return true
	return false


func _neobp_probe_port(p: int) -> bool:
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host("127.0.0.1", p) != OK:
		return false
	var guard := 0
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING and guard < 15:
		tcp.poll()
		OS.delay_msec(4)
		guard += 1
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		tcp.disconnect_from_host()
		return false
	tcp.put_data("GET /api/windows HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n".to_utf8_buffer())
	var buf := ""
	guard = 0
	while guard < 25:
		tcp.poll()
		var avail := tcp.get_available_bytes()
		if avail > 0:
			buf += tcp.get_utf8_string(avail)
			if buf.length() >= 15:
				break
		OS.delay_msec(4)
		guard += 1
	tcp.disconnect_from_host()
	return buf.begins_with("HTTP/1.0 200") or buf.begins_with("HTTP/1.1 200")


func _neobp_tick(delta: float) -> void:
	if not neobp_enable:
		return
	if _neobp_scan_cd > 0.0:
		_neobp_scan_cd -= delta
	if _neobp_ws == null:
		if (_neobp_ipc_picks > 0 or _peers.size() > 0) and _neobp_msgs == 0:
			# 旧宿主：插件的 BpBridge 已经通过 IPC 推选人，不用再找 Web 推流
			_neobp_last_error = ""
			return
		_neobp_retry += delta
		if _neobp_retry > 3.0:
			_neobp_connect()
		return
	_neobp_ws.poll()
	var st := _neobp_ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if not _neobp_attached:
			_neobp_ws.send_text(JSON.stringify({"type": "page.attach", "fullWindowType": "BpWindow"}))
			_neobp_attached = true
			print("[stage] neobp 已 attach BpWindow（等 snapshot）")
		while _neobp_ws.get_available_packet_count() > 0:
			var txt := _neobp_ws.get_packet().get_string_from_utf8()
			if txt.length() > 200 and txt.find("\"type\":\"snapshot\"") >= 0:
				_neobp_on_snapshot(txt)
	elif st == WebSocketPeer.STATE_CLOSED or st == WebSocketPeer.STATE_CLOSING:
		_neobp_retry += delta
		if _neobp_retry > 3.0:
			print("[stage] neobp 断开，重连…")
			_neobp_connect()


## 从 snapshot 文本里取某个绑定路径当前值（没有/为 null 返回空串）
func _neobp_value_of(text: String, key: String) -> String:
	var i := text.find("\"" + key + "\"")
	if i < 0:
		return ""
	var j := text.find("\"Value\":", i)
	if j < 0:
		return ""
	j += 8
	while j < text.length() and (text[j] == " " or text[j] == "\n" or text[j] == "\t"):
		j += 1
	if j >= text.length() or text[j] != "\"":
		return ""   # null
	var e := j + 1
	while e < text.length():
		if text[e] == "\"" and text[e - 1] != "\\":
			break
		e += 1
	return text.substr(j + 1, e - j - 1)


## …/surBig/园丁.png → 园丁
func _neobp_char_from_path(url: String) -> String:
	if url.is_empty():
		return ""
	var s := url
	var q := s.find("?")
	if q > 0:
		s = s.substr(0, q)
	s = s.rstrip("/")
	var slash := s.rfind("/")
	if slash >= 0:
		s = s.substr(slash + 1)
	s = s.uri_decode()
	var dot := s.rfind(".")
	if dot > 0:
		var ext := s.substr(dot + 1).to_lower()
		if ext in ["png", "jpg", "jpeg", "webp", "svg", "bmp"]:
			s = s.substr(0, dot)
	return s.strip_edges()


func _neobp_on_snapshot(text: String) -> void:
	_neobp_msgs += 1
	var hunter := _neobp_char_from_path(_neobp_value_of(text, "CurrentGame.HunPlayer.Character.BigImage"))
	var surv: Array = []
	for i in range(4):
		surv.append(_neobp_char_from_path(_neobp_value_of(
			text, "CurrentGame.SurPlayerList[%d].Character.BigImage" % i)))
	var sig := hunter + "|" + "|".join(surv)
	if sig == _neobp_sig:
		return
	_neobp_sig = sig
	if _neobp_msgs <= 3 or hunter != "" or String(surv[0]) != "":
		print("[stage] neobp snapshot #%d → hunter=%s survivors=%s" % [_neobp_msgs, hunter, str(surv)])
	if scene_profile == "cottage":
		_cottage_apply_picks({"hunter": hunter, "survivors": surv})


# ---------------------------------------------------------------- 左上角状态条（排查用）
var _hud_label: Label = null
var _hud_t := 0.0


func _build_hud() -> void:
	if not hud_enabled:
		return
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	layer.layer = 98
	add_child(layer)
	# 中文字体：默认字体没有 CJK，用系统字体（雅黑/黑体）
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Noto Sans CJK SC"])
	sf.allow_system_fallback = true
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.42)
	bg.position = Vector2(14, 12)
	bg.size = Vector2(830, 104)
	layer.add_child(bg)
	_hud_label = Label.new()
	_hud_label.position = Vector2(24, 18)
	_hud_label.add_theme_font_override("font", sf)
	_hud_label.add_theme_font_size_override("font_size", 17)
	_hud_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.94))
	_hud_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_hud_label.add_theme_constant_override("shadow_offset_x", 1)
	_hud_label.add_theme_constant_override("shadow_offset_y", 1)
	_hud_label.text = "3DBP 舞台 · 正在连接宿主的 Web 推流…"
	layer.add_child(_hud_label)


func _hud_tick(delta: float) -> void:
	if _hud_label == null:
		return
	_hud_t += delta
	if _hud_t < 0.3:
		return
	_hud_t = 0.0
	var conn := "未连接"
	if _neobp_ws != null:
		match _neobp_ws.get_ready_state():
			WebSocketPeer.STATE_OPEN:
				conn = "已连接 :%d  snapshot×%d" % [_neobp_live_port, _neobp_msgs]
			WebSocketPeer.STATE_CONNECTING:
				conn = "连接中 :%d" % _neobp_live_port
			_:
				conn = _neobp_last_error if _neobp_last_error != "" else "已断开，3s 后重连"
	elif _neobp_ipc_picks > 0 or _peers.size() > 0:
		conn = "旧插件 IPC（已连上，选人自动来）"
	elif _neobp_last_error != "":
		conn = _neobp_last_error
	var picked: Array = []
	var models: Array = []
	for k in COTTAGE_KEYS:
		if _cottage_names.has(k):
			picked.append(String(_cottage_names[k]))
		if _char_status.has(k):
			models.append(String(_char_status[k]))
	_hud_label.text = "3DBP 舞台   neobp: %s\n选人 %d/5：%s\n模型：%s" % [
		conn, picked.size(), " ".join(picked) if not picked.is_empty() else "-",
		"  ".join(models) if not models.is_empty() else "-"]


## 命令行覆盖：godot --path . -- --gain 0.05 --fog 0.05 --cam CAM_FinalWide --director off --auto-picks
func _apply_overrides() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var has_next := i + 1 < args.size()
		match args[i]:
			"--gain":
				if has_next:
					light_gain = float(args[i + 1])
					i += 1
			"--fog":
				if has_next:
					volumetric_fog_density = float(args[i + 1])
					i += 1
			"--exposure":
				if has_next:
					exposure = float(args[i + 1])
					i += 1
			"--cam":
				if has_next:
					default_camera = args[i + 1]
					i += 1
			"--director":
				if has_next:
					auto_director = args[i + 1].to_lower() != "off" and args[i + 1] != "0" and args[i + 1] != "false"
					i += 1
			"--auto-picks", "--demo-picks":
				_cli_auto_picks = true
			"--cu":
				# 调试：锁定某一档小屋镜头（porch / three_quarter / door / group / s0..s3 / hunter）
				if has_next:
					_cu_force = args[i + 1]
					i += 1
			"--char-height":
				if has_next:
					cottage_char_height = float(args[i + 1])
					i += 1
			"--wind":
				# --wind off / --wind 1.4（直接给强度）
				if has_next:
					var v := args[i + 1].to_lower()
					if v == "off" or v == "0" or v == "false":
						wind_enabled = false
					else:
						wind_enabled = true
						wind_strength = maxf(float(args[i + 1]), 0.0)
					i += 1
			"--tonemap":
				if has_next:
					var tv := args[i + 1].to_lower()
					tonemap_mode_name = tv if (tv == "linear" or tv == "agx") else "aces"
					i += 1
			"--wind-speed":
				if has_next:
					wind_speed = maxf(float(args[i + 1]), 0.0)
					i += 1
			"--neobp":
				if has_next:
					var v2 := args[i + 1].to_lower()
					neobp_enable = not (v2 == "off" or v2 == "0" or v2 == "false")
					i += 1
			"--neobp-port":
				if has_next:
					neobp_port = int(args[i + 1])
					i += 1
			"--tv-obs":
				# --tv-obs 或 --tv-obs off
				tv_obs_ws = true
				if has_next:
					var vo := args[i + 1].to_lower()
					if vo == "off" or vo == "0" or vo == "false" or vo == "on" or vo == "1" or vo == "true":
						tv_obs_ws = not (vo == "off" or vo == "0" or vo == "false")
						i += 1
			"--hud":
				if has_next:
					var hv := args[i + 1].to_lower()
					hud_enabled = not (hv == "off" or hv == "0" or hv == "false")
					i += 1
			"--ipc-port":
				if has_next:
					ipc_port = int(args[i + 1])
					i += 1
			"--no-coaches":
				_cli_no_coaches = true
			"--timescale":
				if has_next:
					Engine.time_scale = maxf(0.05, float(args[i + 1]))
					i += 1
			"--force-shot":
				if has_next:
					_cli_force_shot = args[i + 1]
					i += 1
			"--force-at":
				if has_next:
					_cli_force_at = float(args[i + 1])
					i += 1
			"--eye":
				if has_next:
					_cli_eye = args[i + 1]
					i += 1
			"--look":
				if has_next:
					_cli_look = args[i + 1]
					i += 1
			"--fov":
				if has_next:
					_cli_fov = float(args[i + 1])
					i += 1
			"--light-show":
				if has_next:
					var v := args[i + 1].to_lower()
					_cli_light_show = not (v == "off" or v == "0" or v == "false")
					i += 1
			"--tour":
				if has_next:
					_cli_tour_dir = args[i + 1]
					i += 1
			"--quit-sim":
				if has_next:
					_cli_quit_sim = float(args[i + 1])
					i += 1
			"--profile":
				if has_next:
					scene_profile = args[i + 1].to_lower()
					i += 1
		i += 1
	# 按档案把资源路径/默认机位对齐（命令行 --profile 可覆盖 Stage.tscn 的默认值）
	if scene_profile == "arena":
		if glb_path.ends_with("medieval_cottage.glb"):
			glb_path = "res://assets/rfs_arena.glb"
		if cameras_json.ends_with("medieval_cameras.json"):
			cameras_json = "res://assets/cameras.json"
		if default_camera == "封面摄像机":
			default_camera = "CAM_FinalWide"
	elif scene_profile == "cottage":
		if glb_path.ends_with("rfs_arena.glb") or glb_path.ends_with("rfs_stage_shell.glb"):
			glb_path = "res://assets/medieval_cottage.glb"
		if cameras_json == "res://assets/cameras.json":
			cameras_json = cottage_cameras_json
		if default_camera.begins_with("CAM_"):
			default_camera = "封面摄像机"


static func _parse_vec3(text: String, fallback: Vector3) -> Vector3:
	var parts := text.split(",")
	if parts.size() < 3:
		return fallback
	return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))


## 无人值守截图：godot --path . -- --shot <out.png> [等待帧数]
func _maybe_shot() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--shot")
	if i == -1 or i + 1 >= args.size():
		return
	var out_path: String = args[i + 1]
	var wait_frames := 40
	if i + 2 < args.size() and args[i + 2].is_valid_int():
		wait_frames = int(args[i + 2])
	for _f in wait_frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(out_path)
	print("[stage] fps=%.1f" % Engine.get_frames_per_second())
	print("[stage] shot -> %s err=%d size=%dx%d sim=%.2f director=%s" % [out_path, err, img.get_width(), img.get_height(), _sim_t, _director.debug_state() if _director else "-"])
	if scene_profile == "cottage":
		print("[stage] cottage cam %s" % _cu_debug())
	get_tree().quit()


func _cu_debug() -> String:
	return "shot=%s t=%.2f pos=%s look=%s fov=%.1f chars=%s" % [
		String(_cu_shot.get("kind", "-")), _cu_t,
		str(_cam.global_position.snapped(Vector3.ONE * 0.01)),
		str(_cu_look.snapped(Vector3.ONE * 0.01)), _cam.fov, str(_cottage_chars.keys())]


# ---------------------------------------------------------------- 场景
func _load_stage() -> void:
	if not ResourceLoader.exists(glb_path):
		push_warning("[stage] 找不到 %s，先用占位地面启动" % glb_path)
		_stage_root = Node3D.new()
		var floor_mesh := MeshInstance3D.new()
		floor_mesh.mesh = PlaneMesh.new()
		_stage_root.add_child(floor_mesh)
		add_child(_stage_root)
		return
	var res := load(glb_path)
	if res is PackedScene:
		_stage_root = res.instantiate()
	else:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var err := doc.append_from_file(ProjectSettings.globalize_path(glb_path), state)
		if err != OK:
			push_error("[stage] GLB 解析失败: %s" % err)
			return
		_stage_root = doc.generate_scene(state) as Node3D
	add_child(_stage_root)
	print("[stage] 场景已载入：%s" % glb_path)


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.015, 0.016, 0.02)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.30, 0.36, 0.48)
	_env.ambient_light_energy = 0.10
	if ClassDB.class_has_integer_constant("Environment", "TONE_MAPPER_AGX"):
		_env.tonemap_mode = ClassDB.class_get_integer_constant("Environment", "TONE_MAPPER_AGX")
	else:
		_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = exposure
	_cur_exposure = exposure
	_env.glow_enabled = true
	_env.glow_intensity = 0.38
	_env.glow_bloom = 0.05
	_env.glow_hdr_threshold = 0.9
	_env.ssao_enabled = true
	_env.ssao_intensity = 1.6
	_env.ssr_enabled = true
	_env.ssr_max_steps = 48
	_env.volumetric_fog_enabled = true
	_env.volumetric_fog_density = volumetric_fog_density
	_env.volumetric_fog_albedo = Color(0.55, 0.62, 0.78)
	_env.volumetric_fog_anisotropy = 0.35
	_env.volumetric_fog_length = 120.0
	we.environment = _env
	add_child(we)


## 场景大屏 / 选手席外屏 / 下面大屏幕的实时动画（流光/波浪/频谱/跑马灯/像素点阵）
func _build_screens() -> void:
	if _stage_root == null:
		return
	var ss := preload("res://scripts/screen_show.gd").new()
	ss.name = "ScreenShow"
	add_child(ss)
	ss.build(_stage_root)
	_screens = ss


## 选手席桌子的贴图是内嵌在 rfs_arena.glb 里的（bufferView），改外部 PNG 不会生效。
## 这里在运行时用「全新深色材质」整体替换桌面碳纤维 / 金属框架 / 椅子铝合金的表面材质，
## 去掉 GLB 自带的清漆（clearcoat roughness 0.08 把强灯反射成“发白”）与高光。
func _fix_desk_materials() -> void:
	if _stage_root == null:
		return
	var carbon_tex: Texture2D = load("res://assets/desk_carbon_dark.png")
	var metal_tex: Texture2D = load("res://assets/desk_metal_dark.png")
	var count := 0
	for mi in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		for i in range(m.mesh.get_surface_count()):
			var mat := m.get_active_material(i)
			if mat == null or not (mat is StandardMaterial3D):
				continue
			var nm: String = mat.resource_name
			if nm == "MAT_Desk_Carbon":
				var nc := StandardMaterial3D.new()
				if carbon_tex != null:
					nc.albedo_texture = carbon_tex
				nc.albedo_color = Color(0.75, 0.75, 0.78)
				nc.metallic = 0.1
				nc.roughness = 0.82
				nc.specular = 0.0
				m.set_surface_override_material(i, nc)
				count += 1
			elif nm == "MAT_Desk_FrameMetal":
				var nf := StandardMaterial3D.new()
				if metal_tex != null:
					nf.albedo_texture = metal_tex
				nf.albedo_color = Color(0.75, 0.75, 0.78)
				nf.metallic = 0.15
				nf.roughness = 0.85
				nf.specular = 0.0
				m.set_surface_override_material(i, nf)
				count += 1
			elif nm == "CHR_AluMetal":
				# 电竞椅的亮银铝合金框架，压成深枪色，避免反光发白
				var na := StandardMaterial3D.new()
				na.albedo_color = Color(0.2, 0.2, 0.22)
				na.metallic = 0.85
				na.roughness = 0.35
				na.specular = 0.0
				m.set_surface_override_material(i, na)
				count += 1
	print("[desk] desk surfaces darkened:", count)


func _build_audience() -> void:
	if _stage_root == null:
		return
	var crowd := AudienceCrowd.new()
	crowd.name = "AudienceCrowd"
	add_child(crowd)
	_crowd = crowd
	crowd.build(_stage_root, 0.5)


func _build_cabins() -> void:
	_cabins = CabinManager.new()
	_cabins.name = "CabinManager"
	add_child(_cabins)
	_cabins.build(_stage_root)


func _build_stations_and_props() -> void:
	_props_root = Node3D.new()
	_props_root.name = "DeskProps"
	add_child(_props_root)
	for idx in range(STATION_DEFS.size()):
		var def: Dictionary = STATION_DEFS[idx]
		var seat: Vector3 = def["seat_pos"]
		var yaw: float = def["seat_yaw"]
		var d := Vector3(sin(yaw), 0.0, cos(yaw)).normalized()
		var r := Vector3.UP.cross(d).normalized()
		var phone_anchor := Vector3(seat.x + d.x * 0.56 + r.x * 0.20, 1.615, seat.z + d.z * 0.56 + r.z * 0.20)
		var fan_anchor := Vector3(seat.x + d.x * 0.64 - r.x * 0.25, 1.615, seat.z + d.z * 0.64 - r.z * 0.25)
		var prof: Dictionary = CharActor.PROFILES.get(def["style"], CharActor.PROFILES["garden"])
		var accent: Color = prof.get("accent", Color(0.2, 0.78, 1.0))
		var ui := PhoneUI.new()
		ui.name = "PhoneUI_%d" % idx
		ui.accent = accent
		_props_root.add_child(ui)
		var ui_tex: Texture2D = ui.get_texture() if ui.has_method("get_texture") else null
		var dprops := DeskProps.new()
		dprops.name = "Props_%d" % idx
		_props_root.add_child(dprops)
		dprops.build(idx, yaw, fan_anchor, phone_anchor, ui_tex, accent)
		var chair: Node3D = null
		if _stage_root != null:
			var cn := _stage_root.find_child(String(def["chair"]), true, false)
			if cn is Node3D:
				chair = cn as Node3D
			if chair == null:
				push_warning("[stage] 找不到椅子节点 %s" % def["chair"])
		var st := def.duplicate(true)
		st["chair_node"] = chair
		st["chair_home_xf"] = chair.global_transform if chair != null else Transform3D.IDENTITY
		st["props"] = dprops
		st["phone_world"] = phone_anchor
		st["fan_world"] = fan_anchor
		st["ui_tex"] = ui_tex
		_stations.append(st)
		print("[stage] station %d %s chair=%s fan=%s phone=%s" % [idx, def["chair"], str(chair != null), str(fan_anchor.snapped(Vector3.ONE * 0.01)), str(phone_anchor.snapped(Vector3.ONE * 0.01))])


# ---------------------------------------------------------------- 机位
func _load_cameras() -> void:
	_cam = Camera3D.new()
	_cam.name = "StageCamera"
	_cam.near = 0.05
	_cam.far = 600.0
	_cam.current = true
	# 相机属性：远景轻微景深（近处的屋墙/人物实，远山/树林虚），不做自动曝光（保持标定曝光）
	var ca := CameraAttributesPractical.new()
	ca.dof_blur_far_enabled = cottage_dof
	ca.dof_blur_far_distance = 18.0
	ca.dof_blur_far_transition = 22.0
	ca.dof_blur_amount = 0.045
	ca.auto_exposure_enabled = false
	_cam.attributes = ca
	add_child(_cam)
	if not FileAccess.file_exists(cameras_json):
		push_warning("[stage] 缺 cameras.json，用默认机位")
		_presets["default"] = {"xf": Transform3D(Basis(), Vector3(0, 12, 30)), "fov": 60.0}
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(cameras_json))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[stage] cameras.json 解析失败")
		return
	var data: Dictionary = parsed
	for c in data.get("cameras", []):
		_presets[c["name"]] = {"xf": _to_transform(c), "fov": float(c.get("fov_y_deg", 60.0))}
	if _presets.is_empty():
		_presets["default"] = {"xf": Transform3D(Basis(), Vector3(0, 12, 30)), "fov": 60.0}


static func _to_transform(c: Dictionary) -> Transform3D:
	var p: Array = c["position"]
	var pos := Vector3(p[0], p[1], p[2])
	if c.has("forward") and c.has("up"):
		var f: Array = c["forward"]
		var u: Array = c["up"]
		var fwd := Vector3(f[0], f[1], f[2]).normalized()
		var up := Vector3(u[0], u[1], u[2]).normalized()
		var z := -fwd
		var x := up.cross(z).normalized()
		var y := z.cross(x).normalized()
		return Transform3D(Basis(x, y, z), pos)
	var q: Array = c["quaternion"]
	var quat := Quaternion(q[1], q[2], q[3], q[0])
	return Transform3D(Basis(quat), pos)


func goto_camera(preset: String, instant := false) -> bool:
	if not _presets.has(preset):
		push_warning("[stage] 无机位 %s" % preset)
		return false
	var p: Dictionary = _presets[preset]
	# 12-29 镜头整体调整：拉远 1.667 倍 + 下移 30% 高度（从机位朝向反推注视点再套变换）
	var __zeye: Vector3 = p["xf"].origin
	var __zdir: Vector3 = -p["xf"].basis.z
	var __zfov: float = float(p["fov"])
	var __zlook0: Vector3 = __zeye + __zdir * 10.0
	var __zd: Vector3 = __zeye - __zlook0
	var __zdy: float = __zeye.y * 0.3
	var __zshift: Vector3 = Vector3(0.0, __zdy, 0.0)
	var __zpos: Vector3 = __zlook0 + __zd * 1.66666667 - __zshift
	var __zlook: Vector3 = __zlook0 - __zshift
	var __zxf: Transform3D = Transform3D(p["xf"].basis, __zpos)
	if _tween and _tween.is_valid():
		_tween.kill()
	_cam.fov = __zfov
	if instant:
		_cam.global_transform = __zxf
	else:
		_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_tween.tween_property(_cam, "global_transform", __zxf, blend_seconds)
		_tween.parallel().tween_property(_cam, "fov", __zfov, blend_seconds)
	return true


func camera_names() -> Array:
	return _presets.keys()


func _setup_director() -> void:
	_director = CamDirector.new()
	_director.name = "CamDirector"
	add_child(_director)
	_director.configure(_cam, _presets)
	_director.show_center = STAGE_CENTER
	_director.enabled = auto_director


# ---------------------------------------------------------------- 动态灯（原有 97 盏）
func _load_lights() -> void:
	if not FileAccess.file_exists(lights_json):
		push_warning("[stage] 缺 lights.json，跳过动态灯")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(lights_json))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[stage] lights.json 解析失败")
		return
	var data: Dictionary = parsed
	var n := 0
	var n_dyn := 0
	var items: Array = []
	for L in data.get("lights", []):
		var is_dyn := _is_dynamic(L["name"])
		if not is_dyn and not load_all_lights:
			continue
		var node: Light3D
		match L["light_type"]:
			"SPOT":
				var s := SpotLight3D.new()
				s.spot_range = 90.0
				s.spot_angle = clampf(float(L.get("spot_size_deg", 25.0)) * 0.5, 1.0, 89.0)
				s.spot_angle_attenuation = 0.65
				node = s
			"AREA":
				var o := OmniLight3D.new()
				o.omni_range = 45.0
				node = o
			_:
				var o2 := OmniLight3D.new()
				o2.omni_range = 45.0
				node = o2
		node.name = String(L["name"]).replace(".", "_")
		node.transform = _to_transform(L)
		var c: Array = L["color"]
		node.light_color = Color(c[0], c[1], c[2])
		node.light_energy = float(L["energy_w"]) * light_gain
		node.set_meta("base_energy", node.light_energy)
		node.set_meta("dynamic", is_dyn)
		node.light_volumetric_fog_energy = 1.0
		node.shadow_enabled = false
		add_child(node)
		n += 1
		if is_dyn:
			n_dyn += 1
		var lp: Array = L.get("position", [0.0, 0.0, 0.0])
		var base_pos := Vector3(float(lp[0]), float(lp[1]), float(lp[2]))
		items.append({
			"node": node, "name": String(L["name"]), "pos0": base_pos,
			"e0": node.light_energy, "c0": node.light_color,
			"placeholder": base_pos.length() < 0.05, "type": String(L["light_type"]),
		})
	print("[stage] 灯光 %d / %d（其中可动 %d）" % [n, data.get("lights", []).size(), n_dyn])
	if not items.is_empty():
		_venue = VenueLights.new()
		_venue.name = "VenueLightShow"
		add_child(_venue)
		_venue.bind(items, Callable())
		_venue.enabled = _cli_light_show
		_venue.set_actors(_actors)


func _is_dynamic(light_name: String) -> bool:
	for p in dynamic_prefixes:
		if light_name.begins_with(p):
			return true
	return false


func set_light_color(prefix: String, col: Color) -> void:
	if prefix.is_empty():
		return
	for child in get_children():
		if child is Light3D and String(child.name).begins_with(prefix):
			(child as Light3D).light_color = col


func set_light_energy_scale(scale: float) -> void:
	for child in get_children():
		if child is Light3D and child.has_meta("base_energy"):
			(child as Light3D).light_energy = float(child.get_meta("base_energy")) * scale


# ---------------------------------------------------------------- 队伍色
const TINT_MAT_HINTS := ["LED", "Pixel", "Screen", "PixelLight", "Emission"]

func set_team_tint(hex_a: String, hex_b: String) -> void:
	_tint = Color(hex_a)
	if _stage_root == null:
		return
	var a := Color(hex_a)
	var b := Color(hex_b)
	var idx := 0
	for mi in _stage_root.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		for i in range(mesh_inst.mesh.get_surface_count()):
			var mat := mesh_inst.get_active_material(i)
			if not (mat is StandardMaterial3D):
				continue
			var mname := mat.resource_name.to_upper()
			var hit := false
			for hint in TINT_MAT_HINTS:
				if mname.contains(hint.to_upper()):
					hit = true
					break
			if hit:
				(mat as StandardMaterial3D).albedo_color = a if idx % 2 == 0 else b
				idx += 1


func apply_raw_tint(v: float) -> void:
	# 外部曝光倍率（IPC exposure）：与自动特写减光相乘
	_expo_scale = v
	if _env:
		_env.tonemap_exposure = maxf(0.05, _cur_exposure) * _expo_scale


# ---------------------------------------------------------------- IPC
func _start_ipc() -> void:
	_server = TCPServer.new()
	var err := _server.listen(ipc_port, "127.0.0.1")
	if err != OK:
		push_warning("[stage] IPC 端口 %d 占用，改用 45701" % ipc_port)
		ipc_port = 45701
		_server.listen(ipc_port, "127.0.0.1")
	print("[stage] IPC listening 127.0.0.1:%d" % ipc_port)


func _process(delta: float) -> void:
	_sim_t += delta
	if _cli_quit_sim > 0.0 and _sim_t >= _cli_quit_sim:
		print("[stage] quit-sim reached %.2f" % _sim_t)
		_cli_quit_sim = -1.0
		get_tree().quit()
		return
	_process_cli_force_shot()
	_neobp_tick(delta)
	_hud_tick(delta)
	_process_cottage_tv(delta)
	if scene_profile == "cottage":
		_process_cottage_orbit(delta)
	else:
		_update_auto_exposure(delta)
	if _server == null:
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if peer:
			_peers.append(peer)
			_send(peer, {"evt": "ready", "cameras": camera_names(), "version": "3dbp-2026-12-19"})
	for raw_peer in _peers.duplicate():
		var peer := raw_peer as StreamPeerTCP
		if peer == null:
			continue
		# 主动 poll 才能及时发现对端已断开（否则断开的旧连接会一直留在 _peers 里白耗每帧开销）
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_peers.erase(peer)
			continue
		var avail: int = peer.get_available_bytes()
		if avail > 0:
			var text: String = peer.get_utf8_string(avail)
			for line in text.split("\n", false):
				_handle_line(line.strip_edges())


func _handle_line(line: String) -> void:
	if line.is_empty():
		return
	var msg = JSON.parse_string(line)
	if typeof(msg) != TYPE_DICTIONARY:
		return
	match String(msg.get("cmd", "")):
		"camera":
			auto_director = false
			if _director:
				_director.set_enabled(false)
			goto_camera(String(msg.get("preset", "")), bool(msg.get("instant", false)))
		"director":
			var en := bool(msg.get("enabled", true))
			auto_director = en
			if _director:
				_director.set_enabled(en)
		"next_shot":
			if _director:
				_director.next_shot()
		"shot":
			if _director:
				var ai := int(msg.get("actor", -1))
				var st := String(msg.get("style", "orbit"))
				auto_director = true
				_director.enabled = true
				_director.force_shot(ai, st, 99999.0)
				print("[stage] ipc shot actor=%d style=%s" % [ai, st])
		"pause":
			Engine.time_scale = 0.0 if bool(msg.get("enabled", true)) else 1.0
		"timescale":
			Engine.time_scale = clampf(float(msg.get("value", 1.0)), 0.0, 20.0)
		"debug_cam":
			if _director:
				auto_director = false
				_director.enabled = false
				_director.hold_shot = false
			var eye := Vector3(float(msg.get("ex", 0.0)), float(msg.get("ey", 4.0)), float(msg.get("ez", 8.0)))
			var look := Vector3(float(msg.get("tx", 0.0)), float(msg.get("ty", 2.0)), float(msg.get("tz", 0.0)))
			# 12-29 镜头整体调整：拉远 1.667 倍 + 下移 30% 高度
			var __zd: Vector3 = (eye) - (look)
			var __zdy: float = (eye).y * 0.3
			var __zshift: Vector3 = Vector3(0.0, __zdy, 0.0)
			var __zpos: Vector3 = (look) + __zd * 1.66666667 - __zshift
			var __zlook: Vector3 = (look) - __zshift
			_cam.global_position = __zpos
			_cam.look_at(__zlook, Vector3.UP)
			_cam.fov = float(msg.get("fov", 36.0))
		"screenshot":
			_ipc_screenshot(String(msg.get("path", "user://3dbp_shot.png")))
		"light_show":
			var lshow := bool(msg.get("enabled", true))
			if _cabins:
				_cabins.set_show_enabled(lshow)
			if _venue:
				_venue.enabled = lshow
		"light_gain":
			if _venue:
				_venue.set_master_gain(float(msg.get("gain", 1.0)))
		"bpm":
			if _venue:
				_venue.bpm = clampf(float(msg.get("value", 126.0)), 40.0, 240.0)
		"wind":
			# 实时调风：{"cmd":"wind","strength":1.2,"speed":0.8,"dx":0.86,"dz":0.51}
			var dir := wind_direction
			if msg.has("dx") or msg.has("dz"):
				dir = Vector3(float(msg.get("dx", wind_direction.x)), 0.0, float(msg.get("dz", wind_direction.z)))
			apply_wind(float(msg.get("strength", wind_strength)), float(msg.get("speed", wind_speed)), dir)
		"tint":
			set_team_tint(String(msg.get("a", "ffffff")), String(msg.get("b", "ffffff")))
		"exposure":
			apply_raw_tint(float(msg.get("scale", 1.0)))
		"fog":
			if _env:
				_env.volumetric_fog_density = float(msg.get("density", volumetric_fog_density))
		"light_scale":
			set_light_energy_scale(float(msg.get("scale", 1.0)))
		"light_color":
			set_light_color(String(msg.get("prefix", "")), Color(
				float(msg.get("r", 1.0)), float(msg.get("g", 1.0)), float(msg.get("b", 1.0))))
		"picks":
			_neobp_ipc_picks += 1
			if scene_profile == "cottage":
				_cottage_apply_picks(msg)
			else:
				_apply_picks(msg)
		"reset":
			# 清空上一局全部角色/椅子/导播状态（新一局 BO 或手动重置）
			if scene_profile != "cottage":
				_reset_stage_state()
				_sync_roster()
				print("[stage] ipc reset done")
		"debug":
			var dbg := stage_debug()
			for p in _peers:
				_send(p, {"evt": "debug", "data": dbg})
			print("[stage] debug ", dbg)
		"ping":
			for p in _peers:
				_send(p, {"evt": "pong"})
		"quit":
			get_tree().quit()
		_:
			pass


## 特写自动减光：机位靠近舞台（<~6m）时降曝光 26%，避免人物/桌面被场馆灯洗得发白发灰；
## 广角/看台机位保持基准曝光。平滑过渡，不干扰 IPC 的 exposure 倍率。
func _update_auto_exposure(delta: float) -> void:
	if scene_profile == "cottage":
		return
	if _env == null or _cam == null or _cur_exposure <= 0.0:
		return
	var d := _cam.global_position.distance_to(STAGE_CENTER)
	var factor := lerpf(0.74, 1.0, smoothstep(5.5, 10.5, d))
	var target := exposure * factor
	_cur_exposure = lerpf(_cur_exposure, target, 1.0 - exp(-4.0 * delta))
	_env.tonemap_exposure = maxf(0.05, _cur_exposure) * _expo_scale


## 机位瞬切后立即把特写减光对齐到位（导播平滑运镜用 lerp，调试/巡演瞬切用 snap）
func snap_auto_exposure() -> void:
	if _env == null or _cam == null or _cur_exposure <= 0.0:
		return
	var d := _cam.global_position.distance_to(STAGE_CENTER)
	var factor := lerpf(0.74, 1.0, smoothstep(5.5, 10.5, d))
	_cur_exposure = exposure * factor
	_env.tonemap_exposure = maxf(0.05, _cur_exposure) * _expo_scale


func _send(peer: StreamPeerTCP, obj: Dictionary) -> void:
	peer.put_data((JSON.stringify(obj) + "\n").to_utf8_buffer())


func _ipc_screenshot(path: String) -> void:
	_do_ipc_screenshot(path)


func _do_ipc_screenshot(path: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("[stage] ipc screenshot -> %s err=%d sim=%.2f %s" % [path, err, _sim_t, _director.debug_state() if _director else ""])
	for p in _peers:
		_send(p, {"evt": "screenshot", "path": path, "err": err, "sim": _sim_t})


func stage_debug() -> Dictionary:
	var alist: Array = []
	for a in _actors:
		if is_instance_valid(a):
			alist.append({"slot": a.slot, "name": a.display_name, "style": a.style, "state": a.state_name(), "pos": [snappedf(a.position.x, 0.01), snappedf(a.position.z, 0.01)], "seated": a.is_seated()})
	var clist: Array = []
	for c in _coaches:
		if is_instance_valid(c):
			clist.append(c.debug_info())
	return {
		"cam": _director.debug_state() if _director else "-",
		"venue": _venue.debug_state() if _venue else "-",
		"cabins": _cabins.beam_debug() if _cabins else "-",
		"actors": alist, "coaches": clist, "slot_fail": _slot_fail.duplicate(),
		"director_enabled": _director.enabled if _director else false,
	}


# ---------------------------------------------------------------- BP 人物
func _apply_picks(msg: Dictionary) -> void:
	if msg.has("model_root"):
		var mr := String(msg["model_root"])
		if mr != "":
			character_model_root = mr
	if character_model_root == "":
		character_model_root = OS.get_environment("APPDATA").path_join("neo-bpsys-wpf/Plugins/3DViewerIDV/wwwroot")
	var hunter := CharActor._clean_name(String(msg.get("hunter", "")))
	var survivors: Array = []
	var raw = msg.get("survivors", [])
	if raw is Array:
		for x in raw:
			survivors.append(CharActor._clean_name(String(x)))
	while survivors.size() < 4:
		survivors.append("")
	if survivors.size() > 4:
		survivors.resize(4)
	# reset=true：新一局开始/对局被清空。先彻底清场（旧角色、椅子、导播镜头），
	# 再按本次 picks 重新入场 —— 即使新一局选人和上一局完全一样也会重新走一遍入场。
	var reset_req := bool(msg.get("reset", false))
	if reset_req:
		_reset_stage_state()
	var sig := hunter + "|" + "|".join(survivors)
	if not reset_req and sig == _picks_sig:
		return
	_picks_sig = sig
	_desired_hunter = hunter
	_desired_survivors = survivors
	_roster_gen += 1
	_sync_roster()


## 新一局 BO / 手动重置：清空上一局所有角色（含手持手机/耳麦/椅子/风扇状态），
## 复位 5 把椅子与导播镜头，避免旧角色模型残留、镜头继续对着空位环绕。
func _reset_stage_state() -> void:
	_roster_gen += 1
	_sync_pending = false
	_picks_sig = ""
	_desired_hunter = ""
	_desired_survivors = ["", "", "", ""]
	_force_applied = false
	_cli_force_shot = ""
	var cleared := 0
	for i in range(5):
		var a = _slot_actors[i]
		_slot_actors[i] = null
		_slot_fail[i] = ""
		if a != null and is_instance_valid(a):
			a.queue_free()
			cleared += 1
	_actors.clear()
	# 拉椅区令牌清空（旧角色 queue_free 时还会再调一次 _release_chair_zone，都是幂等的）
	_chair_zone_survivors["busy"] = null
	(_chair_zone_survivors["queue"] as Array).clear()
	_chair_zone_hunter["busy"] = null
	(_chair_zone_hunter["queue"] as Array).clear()
	_restore_all_chairs()
	if _venue:
		_venue.set_actors(_actors)
	if _director:
		_director.update_actors(_actors, _coaches)
		if auto_director:
			_director.reset_for_new_round()
	print("[stage] stage reset: cleared_actors=%d" % cleared)


## 把 5 把椅子恢复到场景初始位置/朝向，并把风扇转速复位（旧角色可能拉到别处或调过风速）
func _restore_all_chairs() -> void:
	for st in _stations:
		var ch = st.get("chair_node", null)
		if ch != null and is_instance_valid(ch):
			var home: Transform3D = st.get("chair_home_xf", Transform3D.IDENTITY)
			(ch as Node3D).global_transform = home
		var dprops = st.get("props", null)
		if dprops != null and is_instance_valid(dprops) and dprops.has_method("set_spin_scale"):
			dprops.set_spin_scale(1.0)


## 预检模型文件是否存在（与 CharActor._load_model 的查找顺序一致）：
## 模型库缺角色（BP 新增但 3DViewerIDV 尚未收录，如「心兽」）时提前跳过，不再实例化空角色
func _model_available(type_dir: String, nm: String) -> bool:
	if nm == "" or character_model_root == "":
		return false
	var dir := character_model_root.path_join(type_dir).path_join(nm)
	return FileAccess.file_exists(dir.path_join(nm + ".gltf")) or FileAccess.file_exists(dir.path_join(nm + ".glb"))


## 增量同步 BP 选人：同一工位角色没变就不动；新选中的工位才生成并入场，
## 已入座的其他选手与椅子保持原状（选 1 号→1 号入座；再选 2 号→2 号入座，1 号仍坐在原位）。
## 关键保护（修复「选心兽卡死机」）：
##   - 模型缺失/加载失败：记录 _slot_fail 后跳过，绝不对同一角色反复重试；
##   - 每轮至少让出一帧，且最多 48 轮，绝不 tight-loop 卡死主线程；
##   - 加载期间选人变了（_roster_gen 变化）：丢弃过期结果，按最新期望重同步。
func _sync_roster() -> void:
	if not is_inside_tree():
		return
	if _sync_busy:
		_sync_pending = true
		return
	_sync_busy = true
	var any_change := false
	var guard := 0
	while is_inside_tree():
		_sync_pending = false
		var pass_changed := false
		var stale := false
		for slot in range(5):
			var gen := _roster_gen
			var want: String = _desired_hunter if slot == 4 else String(_desired_survivors[slot])
			var cur = _slot_actors[slot]
			if cur != null and not is_instance_valid(cur):
				cur = null
				_slot_actors[slot] = null
			var cur_name: String = "" if cur == null else String(cur.model_name)
			if cur_name == want:
				_slot_fail[slot] = ""
				continue
			if want != "" and String(_slot_fail[slot]) == want:
				continue   # 已确认该角色不可用（模型库没有 / 模型损坏），不重复尝试
			var type_dir := "hunters" if slot == 4 else "survivors"
			if want != "" and not _model_available(type_dir, want):
				_slot_fail[slot] = want
				push_warning("[stage] 模型库缺少角色模型 %s/%s，已跳过（不影响其他角色）" % [type_dir, want])
				print("[stage] skip missing model slot=%d %s/%s" % [slot, type_dir, want])
				continue
			if cur != null:
				_slot_actors[slot] = null
				cur.queue_free()
				_rebuild_actors()
				await get_tree().process_frame
				if not is_inside_tree():
					_sync_busy = false
					return
				if gen != _roster_gen:
					stale = true
					break
			if want != "":
				var target_h: float = hunter_height if slot == 4 else survivor_height
				var a = await _spawn_actor(slot, want, type_dir, target_h)
				if not is_inside_tree():
					_sync_busy = false
					return
				if gen != _roster_gen:
					# 加载期间选人又变了 / 场景被重置：丢弃过期角色，重新按最新状态同步
					if a != null and is_instance_valid(a):
						a.queue_free()
					stale = true
					break
				if a != null and is_instance_valid(a):
					_slot_actors[slot] = a
					_slot_fail[slot] = ""
				else:
					_slot_fail[slot] = want
					push_warning("[stage] 角色模型初始化失败 %s/%s，已跳过" % [type_dir, want])
					print("[stage] spawn failed slot=%d %s/%s" % [slot, type_dir, want])
			pass_changed = true
			any_change = true
		if pass_changed:
			_rebuild_actors()
		if stale:
			_sync_pending = true
		guard += 1
		if guard > 48:
			push_warning("[stage] roster sync aborted: too many passes")
			break
		if not pass_changed and not _sync_pending:
			break
		await get_tree().process_frame
	_sync_busy = false
	if is_inside_tree() and _sync_pending:
		_sync_pending = false
		_sync_roster()
		return
	if any_change:
		print("[stage] picks now hunter=%s survivors=%s actors=%d failed=%s" % [
			_desired_hunter, _desired_survivors, _actors.size(), _slot_fail])


func _rebuild_actors() -> void:
	_actors.clear()
	for i in range(5):
		var a = _slot_actors[i]
		if a != null and is_instance_valid(a):
			_actors.append(a)
	if _venue:
		_venue.set_actors(_actors)
	if _director:
		_director.update_actors(_actors, _coaches)
	_force_applied = false
	_try_apply_forced_shot()


func _spawn_actor(slot_idx: int, nm: String, type_dir: String, target_h: float) -> Node3D:
	var st: Dictionary = _stations[slot_idx]
	var actor = CharActor.new()
	actor.name = "Actor_%d_%s" % [slot_idx, nm]
	_actors_root.add_child(actor)
	actor.actor_event.connect(_on_actor_event)
	var cfg := {
		"role": String(st["role"]), "style": String(st["style"]), "slot": slot_idx,
		"idle_only": actor_idle_only,
		"target_height": target_h, "model_root": character_model_root,
		"model_type_dir": type_dir, "model_name": nm,
		"seat_pos": st["seat_pos"], "seat_yaw": float(st["seat_yaw"]),
		"chair_node": st["chair_node"], "chair_home_xf": st["chair_home_xf"],
		"greet_point": st["greet"], "entry_points": st["entry"], "approach_points": st["approach"],
		"phone_world": st["phone_world"], "fan_world": st["fan_world"],
		"props": st["props"], "ui_tex": st["ui_tex"],
		"desk_edge": float(st.get("desk_edge", 0.44)),
		"stand_lat": float(st.get("stand_lat", 0.0)),
		"wait_spot": st.get("wait", Vector3.ZERO),
		"idle_pos": st.get("idle_pos", Vector3.ZERO),
		"idle_yaw": float(st.get("idle_yaw", 0.0)),
		"pull_off": st.get("pull_off", Vector2.ZERO),
		"chair_zone": _chair_zone_hunter if slot_idx == 4 else _chair_zone_survivors,
	}
	var ok: bool = await actor.setup(cfg)
	if not ok:
		actor.queue_free()
		return null
	return actor


func _on_actor_event(kind: String, actor) -> void:
	if kind == "enter":
		print("[show] %s enters" % actor.display_name)
	elif kind == "greet":
		print("[show] %s greets the audience" % actor.display_name)
	elif kind == "pull":
		print("[show] %s pulls the chair" % actor.display_name)
	elif kind == "seated":
		print("[show] %s is seated" % actor.display_name)
	elif kind == "coach_guide":
		print("[show] coach %s guides a player" % actor.display_name)
	if _director and auto_director:
		_director.notify_event(kind, actor)


func _try_apply_forced_shot() -> void:
	if _cli_force_shot == "" or _force_applied or _sim_t < _cli_force_at:
		return
	if _director == null:
		return
	var parts := _cli_force_shot.split(":")
	var ai := int(parts[0]) if parts.size() > 0 else -1
	var st := parts[1] if parts.size() > 1 else "wide"
	if _actors.is_empty():
		return
	var any_visible := false
	for a in _actors:
		if is_instance_valid(a) and a.visible:
			any_visible = true
			break
	if not any_visible and st != "wide" and st != "group":
		return
	_force_applied = true
	auto_director = true
	_director.enabled = true
	_director.force_shot(ai, st, 99999.0)
	print("[stage] forced shot actor=%d style=%s at sim=%.2f" % [ai, st, _sim_t])


func _process_cli_force_shot() -> void:
	if _cli_force_shot != "" and not _force_applied:
		_try_apply_forced_shot()


# ---------------------------------------------------------------- 教练
func _build_coaches() -> void:
	if _cli_no_coaches:
		return
	# 写实真人教练模型（CC0 Glb，自带 walk 动画）+ 选手席旁安全路线；RFS 教练在监管者席、YFS 教练在求生者席旁
	var yfs_route := [
		Vector3(-0.40, GROUND_Y, 2.35),
		{"pos": Vector3(-2.05, GROUND_Y, 2.85), "guide": 2},
		{"pos": Vector3(-1.55, GROUND_Y, 3.40), "guide": 0},
		{"pos": Vector3(-0.75, GROUND_Y, 3.95), "guide": 1},
		{"pos": Vector3(-2.45, GROUND_Y, 1.15), "guide": 3},
	]
	var rfs_route := [
		Vector3(2.25, GROUND_Y, -3.10),
		{"pos": Vector3(2.45, GROUND_Y, -3.75), "guide": 4},
		Vector3(2.15, GROUND_Y, -4.25),
		Vector3(1.65, GROUND_Y, -3.45),
		Vector3(1.75, GROUND_Y, -2.75),
	]
	var specs := [
		{"id": 0, "name": "RFS 教练", "team": "RFS", "path": "res://assets/coaches/Coach_Man.glb", "alt_path": "res://assets/coaches/Soldier.glb",
			"home": Vector3(1.85, GROUND_Y, -2.35), "route": rfs_route, "height": 1.78},
		{"id": 1, "name": "YFS 教练", "team": "YFS", "path": "res://assets/coaches/Coach_Woman.glb", "alt_path": "res://assets/coaches/Coach_Man.glb",
			"home": Vector3(-1.30, GROUND_Y, 1.55), "route": yfs_route, "height": 1.66},
	]
	var list: Array = []
	for sp in specs:
		var path := String(sp["path"])
		if not ResourceLoader.exists(path):
			path = String(sp["alt_path"])
		if not ResourceLoader.exists(path):
			continue
		var c = CoachActor.new()
		c.name = "Coach_%s" % sp["team"]
		_coaches_root.add_child(c)
		var ok: bool = await c.setup({
			"name": String(sp["name"]), "team": String(sp["team"]), "model_path": path,
			"home": sp["home"], "route": sp["route"], "target_height": float(sp.get("height", 1.76)),
			"accent": Color(0.2, 0.78, 1.0) if sp["team"] == "RFS" else Color(1.0, 0.36, 0.24),
			"variant": int(sp["id"]), "actors_provider": Callable(self, "_coach_player_targets"),
			"block_provider": Callable(self, "_coach_cam_block"),
		})
		if gen_stale(ok):
			c.queue_free()
			continue
		c.coach_event.connect(_on_actor_event)
		list.append(c)
	_coaches = list
	if _director:
		_director.update_actors(_actors, _coaches)
	print("[stage] coaches loaded=%d" % _coaches.size())


func gen_stale(ok: bool) -> bool:
	return not ok


## 导播特写镜头离教练很近 / 教练正卡在机位与主体之间时，教练先停步让镜头（避免特写里横穿一个人）
func _coach_cam_block(pos: Vector3) -> bool:
	if _director == null or not auto_director or not _director.enabled:
		return false
	return _director.blocks_closeup(pos, 2.5)


func _coach_player_targets() -> Array:
	var arr: Array = []
	for a in _actors:
		if not is_instance_valid(a):
			continue
		arr.append({"actor": a, "slot": a.slot, "state": a.state, "seated": a.is_seated()})
	return arr


func _exit_tree() -> void:
	if _server != null:
		_server.stop()
