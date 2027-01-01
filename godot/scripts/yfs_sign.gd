extends Node

# 挂在客屋正面墙上（左上方小窗下）的实体木质小牌。
# 固定在墙面坐标系，随房屋透视和场景光照，不悬浮、不面向镜头。

const PLAQUE_TEXTURE := "res://assets/yfs_plaque.png"
const SIGN_NAME := "YfsEventSign"
# 墙面命中点与朝外法线（由 --cu group 机位对房屋网格射线检测得到）。
const WALL_ANCHOR := Vector3(-2.6123, 2.2845, -5.1689)
const WALL_NORMAL := Vector3(-0.527837, 0.024595, 0.84899)
const PLAQUE_SIZE := Vector2(0.70, 0.2333)
const PLAQUE_DEPTH := 0.036
const STANDOFF := 0.004

var _root: Node3D
var _texture: ImageTexture
var _warned := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	if _root != null and is_instance_valid(_root) and _root.is_inside_tree():
		return
	_ensure_plaque()


func _ensure_plaque() -> void:
	var stage := get_tree().root.get_node_or_null("Stage")
	if stage == null:
		return
	var house := stage.get_node_or_null("medieval_cottage")
	if house == null:
		return
	var existing := house.get_node_or_null(SIGN_NAME)
	if existing is Node3D:
		_root = existing
		return
	if _texture == null:
		_texture = _load_texture()
		if _texture == null:
			return

	var normal := WALL_NORMAL.normalized()
	var root := Node3D.new()
	root.name = SIGN_NAME
	root.transform = Transform3D(
		Basis.looking_at(-normal, Vector3.UP),
		WALL_ANCHOR + normal * (STANDOFF + PLAQUE_DEPTH * 0.5)
	)

	# 实木背板：真实厚度，四面为深胡桃木色。
	var backing := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(PLAQUE_SIZE.x, PLAQUE_SIZE.y, PLAQUE_DEPTH)
	var edge_mat := StandardMaterial3D.new()
	edge_mat.albedo_color = Color(0.23, 0.145, 0.095)
	edge_mat.roughness = 0.88
	edge_mat.metallic = 0.0
	edge_mat.specular = 0.25
	backing.mesh = box
	backing.material_override = edge_mat
	backing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(backing)

	# 木牌正面：带木纹与刻字的贴图，受场景真实光照，不用无光照材质。
	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = PLAQUE_SIZE
	var face_mat := StandardMaterial3D.new()
	face_mat.albedo_texture = _texture
	face_mat.albedo_color = Color(0.72, 0.62, 0.52)
	face_mat.roughness = 0.86
	face_mat.metallic = 0.0
	face_mat.specular = 0.22
	face_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	# 轻微自发光托底，避免背光时刻字完全发黑；能量很低，不触发泛光。
	face_mat.emission_enabled = true
	face_mat.emission_texture = _texture
	face_mat.emission = Color.WHITE
	face_mat.emission_energy_multiplier = 0.06
	face.mesh = quad
	face.material_override = face_mat
	face.position = Vector3(0.0, 0.0, PLAQUE_DEPTH * 0.5 + 0.0012)
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(face)

	# 四角做旧铁钉，增加真实厚度与固定感。
	var nail_mesh := SphereMesh.new()
	nail_mesh.radius = 0.009
	nail_mesh.height = 0.012
	nail_mesh.radial_segments = 12
	nail_mesh.rings = 6
	var nail_mat := StandardMaterial3D.new()
	nail_mat.albedo_color = Color(0.075, 0.075, 0.08)
	nail_mat.metallic = 0.7
	nail_mat.roughness = 0.45
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var nail := MeshInstance3D.new()
			nail.mesh = nail_mesh
			nail.material_override = nail_mat
			nail.position = Vector3(
				sx * (PLAQUE_SIZE.x * 0.5 - 0.045),
				sy * (PLAQUE_SIZE.y * 0.5 - 0.04),
				PLAQUE_DEPTH * 0.5 + 0.003
			)
			nail.scale = Vector3(1.0, 1.0, 0.45)
			nail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(nail)

	house.add_child(root)
	_root = root
	print("[yfs] wall plaque ready at ", root.global_position, " size=", PLAQUE_SIZE, " depth=", PLAQUE_DEPTH)


func _load_texture() -> ImageTexture:
	var bytes := FileAccess.get_file_as_bytes(PLAQUE_TEXTURE)
	if bytes.is_empty():
		if not _warned:
			_warned = true
			push_error("[yfs] missing plaque texture: " + PLAQUE_TEXTURE)
		return null
	var img := Image.new()
	var err := img.load_png_from_buffer(bytes)
	if err != OK:
		if not _warned:
			_warned = true
			push_error("[yfs] failed to decode plaque texture, err=" + str(err))
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
