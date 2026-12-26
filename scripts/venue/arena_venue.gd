extends Node3D
## 恒源纪元 · 恒源星火场（3D 场景换皮 + 源地探索角色可控浏览）
## 2026-12-22
## 范围：只做场景外观与可浏览性。白线/场地几何 1:1 取自
##      scripts/battle/field_zone.gd（FIELD_WIDTH/HEIGHT、INNER、LEFT_OUTER、RIGHT_OUTER、
##      CENTER_CIRCLE_RADIUS、中线）；不触碰任何 2D 规则、sim、AI 代码。
## 角色：直接加载源地图现有 5 名 Ranger（scripts/systems/origin/ranger.gd + assets/origin/ranger_*.scn），
##      不新建模型、不改 GLB。

const Zone = preload("res://scripts/battle/field_zone.gd")
const Ranger = preload("res://scripts/systems/origin/ranger.gd")

const SKY_SHADER := preload("res://scripts/venue/shaders/venue_sky.gdshader")
const PLANET_SHADER := preload("res://scripts/venue/shaders/venue_planet.gdshader")
const PLANET_CLOUDS_SHADER := preload("res://scripts/venue/shaders/venue_planet_clouds.gdshader")
const ATMOSPHERE_SHADER := preload("res://scripts/venue/shaders/venue_atmosphere.gdshader")
const CLOUDS_SHADER := preload("res://scripts/venue/shaders/venue_clouds.gdshader")
const TURF_SHADER := preload("res://scripts/venue/shaders/venue_turf.gdshader")
const BOUNDARY_SHADER := preload("res://scripts/venue/shaders/venue_boundary.gdshader")
const FONT_PATH := "res://assets/ui/fonts/NotoSansSC-VF.ttf"
const SPACE_DIR := "res://assets/venue/space/"

## 远景分层行星（2026-12-25）：表面高模球 + 独立云壳 + 独立大气壳
const PLANET_RADIUS := 4400.0
const PLANET_TILT_DEG := Vector3(-135.0, 0.0, -120.0)  # 开场朝向：让可见天区露出海陆/山地/极冰/云系（球体世界光照不变）
const PLANET_POSITION := Vector3(-3450.0, -1780.0, -7600.0)
const PLANET_SPIN_SPEED := 0.0045         # rad/s，约 23 分钟一圈（微转，避免热闹行星几秒换脸）
const PLANET_CLOUD_SPIN_SPEED := 0.0105   # rad/s，云壳比地表快约 2.3 倍（约 0.6°/s 云系漂移）
const PLANET_CLOUD_DRIFT := 0.0008        # 云图绕 Y 缓慢漂移 rad/s（地表云影 & 云壳共用；方向空间无 UV 接缝）
const PLANET_INITIAL_SPIN := 0.0          # 上项欧拉角已把海陆/极冰朝向可见天区；自转从此初相起步
const PLANET_INITIAL_CLOUD_SPIN := 0.5235988  # 30°：可见区约 32% 云量、云隙透出大陆与极冰

const RANGER_NAMES := ["林源", "石岳", "伊斯克拉", "霜见", "清鸢"]
const RANGER_COLORS := [Color(1.0, 0.82, 0.40), Color(1.0, 0.64, 0.38), Color(1.0, 0.35, 0.18), Color(0.55, 0.91, 1.0), Color(0.61, 1.0, 0.60)]
const RANGER_SCALE := 0.62
const WALK_SPEED := 210.0
const RUN_SPEED := 430.0
const PITCH_MIN := 0.04
const PITCH_MAX := 0.82
const DIST_MIN := 240.0
const DIST_MAX := 1150.0
const FLOOR_GRAY_COLOR := Color(0.46, 0.46, 0.46)

## 运行模式：PREVIEW=观览（默认，自由操控 Ranger）；MATCH=正式比赛引用（只做视觉层，规则交给 2D field_zone）
enum RuntimeMode { PREVIEW = 0, MATCH = 1 }
var runtime_mode: int = RuntimeMode.PREVIEW
var _rules_ref: Node = null
var _rules_probe: Node = null

# 六元素 · 六座源能碑（对齐 v5 §9.2：神力/泯灭/雷火/巨木/艮土/玄冰）
var ELEMENTS := [
	{"name": "神力", "en": "POWER", "color": Color(0.98, 0.78, 0.36), "pos": Vector3(-838, 0, 0)},
	{"name": "泯灭", "en": "VOID", "color": Color(0.66, 0.44, 0.95), "pos": Vector3(-500, 0, -618)},
	{"name": "雷火", "en": "FLAME", "color": Color(1.0, 0.42, 0.22), "pos": Vector3(500, 0, -618)},
	{"name": "巨木", "en": "VERDANT", "color": Color(0.32, 0.86, 0.52), "pos": Vector3(838, 0, 0)},
	{"name": "艮土", "en": "EARTH", "color": Color(0.82, 0.60, 0.34), "pos": Vector3(500, 0, 618)},
	{"name": "玄冰", "en": "GLACIER", "color": Color(0.46, 0.84, 1.0), "pos": Vector3(-500, 0, 618)},
]

var _world: Node3D
var _field_root: Node3D
var _lines_root: Node3D
var _font: Font
var _rng := RandomNumberGenerator.new()
var _motes: Array = []
var _spinners: Array = []
var _bobbers: Array = []
var _time: float = 0.0

# 材质缓存
var _mat_gold: StandardMaterial3D
var _mat_dark: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_ivory: StandardMaterial3D
var _mat_line: StandardMaterial3D
var _mat_shadow_base: StandardMaterial3D
var _mat_floor_gray: StandardMaterial3D
var _space_textures: Array = []

# 远景行星栈
var _planet_rig: Node3D
var _planet_surface: MeshInstance3D
var _planet_clouds: MeshInstance3D
var _planet_atmo: MeshInstance3D
var _planet_surface_mat: ShaderMaterial
var _planet_clouds_mat: ShaderMaterial
var _planet_atmo_mat: ShaderMaterial
var _planet_spin: float = 0.0
var _planet_cloud_spin: float = 0.0
var _sun_dir_global := Vector3(-0.40, 0.70, 0.60)

# 角色与相机
var _ranger: Node3D
var _ranger_index: int = 0
var _ranger_pos := Vector3(0.0, 0.10, 150.0)
var _ranger_yaw: float = 0.0
var _camera: Camera3D
var _char_light: OmniLight3D
var _cam_yaw: float = 0.0
var _cam_pitch: float = 0.23
var _cam_dist: float = 520.0
var _dragging: bool = false
var _walk_bounds := Rect2(-600.0, -360.0, 1200.0, 720.0)

# HUD
var _hud: Control
var _hud_layer: CanvasLayer
var _help_panel: PanelContainer
var _char_label: Label
var _pos_label: Label


func _ready() -> void:
	_rng.seed = 3021
	_font = load(FONT_PATH)
	# 观览行走范围与权威场地外框同源（留出角色边距）
	_walk_bounds = Rect2(
		-Zone.FIELD_WIDTH * 0.5 + 50.0,
		-Zone.FIELD_HEIGHT * 0.5 + 30.0,
		Zone.FIELD_WIDTH - 100.0,
		Zone.FIELD_HEIGHT - 60.0
	)
	_world = Node3D.new()
	_world.name = "World"
	add_child(_world)
	_build_materials()
	_build_environment()
	_build_sky_body_planet()
	_build_cloud_sea()
	_build_arena_floor()
	_build_field()
	_build_white_lines()
	_build_tribunes()
	_build_pylons()
	_build_handring_gate()
	_build_debris_ring()
	_build_light_spires()
	_build_motes()
	if runtime_mode == RuntimeMode.PREVIEW:
		_spawn_ranger(0)
		_build_camera()
		_build_hud()
		_update_camera(0.0)
	print("[Venue] 恒源星火场就绪（%s）：白线 %d 段，球员 %d 名，元素碑 %d 座" % [
		"比赛视觉层" if runtime_mode == RuntimeMode.MATCH else "观览",
		_line_count, RANGER_NAMES.size(), ELEMENTS.size()])


func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	_time += dt
	_update_motes(dt)
	_update_spinners(dt)
	_update_bobbers(dt)
	_update_planet(dt)
	_update_player(dt)
	_update_camera(dt)
	_update_hud()


func _exit_tree() -> void:
	if _rules_probe != null and is_instance_valid(_rules_probe):
		_rules_probe.free()
	_rules_probe = null


# ════════════════════════════════════════════════════════════════
# 材质
# ════════════════════════════════════════════════════════════════
func _build_materials() -> void:
	_mat_gold = _std_mat(Color(0.72, 0.54, 0.24), 0.85, 0.28, Color(1.0, 0.74, 0.34), 0.18)
	_mat_dark = _std_mat(Color(0.085, 0.115, 0.165), 0.45, 0.46)
	_mat_metal = _std_mat(Color(0.24, 0.30, 0.38), 0.78, 0.32)
	_mat_ivory = _std_mat(Color(0.78, 0.80, 0.82), 0.08, 0.55)
	_mat_line = _std_mat(Color(0.985, 0.99, 1.0), 0.0, 0.42, Color(0.90, 0.95, 1.0), 0.38)
	_mat_shadow_base = _std_mat(Color(0.07, 0.10, 0.14), 0.35, 0.52)
	# ★ 2026-12-25：仅用于红圈所在的圆台顶面平台（半径 900 的白线外广场）；中性灰、无 shader/无高光
	_mat_floor_gray = _std_mat(FLOOR_GRAY_COLOR, 0.0, 1.0)
	_mat_floor_gray.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_mat_floor_gray.metallic_specular = 0.0


func _std_mat(albedo: Color, metallic: float, roughness: float, emission: Color = Color.BLACK, energy: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = energy
	return m


func _glow_mat(color: Color, energy: float = 2.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.35
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


func _turf_mat(params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = TURF_SHADER
	for k in params.keys():
		m.set_shader_parameter(k, params[k])
	return m


# ════════════════════════════════════════════════════════════════
# 基础网格辅助
# ════════════════════════════════════════════════════════════════
func _mi(mesh: Mesh, pos: Vector3, rot_deg: Vector3, mat: Material, parent: Node = null, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.scale = scl
	if mat != null:
		mi.material_override = mat
	(parent if parent != null else _world).add_child(mi)
	return mi


func _box(size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, parent: Node = null, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return _mi(bm, pos, rot_deg, mat, parent, scl)


func _cyl(top_r: float, bottom_r: float, height: float, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, seg: int = 32, parent: Node = null) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bottom_r
	cm.height = height
	cm.radial_segments = seg
	cm.rings = 1
	return _mi(cm, pos, rot_deg, mat, parent)


func _sphere(radius: float, pos: Vector3, mat: Material, scl: Vector3 = Vector3.ONE, parent: Node = null, seg: int = 16, rings: int = 8) -> MeshInstance3D:
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = seg
	sm.rings = rings
	return _mi(sm, pos, Vector3.ZERO, mat, parent, scl)


func _torus(outer_r: float, tube_r: float, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, parent: Node = null, rings: int = 48, ring_seg: int = 12) -> MeshInstance3D:
	var tm := TorusMesh.new()
	tm.inner_radius = maxf(outer_r - 2.0 * tube_r, 0.01)
	tm.outer_radius = outer_r
	tm.rings = rings
	tm.ring_segments = ring_seg
	return _mi(tm, pos, rot_deg, mat, parent)


func _label3d(text: String, pos: Vector3, size: int, pixel: float, color: Color, parent: Node = null, outline: int = 10) -> Label3D:
	var lb := Label3D.new()
	lb.text = text
	if _font != null:
		lb.font = _font
	lb.font_size = size
	lb.pixel_size = pixel
	lb.modulate = color
	lb.outline_size = outline
	lb.outline_modulate = Color(0.03, 0.055, 0.10, 0.95)
	lb.shaded = false
	lb.double_sided = true
	lb.position = pos
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	(parent if parent != null else _world).add_child(lb)
	return lb


# ════════════════════════════════════════════════════════════════
# 环境 · 天空 · 光照
# ════════════════════════════════════════════════════════════════
func _load_loose_cube(res_path: String, face_size: int) -> Cubemap:
	# 自产贴图以 3×2 图集 PNG 交付（上行 +X,-X,+Y；下行 -Y,+Z,-Z）；运行时拆 6 面 → Cubemap。
	# 直接读原图，不依赖 .import 缓存；Cubemap 采样按方向直接取纹理，无极点/经线 UV 接缝。
	var abs_path := ProjectSettings.globalize_path(res_path)
	var img := Image.new()
	var err := img.load(abs_path)
	if err != OK:
		push_error("[Venue] 太空 Cubemap 图集加载失败：%s (err=%d)" % [res_path, err])
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var faces: Array[Image] = []
	for fi in 6:
		var face := img.get_region(Rect2i((fi % 3) * face_size, (fi / 3) * face_size, face_size, face_size))
		face.generate_mipmaps()
		faces.append(face)
	var cube := Cubemap.new()
	var cerr := cube.create_from_images(faces)
	if cerr != OK:
		push_error("[Venue] Cubemap 创建失败：%s (err=%d)" % [res_path, cerr])
		return null
	_space_textures.append(cube)
	return cube


func _build_environment() -> void:
	var we := WorldEnvironment.new()
	we.name = "VenueEnvironment"
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = SKY_SHADER
	var sky_cube := _load_loose_cube(SPACE_DIR + "space_starfield_cube.png", 1024)
	if sky_cube != null:
		sm.set_shader_parameter("star_cube", sky_cube)
		sm.set_shader_parameter("star_strength", 0.85)
		sm.set_shader_parameter("sky_drift", 0.00022)
		sm.set_shader_parameter("twinkle_strength", 0.45)
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.72, 0.88)
	env.ambient_light_energy = 0.62
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.12
	env.tonemap_white = 4.0
	env.glow_enabled = true
	env.glow_intensity = 0.72
	env.glow_strength = 0.95
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.05
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.fog_enabled = true
	env.fog_light_color = Color(0.58, 0.76, 0.92)
	env.fog_density = 0.000075
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.35
	env.fog_sun_scatter = 0.12
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.12
	we.environment = env
	_world.add_child(we)

	# 主光：蓝白星拂晓的暖白侧光
	var sun := DirectionalLight3D.new()
	sun.name = "DawnSun"
	sun.rotation_degrees = Vector3(-44.0, -34.0, 0.0)
	sun.light_color = Color(1.0, 0.92, 0.80)
	sun.light_energy = 1.65
	sun.shadow_enabled = true
	sun.shadow_normal_bias = 0.8
	sun.shadow_bias = 0.03
	sun.light_angular_distance = 0.45
	sun.directional_shadow_max_distance = 2400.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_world.add_child(sun)
	_sun_dir_global = sun.global_transform.basis.z.normalized()

	# 补光：来自镜头侧上方（蓝白星大气漫反射），照亮角色背面与近景，避免逆光死黑
	var fill := DirectionalLight3D.new()
	fill.name = "SkyFill"
	fill.rotation_degrees = Vector3(-30.0, 6.0, 0.0)
	fill.light_color = Color(0.84, 0.90, 1.0)
	fill.light_energy = 0.82
	fill.shadow_enabled = false
	_world.add_child(fill)


func _build_sky_body_planet() -> void:
	# 2026-12-25 二次返修（业内实时分层行星栈 + Cubemap 方向采样）：
	# 表面 384×192 高模球 + 独立云层球壳(256×128) + 独立大气外晕球壳(192×96)，
	# 贴图来自 tools/gen_venue_space_maps.py 自产 Cubemap 图集（albedo/height/clouds/masks）；
	# 全部按球面方向采样，彻底消除等距柱状 UV 的极点楔形与 ±180° 经线接缝。
	var albedo := _load_loose_cube(SPACE_DIR + "planet_albedo_cube.png", 1024)
	var height := _load_loose_cube(SPACE_DIR + "planet_height_cube.png", 512)
	var clouds := _load_loose_cube(SPACE_DIR + "planet_clouds_cube.png", 1024)
	var masks := _load_loose_cube(SPACE_DIR + "planet_masks_cube.png", 512)

	_planet_rig = Node3D.new()
	_planet_rig.name = "BlueWhitePlanet"
	_planet_rig.position = PLANET_POSITION
	_planet_rig.rotation_degrees = PLANET_TILT_DEG
	_world.add_child(_planet_rig)

	# ── 表面球
	var surf_mesh := SphereMesh.new()
	surf_mesh.radius = 1.0
	surf_mesh.height = 2.0
	surf_mesh.radial_segments = 384
	surf_mesh.rings = 192
	_planet_surface_mat = ShaderMaterial.new()
	_planet_surface_mat.shader = PLANET_SHADER
	_planet_surface_mat.set_shader_parameter("sun_dir", _sun_dir_global)
	_planet_surface_mat.set_shader_parameter("cloud_drift", PLANET_CLOUD_DRIFT)
	_planet_surface_mat.set_shader_parameter("cloud_shadow_strength", 0.60)
	_planet_surface_mat.set_shader_parameter("relief_strength", 3.6)
	_planet_surface_mat.set_shader_parameter("ocean_glint", 0.90)
	_planet_surface_mat.set_shader_parameter("night_light_intensity", 0.85)
	_planet_surface_mat.set_shader_parameter("aurora_intensity", 0.32)
	if albedo != null:
		_planet_surface_mat.set_shader_parameter("albedo_cube", albedo)
	if height != null:
		_planet_surface_mat.set_shader_parameter("height_cube", height)
	if clouds != null:
		_planet_surface_mat.set_shader_parameter("cloud_cube", clouds)
	if masks != null:
		_planet_surface_mat.set_shader_parameter("mask_cube", masks)
	_planet_surface = MeshInstance3D.new()
	_planet_surface.name = "BlueWhitePlanetSurface"
	_planet_surface.mesh = surf_mesh
	_planet_surface.material_override = _planet_surface_mat
	_planet_surface.scale = Vector3.ONE * PLANET_RADIUS
	_planet_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_planet_rig.add_child(_planet_surface)

	# ── 云层壳（略大于地表，独立旋转）
	var cloud_mesh := SphereMesh.new()
	cloud_mesh.radius = 1.0
	cloud_mesh.height = 2.0
	cloud_mesh.radial_segments = 256
	cloud_mesh.rings = 128
	_planet_clouds_mat = ShaderMaterial.new()
	_planet_clouds_mat.shader = PLANET_CLOUDS_SHADER
	_planet_clouds_mat.set_shader_parameter("sun_dir", _sun_dir_global)
	_planet_clouds_mat.set_shader_parameter("cloud_drift", PLANET_CLOUD_DRIFT)
	_planet_clouds_mat.set_shader_parameter("cloud_opacity", 0.92)
	_planet_clouds_mat.set_shader_parameter("cloud_motion", 0.075)
	if clouds != null:
		_planet_clouds_mat.set_shader_parameter("cloud_cube", clouds)
	_planet_clouds_mat.render_priority = 2
	_planet_clouds = MeshInstance3D.new()
	_planet_clouds.name = "BlueWhitePlanetClouds"
	_planet_clouds.mesh = cloud_mesh
	_planet_clouds.material_override = _planet_clouds_mat
	_planet_clouds.scale = Vector3.ONE * PLANET_RADIUS * 1.008
	_planet_clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_planet_rig.add_child(_planet_clouds)

	# ── 大气外晕壳（加法 Fresnel/晨昏散射）
	var atmo_mesh := SphereMesh.new()
	atmo_mesh.radius = 1.0
	atmo_mesh.height = 2.0
	atmo_mesh.radial_segments = 192
	atmo_mesh.rings = 96
	_planet_atmo_mat = ShaderMaterial.new()
	_planet_atmo_mat.shader = ATMOSPHERE_SHADER
	_planet_atmo_mat.set_shader_parameter("sun_dir", _sun_dir_global)
	_planet_atmo_mat.set_shader_parameter("intensity", 1.0)
	_planet_atmo_mat.set_shader_parameter("rim_power", 3.4)
	_planet_atmo_mat.render_priority = 3
	_planet_atmo = MeshInstance3D.new()
	_planet_atmo.name = "BlueWhiteAtmosphere"
	_planet_atmo.mesh = atmo_mesh
	_planet_atmo.material_override = _planet_atmo_mat
	_planet_atmo.scale = Vector3.ONE * PLANET_RADIUS * 1.052
	_planet_atmo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_planet_rig.add_child(_planet_atmo)
	_planet_spin = PLANET_INITIAL_SPIN
	_planet_cloud_spin = PLANET_INITIAL_CLOUD_SPIN
	_planet_surface.rotation.y = _planet_spin
	_planet_clouds.rotation.y = _planet_cloud_spin
	_planet_surface_mat.set_shader_parameter("cloud_rel_angle", _planet_cloud_spin - _planet_spin)


func _update_planet(dt: float) -> void:
	if _planet_rig == null or _planet_surface == null or _planet_clouds == null:
		return
	_planet_spin = fposmod(_planet_spin + dt * PLANET_SPIN_SPEED, TAU)
	_planet_cloud_spin = fposmod(_planet_cloud_spin + dt * PLANET_CLOUD_SPIN_SPEED, TAU)
	_planet_surface.rotation.y = _planet_spin
	_planet_clouds.rotation.y = _planet_cloud_spin
	if _planet_surface_mat != null:
		_planet_surface_mat.set_shader_parameter("cloud_rel_angle", _planet_cloud_spin - _planet_spin)


func _build_cloud_sea() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(26000.0, 26000.0)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1
	var mat := ShaderMaterial.new()
	mat.shader = CLOUDS_SHADER
	var node := MeshInstance3D.new()
	node.name = "CloudSea"
	node.mesh = plane
	node.material_override = mat
	node.position = Vector3(0.0, -235.0, 0.0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world.add_child(node)


# ════════════════════════════════════════════════════════════════
# 竞技台主体（外饰）
# ════════════════════════════════════════════════════════════════
func _build_arena_floor() -> void:
	# 主圆台：顶面 y=0
	_cyl(902.0, 916.0, 64.0, Vector3(0.0, -32.0, 0.0), _mat_dark, Vector3.ZERO, 96)
	# ★ 2026-12-25 主人红圈纠偏：只改圆台顶面平台（白线外那圈广场）；禁区底面/内场/外场保持原样
	#   原蓝灰微金属 top_mat（metallic .32 / roughness .50）随视角散光 → 统一中性灰哑光
	#　顶面 y=+0.10、半径 903：盖过主圆台顶面（r=902,y=0），避免两片共面 z-fighting 造成随视角闪烁/深蓝斑
	var floor_top := _cyl(903.0, 903.0, 2.0, Vector3(0.0, -0.90, 0.0), _mat_floor_gray, Vector3.ZERO, 96)
	floor_top.name = "ArenaFloorGrayTop"
	# 台缘金环保留为外饰边界；原铺在圆台顶面的内圈金环/源能蓝环/六条金脉撤掉，保持台面统一灰
	_torus(896.0, 5.0, Vector3(0.0, 1.2, 0.0), _mat_gold, Vector3.ZERO, null, 128, 10)
	# 台底倒锥承托 + 浮空源能环（俯视/高机位可见）
	_cyl(902.0, 760.0, 60.0, Vector3(0.0, -94.0, 0.0), _mat_metal, Vector3.ZERO, 64)
	_cyl(760.0, 520.0, 86.0, Vector3(0.0, -166.0, 0.0), _mat_dark, Vector3.ZERO, 64)
	_cyl(520.0, 180.0, 90.0, Vector3(0.0, -252.0, 0.0), _mat_metal, Vector3.ZERO, 48)
	_torus(852.0, 5.5, Vector3(0.0, -64.0, 0.0), _glow_mat(Color(0.45, 0.86, 1.0), 1.7), Vector3.ZERO, null, 96, 8)
	_torus(630.0, 4.5, Vector3(0.0, -122.0, 0.0), _glow_mat(Color(1.0, 0.72, 0.34), 1.5), Vector3.ZERO, null, 96, 8)

	# 台面说明：这一圆台就是「环恒源台」，外围台阶/碑/门构成外饰。


func _build_field() -> void:
	_field_root = Node3D.new()
	_field_root.name = "FieldRoot"
	_world.add_child(_field_root)

	var fw: float = Zone.FIELD_WIDTH
	var fh: float = Zone.FIELD_HEIGHT

	# 外框石座（比白色外边界略大，薄薄承托在草皮之下）
	_box(Vector3(fw + 68.0, 0.6, fh + 68.0), Vector3(0.0, -0.25, 0.0), _mat_shadow_base, Vector3.ZERO, _field_root)
	# 金质描边相框（在白色外边界之外，不参与规则；略高于草皮形成细金边）
	var frame_w := 8.0
	for zs in [-1.0, 1.0]:
		_box(Vector3(fw + 44.0, 0.8, frame_w), Vector3(0.0, 0.42, zs * (fh * 0.5 + 21.0)), _mat_gold, Vector3.ZERO, _field_root)
	for xs in [-1.0, 1.0]:
		_box(Vector3(frame_w, 0.8, fh + 50.0), Vector3(xs * (fw * 0.5 + 21.0), 0.42, 0.0), _mat_gold, Vector3.ZERO, _field_root)

	# 蓝色禁区底面：1300×780 白线框内、草皮/赛槽之外的区域（如近侧边区）表现为深蓝源晶水面
	var zone_mat := ShaderMaterial.new()
	zone_mat.shader = BOUNDARY_SHADER
	_box(Vector3(fw, 0.34, fh), Vector3(0.0, 0.16, 0.0), zone_mat, Vector3.ZERO, _field_root)

	# ── 内场：源晶草甸（深翡翠绿，带割草条纹）
	var inner: Dictionary = Zone.INNER
	var turf_inner := _turf_mat({
		"color_a": Color(0.030, 0.190, 0.155),
		"color_b": Color(0.060, 0.330, 0.250),
		"sheen": Color(0.55, 0.95, 0.78),
		"stripe_width": 88.0,
		"stripe_strength": 0.55,
		"mottling": 0.28,
		"vein_strength": 0.22,
		"roughness_val": 0.82,
		"metallic_val": 0.02,
	})
	_box(Vector3(inner["width"], 0.5, inner["height"]), Vector3(inner["x"] + inner["width"] * 0.5, 0.25, inner["y"] + inner["height"] * 0.5), turf_inner, Vector3.ZERO, _field_root)

	# ── 左右外场（凹字形）：鎏金玄铜赛槽（暖琥珀，和原 2D 橙黄外场语义一致）
	var turf_outer := _turf_mat({
		"color_a": Color(0.285, 0.175, 0.075),
		"color_b": Color(0.465, 0.310, 0.130),
		"sheen": Color(1.0, 0.80, 0.42),
		"stripe_width": 52.0,
		"stripe_strength": 0.42,
		"mottling": 0.20,
		"vein_strength": 0.42,
		"roughness_val": 0.40,
		"metallic_val": 0.55,
	})
	for outer_key in ["LEFT_OUTER", "RIGHT_OUTER"]:
		var outer: Dictionary = Zone.LEFT_OUTER if outer_key == "LEFT_OUTER" else Zone.RIGHT_OUTER
		for part_key in ["main", "top_arm", "bot_arm"]:
			var r: Dictionary = outer[part_key]
			_box(Vector3(r["width"], 0.5, r["height"]), Vector3(r["x"] + r["width"] * 0.5, 0.25, r["y"] + r["height"] * 0.5), turf_outer, Vector3.ZERO, _field_root)


# ── 白线：位置/宽度/路径全部读自 field_zone.gd（不改规则） ──
var _line_count: int = 0

func _build_white_lines() -> void:
	_lines_root = Node3D.new()
	_lines_root.name = "WhiteLines"
	_world.add_child(_lines_root)
	_line_count = 0

	var fw: float = Zone.FIELD_WIDTH
	var fh: float = Zone.FIELD_HEIGHT

	# 外边界 1300×780（2D: 3px）
	_line(Vector2(-fw * 0.5, -fh * 0.5), Vector2(fw * 0.5, -fh * 0.5), 7.0)
	_line(Vector2(fw * 0.5, -fh * 0.5), Vector2(fw * 0.5, fh * 0.5), 7.0)
	_line(Vector2(fw * 0.5, fh * 0.5), Vector2(-fw * 0.5, fh * 0.5), 7.0)
	_line(Vector2(-fw * 0.5, fh * 0.5), Vector2(-fw * 0.5, -fh * 0.5), 7.0)

	# 内场矩形 760×520（2D: 2px）
	var inner: Dictionary = Zone.INNER
	var x0: float = inner["x"]
	var y0: float = inner["y"]
	var x1: float = x0 + inner["width"]
	var y1: float = y0 + inner["height"]
	_rect_lines(Rect2(x0, y0, inner["width"], inner["height"]), 5.0)

	# 中线（2D: ColorRect 4px 宽，起止 y=-260..260）
	_line(Vector2(0.0, y0), Vector2(0.0, y1), 5.0)

	# 中圈（2D: 半径 60，64 段）
	var segments := 64
	var radius: float = Zone.CENTER_CIRCLE_RADIUS
	for i in segments:
		var a1 := TAU * float(i) / float(segments)
		var a2 := TAU * float(i + 1) / float(segments)
		_line(Vector2(cos(a1), sin(a1)) * radius, Vector2(cos(a2), sin(a2)) * radius, 4.2, false)

	# 左右凹字形外场边框（沿 DSH 原 13 点路径）
	for outer_key in ["LEFT_OUTER", "RIGHT_OUTER"]:
		var outer: Dictionary = Zone.LEFT_OUTER if outer_key == "LEFT_OUTER" else Zone.RIGHT_OUTER
		var pts := _outer_polyline(outer)
		for i in range(pts.size() - 1):
			_line(pts[i], pts[i + 1], 5.0)
		# 首尾闭合
		_line(pts[pts.size() - 1], pts[0], 5.0)


func _rect_lines(rect: Rect2, width: float) -> void:
	var p0 := rect.position
	var p1 := Vector2(rect.position.x + rect.size.x, rect.position.y)
	var p2 := rect.position + rect.size
	var p3 := Vector2(rect.position.x, rect.position.y + rect.size.y)
	_line(p0, p1, width)
	_line(p1, p2, width)
	_line(p2, p3, width)
	_line(p3, p0, width)


func _outer_polyline(outer: Dictionary) -> Array:
	# 与 scripts/battle/field_zone.gd::_draw_outer_field_border 相同的 13 点顺序
	var m: Dictionary = outer["main"]
	var ta: Dictionary = outer["top_arm"]
	var ba: Dictionary = outer["bot_arm"]
	var arms_on_right: bool = float(ta["x"]) > float(m["x"])
	var pts: Array = []
	if arms_on_right:
		var main_left: float = m["x"]
		var main_right: float = m["x"] + m["width"]
		var arm_right: float = ta["x"] + ta["width"]
		pts.append(Vector2(main_left, m["y"]))
		pts.append(Vector2(main_right, m["y"]))
		pts.append(Vector2(main_right, ta["y"]))
		pts.append(Vector2(arm_right, ta["y"]))
		pts.append(Vector2(arm_right, ta["y"] + ta["height"]))
		pts.append(Vector2(main_right, ta["y"] + ta["height"]))
		pts.append(Vector2(main_right, ba["y"]))
		pts.append(Vector2(arm_right, ba["y"]))
		pts.append(Vector2(arm_right, ba["y"] + ba["height"]))
		pts.append(Vector2(main_right, ba["y"] + ba["height"]))
		pts.append(Vector2(main_right, m["y"] + m["height"]))
		pts.append(Vector2(main_left, m["y"] + m["height"]))
		pts.append(Vector2(main_left, m["y"]))
	else:
		var main_right2: float = m["x"] + m["width"]
		var main_left2: float = m["x"]
		var arm_left: float = ta["x"]
		pts.append(Vector2(main_right2, m["y"]))
		pts.append(Vector2(main_left2, m["y"]))
		pts.append(Vector2(main_left2, ta["y"]))
		pts.append(Vector2(arm_left, ta["y"]))
		pts.append(Vector2(arm_left, ta["y"] + ta["height"]))
		pts.append(Vector2(main_left2, ta["y"] + ta["height"]))
		pts.append(Vector2(main_left2, ba["y"]))
		pts.append(Vector2(arm_left, ba["y"]))
		pts.append(Vector2(arm_left, ba["y"] + ba["height"]))
		pts.append(Vector2(main_left2, ba["y"] + ba["height"]))
		pts.append(Vector2(main_left2, m["y"] + m["height"]))
		pts.append(Vector2(main_right2, m["y"] + m["height"]))
		pts.append(Vector2(main_right2, m["y"]))
	return pts


func _line(a: Vector2, b: Vector2, width: float, count: bool = true) -> void:
	var va := Vector3(a.x, 0.0, a.y)
	var vb := Vector3(b.x, 0.0, b.y)
	var d := vb - va
	var length := d.length()
	if length < 0.01:
		return
	var mid := (va + vb) * 0.5
	var y := 0.68
	_box(Vector3(length, 0.30, width), Vector3(mid.x, y, mid.z), _mat_line, Vector3(0.0, rad_to_deg(atan2(-d.z, d.x)), 0.0), _lines_root)
	if count:
		_line_count += 1


# ════════════════════════════════════════════════════════════════
# 外饰 1：环形看台（4 级阶座）
# ════════════════════════════════════════════════════════════════
func _build_tribunes() -> void:
	var tribune := Node3D.new()
	tribune.name = "Tribunes"
	_world.add_child(tribune)
	var tier_mat := _std_mat(Color(0.075, 0.105, 0.155), 0.42, 0.44)
	var tier_top_mat := _std_mat(Color(0.115, 0.155, 0.215), 0.36, 0.50)
	var tiers := [
		{"r": 942.0, "w": 64.0, "top": 22.0},
		{"r": 1006.0, "w": 64.0, "top": 48.0},
		{"r": 1070.0, "w": 64.0, "top": 74.0},
		{"r": 1134.0, "w": 64.0, "top": 100.0},
	]
	for ti in tiers.size():
		var tier: Dictionary = tiers[ti]
		var r: float = tier["r"]
		var w: float = tier["w"]
		var top_y: float = tier["top"]
		var n := 64
		for i in n:
			var a := TAU * float(i) / float(n)
			var pos := Vector3(cos(a) * r, top_y - 15.0, sin(a) * r)
			_box(Vector3(w, 30.0, TAU * r / n + 2.4), pos, tier_mat, Vector3(0.0, -rad_to_deg(a), 0.0), tribune)
		# 台缘嵌灯：每级一条细光环（冷蓝 / 暖金交替）
		var trim_col := Color(1.0, 0.76, 0.40) if ti % 2 == 0 else Color(0.44, 0.82, 1.0)
		_torus(r + w * 0.5, 2.2, Vector3(0.0, top_y + 0.6, 0.0), _glow_mat(trim_col, 1.5), Vector3.ZERO, tribune, 96, 8)
		# 座席灯点（观众席微光）
		var count := 14 + ti * 4
		for k in count:
			var a2 := TAU * float(k) / float(count) + float(ti) * 0.17
			var rr := r - 8.0 + float(ti % 2) * 4.0
			var col2: Color = ELEMENTS[(k + ti * 2) % ELEMENTS.size()]["color"]
			_sphere(2.4, Vector3(cos(a2) * rr, top_y + 3.0, sin(a2) * rr), _glow_mat(col2, 1.8), Vector3.ONE, tribune, 6, 3)
	# 看台外侧挡墙/金色腰线（环形盒段，不能再用实心圆柱——会盖住整个赛场）
	_torus(1176.0, 6.0, Vector3(0.0, 86.0, 0.0), _mat_gold, Vector3.ZERO, tribune, 128, 10)
	var wall_n := 64
	var wall_r := 1202.0
	for i in wall_n:
		var a3 := TAU * float(i) / float(wall_n)
		_box(Vector3(32.0, 122.0, TAU * wall_r / float(wall_n) + 2.6), Vector3(cos(a3) * wall_r, 36.0, sin(a3) * wall_r), tier_mat, Vector3(0.0, -rad_to_deg(a3), 0.0), tribune)
	_torus(1218.0, 5.0, Vector3(0.0, 100.0, 0.0), _mat_gold, Vector3.ZERO, tribune, 128, 10)


# ════════════════════════════════════════════════════════════════
# 外饰 2：六元素源能碑
# ════════════════════════════════════════════════════════════════
func _build_pylons() -> void:
	var root := Node3D.new()
	root.name = "ElementPylons"
	_world.add_child(root)
	for i in ELEMENTS.size():
		var e: Dictionary = ELEMENTS[i]
		var c: Color = e["color"]
		var base: Vector3 = e["pos"]
		var node := Node3D.new()
		node.name = "Pylon_" + str(e["en"])
		node.position = base
		root.add_child(node)
		# 基座：三层六边形台座 + 金边
		_cyl(52.0, 62.0, 14.0, Vector3(0.0, 7.0, 0.0), _mat_ivory, Vector3.ZERO, 6, node)
		_cyl(38.0, 46.0, 12.0, Vector3(0.0, 20.0, 0.0), _mat_dark, Vector3.ZERO, 6, node)
		_torus(50.0, 3.0, Vector3(0.0, 14.5, 0.0), _mat_gold, Vector3.ZERO, node, 24, 8)
		# 碑身：六棱深色金属柱，嵌元素色光槽
		_cyl(15.0, 23.0, 176.0, Vector3(0.0, 114.0, 0.0), _mat_dark, Vector3.ZERO, 6, node)
		_torus(24.0, 3.0, Vector3(0.0, 60.0, 0.0), _mat_gold, Vector3.ZERO, node, 24, 8)
		_torus(22.0, 2.6, Vector3(0.0, 168.0, 0.0), _mat_gold, Vector3.ZERO, node, 24, 8)
		# 面向场内/镜头的一面光槽
		var toward := -base.normalized()
		var yaw := atan2(toward.x, toward.z)
		var glow_mat := _glow_mat(c, 2.4)
		_box(Vector3(5.0, 90.0, 3.0), Vector3(0.0, 120.0, 0.0) + toward * 20.0, glow_mat, Vector3(0.0, rad_to_deg(yaw), 0.0), node)
		# 悬浮元素晶核（八面体：两个六棱锥）
		var crystal := Node3D.new()
		crystal.position = Vector3(0.0, 262.0, 0.0)
		node.add_child(crystal)
		var cm := _glow_mat(c, 3.0)
		_cyl(0.0, 18.0, 34.0, Vector3(0.0, -17.0, 0.0), cm, Vector3.ZERO, 6, crystal)
		_cyl(18.0, 0.0, 34.0, Vector3(0.0, 17.0, 0.0), cm, Vector3.ZERO, 6, crystal)
		# 元素色光环（两道交叉，缓慢旋转）
		var ring1 := _torus(42.0, 2.4, Vector3.ZERO, _glow_mat(c, 1.7), Vector3(62.0, 0.0, 0.0), crystal, 32, 8)
		var ring2 := _torus(52.0, 1.6, Vector3.ZERO, _glow_mat(c.lightened(0.25), 1.3), Vector3(-58.0, 30.0, 20.0), crystal, 32, 8)
		_spinners.append({"node": ring1, "speed": 0.35 + 0.05 * i})
		_spinners.append({"node": ring2, "speed": -0.24 - 0.04 * i})
		_bobbers.append({"node": crystal, "base_y": 262.0, "amp": 7.0, "phase": i * 1.05, "speed": 0.9})
		# 元素名（中文 + 英文）
		var lb := _label3d(str(e["name"]), Vector3(0.0, 342.0, 0.0), 76, 0.62, c.lightened(0.35), node, 12)
		lb.name = "NameLabel"
		_label3d(str(e["en"]), Vector3(0.0, 314.0, 0.0), 34, 0.5, Color(0.88, 0.93, 1.0, 0.85), node, 8)
		# 点光
		var light := OmniLight3D.new()
		light.position = Vector3(0.0, 265.0, 0.0)
		light.light_color = c
		light.light_energy = 1.35
		light.omni_range = 420.0
		light.omni_attenuation = 1.4
		light.shadow_enabled = false
		node.add_child(light)
		# 碑顶向天的细光柱（半透明）
		var beam_mat := _glow_mat(c, 0.9)
		beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		beam_mat.albedo_color.a = 0.16
		_cyl(2.2, 8.0, 320.0, Vector3(0.0, 500.0, 0.0), beam_mat, Vector3.ZERO, 6, node)


# ════════════════════════════════════════════════════════════════
# 外饰 3：恒源手环巨环门（六槽 · 溯源之核）
# ════════════════════════════════════════════════════════════════
func _build_handring_gate() -> void:
	var gate := Node3D.new()
	gate.name = "OriginGate"
	gate.position = Vector3(0.0, 0.0, -742.0)
	_world.add_child(gate)

	# 两侧金纹门柱
	for sx in [-1.0, 1.0]:
		var px: float = sx * 282.0
		_cyl(30.0, 40.0, 16.0, Vector3(px, 8.0, 0.0), _mat_ivory, Vector3.ZERO, 8, gate)
		_cyl(22.0, 30.0, 238.0, Vector3(px, 135.0, 0.0), _mat_dark, Vector3.ZERO, 8, gate)
		_torus(27.0, 3.2, Vector3(px, 60.0, 0.0), _mat_gold, Vector3.ZERO, gate, 24, 8)
		_torus(25.0, 3.2, Vector3(px, 220.0, 0.0), _mat_gold, Vector3.ZERO, gate, 24, 8)
		_box(Vector3(5.0, 150.0, 3.0), Vector3(px, 140.0, 24.0), _glow_mat(Color(0.52, 0.86, 1.0), 1.8), Vector3.ZERO, gate)
		_cyl(0.0, 26.0, 34.0, Vector3(px, 270.0, 0.0), _mat_gold, Vector3.ZERO, 6, gate)

	# 巨环（竖直 XY 平面）——恒源手环：半圆金属环 + 六道凹槽随属性亮起
	var ring_root := Node3D.new()
	ring_root.name = "HandRing"
	ring_root.position = Vector3(0.0, 280.0, 0.0)
	gate.add_child(ring_root)
	_torus(244.0, 15.0, Vector3.ZERO, _mat_metal, Vector3(90.0, 0.0, 0.0), ring_root, 96, 14)
	# 金边外沿（真实外径 244、管 15 → 中径 229；再叠两道金线）
	_torus(233.0, 2.2, Vector3(0.0, 0.0, 0.0), _mat_gold, Vector3(90.0, 0.0, 0.0), ring_root, 96, 8)
	_torus(252.0, 2.0, Vector3(0.0, 0.0, 0.0), _mat_gold, Vector3(90.0, 0.0, 0.0), ring_root, 96, 8)
	# 六道凹槽（元素色亮块，沿环内侧 60° 均布）
	for i in 6:
		var a := -PI * 0.5 + TAU * float(i) / 6.0
		var c: Color = ELEMENTS[i]["color"]
		var slot := _box(Vector3(13.0, 28.0, 9.0), Vector3(cos(a) * 202.0, sin(a) * 202.0, 6.0), _glow_mat(c, 2.6), Vector3(0.0, 0.0, rad_to_deg(a - PI * 0.5)), ring_root)
		slot.name = "Slot_" + str(i)
		# 凹槽小底座（深色金属边框）
		_box(Vector3(24.0, 42.0, 7.0), Vector3(cos(a) * 202.0, sin(a) * 202.0, 1.0), _mat_gold, Vector3(0.0, 0.0, rad_to_deg(a - PI * 0.5)), ring_root)
	_spinners.append({"node": ring_root, "speed": 0.10})

	# 溯源之核：浮在环心的六棱晶核 + 光晕
	var core := Node3D.new()
	core.position = Vector3(0.0, 280.0, 14.0)
	gate.add_child(core)
	var core_mat := _glow_mat(Color(0.92, 0.96, 1.0), 2.8)
	_cyl(0.0, 26.0, 46.0, Vector3(0.0, -23.0, 0.0), core_mat, Vector3.ZERO, 6, core)
	_cyl(26.0, 0.0, 46.0, Vector3(0.0, 23.0, 0.0), core_mat, Vector3.ZERO, 6, core)
	var core_ring := _torus(46.0, 2.4, Vector3.ZERO, _glow_mat(Color(0.78, 0.56, 1.0), 2.2), Vector3(70.0, 0.0, 0.0), core, 40, 8)
	_spinners.append({"node": core_ring, "speed": 0.6})
	_bobbers.append({"node": core, "base_y": 280.0, "amp": 10.0, "phase": 0.0, "speed": 1.1})
	var light := OmniLight3D.new()
	light.position = Vector3(0.0, 280.0, 60.0)
	light.light_color = Color(0.86, 0.88, 1.0)
	light.light_energy = 2.2
	light.omni_range = 620.0
	light.omni_attenuation = 1.3
	light.shadow_enabled = false
	gate.add_child(light)

	# 门楣：场名 + 拉丁副标（压到默认机位可见高度）
	var title := _label3d("恒源星火场", Vector3(0.0, 594.0, 0.0), 100, 0.56, Color(1.0, 0.91, 0.74), gate, 14)
	title.name = "VenueTitle"
	_label3d("HENGYUAN   ·   STARFIRE   ARENA", Vector3(0.0, 548.0, 0.0), 32, 0.46, Color(0.80, 0.90, 1.0), gate, 8)


# ════════════════════════════════════════════════════════════════
# 外饰 4：远景高级文明残骸环
# ════════════════════════════════════════════════════════════════
func _build_debris_ring() -> void:
	var root := Node3D.new()
	root.name = "AncientDebris"
	root.position = Vector3(780.0, 430.0, -3650.0)
	root.rotation_degrees = Vector3(10.0, -16.0, -14.0)
	_world.add_child(root)
	var mat := _std_mat(Color(0.055, 0.070, 0.100), 0.65, 0.40)
	var glow := _glow_mat(Color(0.58, 0.36, 0.95), 1.25)
	var count := 26
	var radius := 760.0
	for i in count:
		if i % 9 == 4 or i % 9 == 5:
			continue  # 断裂缺口
		var a := -PI * 0.62 + (PI * 1.24) * float(i) / float(count - 1)
		var pos := Vector3(cos(a) * radius, sin(a) * radius, 0.0)
		var len := 70.0 + 26.0 * sin(float(i) * 1.7)
		_box(Vector3(len, 26.0, 34.0), pos, mat, Vector3(0.0, 0.0, rad_to_deg(a + PI * 0.5)), root)
		_box(Vector3(len * 0.55, 4.0, 36.0), pos + Vector3(cos(a) * 12.0, sin(a) * 26.0, 0.0), glow, Vector3(0.0, 0.0, rad_to_deg(a + PI * 0.5)), root)
		if i % 4 == 0:
			_sphere(16.0, pos + Vector3(cos(a) * 18.0, sin(a) * 42.0, 0.0), mat, Vector3(1.0, 1.0, 2.2), root, 6, 4)


# ════════════════════════════════════════════════════════════════
# 外饰 5：环台灯柱
# ════════════════════════════════════════════════════════════════
func _build_light_spires() -> void:
	var root := Node3D.new()
	root.name = "LightSpires"
	_world.add_child(root)
	for i in 12:
		var a := TAU * float(i) / 12.0 + 0.26
		var r := 1238.0
		var pos := Vector3(cos(a) * r, 0.0, sin(a) * r)
		_cyl(4.0, 7.5, 150.0, pos + Vector3(0.0, 130.0, 0.0), _mat_metal, Vector3.ZERO, 8, root)
		_cyl(0.0, 9.0, 18.0, pos + Vector3(0.0, 214.0, 0.0), _mat_gold, Vector3.ZERO, 6, root)
		_sphere(8.0, pos + Vector3(0.0, 232.0, 0.0), _glow_mat(ELEMENTS[i % 6]["color"], 2.4), Vector3(1.0, 1.35, 1.0), root, 10, 6)
		_torus(20.0, 1.5, pos + Vector3(0.0, 186.0, 0.0), _mat_gold, Vector3.ZERO, root, 24, 6)


# ════════════════════════════════════════════════════════════════
# 外饰 6：源光浮尘（缓慢环绕）
# ════════════════════════════════════════════════════════════════
func _build_motes() -> void:
	var root := Node3D.new()
	root.name = "SourceMotes"
	_world.add_child(root)
	for i in 54:
		var e: Dictionary = ELEMENTS[i % ELEMENTS.size()]
		var c: Color = e["color"]
		var mat := _glow_mat(c, 2.0)
		var r := _rng.randf_range(1.4, 3.4)
		var node := _sphere(r, Vector3.ZERO, mat, Vector3.ONE, root, 6, 3)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_motes.append({
			"node": node,
			"angle": _rng.randf_range(0.0, TAU),
			"radius": _rng.randf_range(560.0, 1320.0),
			"height": _rng.randf_range(24.0, 260.0),
			"speed": _rng.randf_range(0.015, 0.06) * (1.0 if i % 2 == 0 else -1.0),
			"bob": _rng.randf_range(4.0, 18.0),
			"phase": _rng.randf_range(0.0, TAU),
		})


func _update_motes(dt: float) -> void:
	for m in _motes:
		m["angle"] = float(m["angle"]) + float(m["speed"]) * dt
		var a: float = m["angle"]
		var rad: float = m["radius"]
		var n: Node3D = m["node"]
		n.position = Vector3(cos(a) * rad, float(m["height"]) + sin(_time * 0.8 + float(m["phase"])) * float(m["bob"]), sin(a) * rad)


func _update_spinners(dt: float) -> void:
	for s in _spinners:
		var n: Node3D = s["node"]
		if is_instance_valid(n):
			n.rotate_y(float(s["speed"]) * dt)


func _update_bobbers(dt: float) -> void:
	for b in _bobbers:
		var n: Node3D = b["node"]
		if is_instance_valid(n):
			var p: Vector3 = n.position
			p.y = float(b["base_y"]) + sin(_time * float(b["speed"]) + float(b["phase"])) * float(b["amp"])
			n.position = p


# ════════════════════════════════════════════════════════════════
# 角色（源地探索 5 名 Ranger）
# ════════════════════════════════════════════════════════════════
func _spawn_ranger(index: int) -> void:
	if _ranger != null and is_instance_valid(_ranger):
		_ranger.queue_free()
	_ranger_index = clampi(index, 0, RANGER_NAMES.size() - 1)
	_ranger = Ranger.new(_ranger_index + 1)
	_ranger.name = "Ranger_" + RANGER_NAMES[_ranger_index]
	_ranger.scale = Vector3.ONE * RANGER_SCALE
	_world.add_child(_ranger)
	_ranger.position = _ranger_pos
	_ranger.rotation.y = _ranger_yaw
	_ranger.pose(0.0, 0.0, false, Color.WHITE)
	# 角色脚下光环（帮助定位）
	if _ranger.get_node_or_null("FootRing") == null:
		var ring := _torus(34.0, 1.8, Vector3.ZERO, _glow_mat(RANGER_COLORS[_ranger_index], 1.6), Vector3.ZERO, _ranger, 32, 6)
		ring.name = "FootRing"
		ring.position = Vector3(0.0, 0.8, 0.0)
	print("[Venue] 角色切换 -> %s (%d/5)" % [RANGER_NAMES[_ranger_index], _ranger_index + 1])


func _update_player(dt: float) -> void:
	if runtime_mode == RuntimeMode.MATCH:
		return
	if _ranger == null or not is_instance_valid(_ranger):
		return
	var move := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move.y += 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move.y -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move.x += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move.x -= 1.0
	var speed := 0.0
	if move.length() > 0.01:
		move = move.normalized()
		var running: bool = Input.is_key_pressed(KEY_SHIFT)
		speed = RUN_SPEED if running else WALK_SPEED
		# 相机朝向决定移动方向：镜头前 = 屏幕上方
		var fwd := Vector3(-sin(_cam_yaw), 0.0, -cos(_cam_yaw))
		var right := Vector3(cos(_cam_yaw), 0.0, -sin(_cam_yaw))
		var dir := (right * move.x + fwd * move.y).normalized()
		_ranger_pos += dir * speed * dt
		_ranger_pos.x = clampf(_ranger_pos.x, _walk_bounds.position.x, _walk_bounds.position.x + _walk_bounds.size.x)
		_ranger_pos.z = clampf(_ranger_pos.z, _walk_bounds.position.y, _walk_bounds.position.y + _walk_bounds.size.y)
		_ranger_pos.y = 0.12
		_ranger_yaw = lerp_angle(_ranger_yaw, atan2(-dir.x, -dir.z), minf(1.0, dt * 12.0))
	_ranger.position = _ranger_pos
	_ranger.rotation.y = _ranger_yaw
	_ranger.pose(dt, speed / 520.0, false, Color.WHITE)


func _switch_ranger(index: int) -> void:
	_spawn_ranger(index)


# ════════════════════════════════════════════════════════════════
# 比赛运行时对接（默认观览；正式引用时调用 bind_match_runtime）
# ════════════════════════════════════════════════════════════════
## 切为比赛视觉层：停用预览角色/镜头/HUD/输入，规则完全交给 2D field_zone（不复制、不覆盖判定）。
## 可在 add_child 之前或之后调用；传入正式 battle_manager.field_zone 实例作为只读规则源。
func bind_match_runtime(field_zone_ref: Node = null) -> void:
	runtime_mode = RuntimeMode.MATCH
	_rules_ref = field_zone_ref
	_dragging = false
	set_process_unhandled_input(false)
	_dispose_preview_only()
	if is_inside_tree():
		print("[Venue] 比赛视觉层模式已绑定（规则源：%s）" % ("外部 field_zone" if _rules_ref != null else "内部只读查询"))


func is_match_runtime() -> bool:
	return runtime_mode == RuntimeMode.MATCH


## 读当前 2D 坐标所属区（权威=field_zone.gd::get_zone_at；只读，不判罚）
func query_zone_2d(pos2d: Vector2) -> int:
	var rule_source := _rule_source()
	if rule_source == null or not rule_source.has_method("get_zone_at"):
		return int(Zone.ZoneType.BLUE_BOUNDARY)
	return int(rule_source.get_zone_at(pos2d))


func query_playable_2d(pos2d: Vector2) -> bool:
	var rule_source := _rule_source()
	if rule_source == null or not rule_source.has_method("is_in_playable_area"):
		return false
	return bool(rule_source.is_in_playable_area(pos2d))


func _rule_source() -> Node:
	if _rules_ref != null and is_instance_valid(_rules_ref):
		return _rules_ref
	if _rules_probe == null or not is_instance_valid(_rules_probe):
		# 仅用于只读查询 get_zone_at/is_in_playable_area（纯函数，不挂树、不生成视觉）
		_rules_probe = Zone.new()
	return _rules_probe


func _dispose_preview_only() -> void:
	if _ranger != null and is_instance_valid(_ranger):
		_ranger.queue_free()
	_ranger = null
	if _char_light != null and is_instance_valid(_char_light):
		_char_light.queue_free()
	_char_light = null
	if _camera != null and is_instance_valid(_camera):
		_camera.current = false
		_camera.queue_free()
	_camera = null
	if _hud_layer != null and is_instance_valid(_hud_layer):
		_hud_layer.queue_free()
	_hud_layer = null
	_hud = null
	_help_panel = null
	_char_label = null
	_pos_label = null


# ════════════════════════════════════════════════════════════════
# 相机
# ════════════════════════════════════════════════════════════════
func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "VenueCamera"
	_camera.current = true
	_camera.fov = 66.0
	_camera.near = 1.0
	_camera.far = 30000.0
	_world.add_child(_camera)
	# 角色补光：避免逆光下人物太暗（仅小范围暖白点光，跟角色走，不投影）
	_char_light = OmniLight3D.new()
	_char_light.name = "CharacterKey"
	_char_light.light_color = Color(1.0, 0.94, 0.84)
	_char_light.light_energy = 1.9
	_char_light.omni_range = 320.0
	_char_light.omni_attenuation = 1.2
	_char_light.shadow_enabled = false
	_world.add_child(_char_light)
	_char_light.position = _ranger_pos + Vector3(0.0, 120.0, 95.0)


func _update_camera(dt: float) -> void:
	if runtime_mode == RuntimeMode.MATCH or _camera == null:
		return
	var target := _ranger_pos + Vector3(0.0, 62.0, 0.0)
	var cp := cos(_cam_pitch)
	var offset := Vector3(sin(_cam_yaw) * cp, sin(_cam_pitch), cos(_cam_yaw) * cp) * _cam_dist
	_camera.position = target + offset
	_camera.look_at(target + Vector3(0.0, 4.0, 0.0), Vector3.UP)
	if _char_light != null:
		_char_light.position = _ranger_pos + Vector3(0.0, 120.0, 95.0)


# ════════════════════════════════════════════════════════════════
# HUD（用项目 U0 主题/色板；只做浏览提示）
# ════════════════════════════════════════════════════════════════
func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "VenueHUD"
	layer.layer = 20
	add_child(layer)
	_hud_layer = layer
	_hud = Control.new()
	_hud.name = "HudRoot"
	_hud.theme = UiTheme.shared()
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_hud)
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)

	# 左上角：场景标题
	var title := Label.new()
	title.text = "恒源纪元 · 星火赛场"
	title.theme_type_variation = "LblTitle"
	title.position = Vector2(34, 26)
	title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.78))
	title.add_theme_constant_override("outline_size", 8)
	title.add_theme_color_override("font_outline_color", Color(0.03, 0.06, 0.10, 0.9))
	_hud.add_child(title)

	var sub := Label.new()
	sub.text = "HENGYUAN ARENA  ·  星火赛场外观重制  ·  白线取自 field_zone.gd"
	sub.theme_type_variation = "LblCaption"
	sub.position = Vector2(36, 66)
	sub.add_theme_color_override("font_color", Color(0.82, 0.90, 1.0))
	sub.add_theme_constant_override("outline_size", 6)
	sub.add_theme_color_override("font_outline_color", Color(0.03, 0.06, 0.10, 0.9))
	_hud.add_child(sub)

	# 右上角：当前角色
	_char_label = Label.new()
	_char_label.theme_type_variation = "LblTitle"
	_char_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_char_label.position = Vector2(940, 26)
	_char_label.size = Vector2(466, 38)
	_char_label.add_theme_color_override("font_color", Color(0.86, 0.95, 1.0))
	_char_label.add_theme_constant_override("outline_size", 8)
	_char_label.add_theme_color_override("font_outline_color", Color(0.03, 0.06, 0.10, 0.9))
	_hud.add_child(_char_label)

	# 左下角：操作说明面板
	_help_panel = PanelContainer.new()
	_help_panel.name = "HelpPanel"
	_help_panel.position = Vector2(30, 690)
	_help_panel.custom_minimum_size = Vector2(480, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.045, 0.075, 0.12, 0.80)
	sb.border_color = Color(0.80, 0.66, 0.38, 0.85)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	_help_panel.add_theme_stylebox_override("panel", sb)
	_help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_help_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help_panel.add_child(vb)
	var hint := Label.new()
	hint.text = "WASD / 方向键  移动     Shift  奔跑\n鼠标右键拖动  环视      滚轮  推拉镜头\n1-5 / Tab  切换源地角色       R  重置站位与机位       F1  收起/展开本提示"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color(0.90, 0.94, 1.0))
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(hint)

	_pos_label = Label.new()
	_pos_label.theme_type_variation = "LblCaption"
	_pos_label.position = Vector2(34, 862)
	_pos_label.add_theme_color_override("font_color", Color(0.75, 0.85, 0.95))
	_pos_label.add_theme_constant_override("outline_size", 6)
	_pos_label.add_theme_color_override("font_outline_color", Color(0.03, 0.06, 0.10, 0.9))
	_hud.add_child(_pos_label)


func _update_hud() -> void:
	if runtime_mode == RuntimeMode.MATCH or _hud == null:
		return
	if _char_label != null:
		_char_label.text = "当前角色：%s  (%d/%d)" % [RANGER_NAMES[_ranger_index], _ranger_index + 1, RANGER_NAMES.size()]
	if _pos_label != null:
		var zone_idx: int = query_zone_2d(Vector2(_ranger_pos.x, _ranger_pos.z))
		_pos_label.text = "场地坐标 (2D 等价)：x=%.0f  y=%.0f    ·    分区：%s（观览只读）    ·    恒源纪元 v5 / 星火赛" % [
			_ranger_pos.x, _ranger_pos.z, _zone_display_name(zone_idx)]


func _zone_display_name(zone_idx: int) -> String:
	match zone_idx:
		Zone.ZoneType.INNER_FIELD:
			return "内场"
		Zone.ZoneType.OUTER_LEFT:
			return "左外场"
		Zone.ZoneType.OUTER_RIGHT:
			return "右外场"
		_:
			return "蓝色禁区"


func _unhandled_input(event: InputEvent) -> void:
	if runtime_mode == RuntimeMode.MATCH:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_dist = clampf(_cam_dist - 45.0, DIST_MIN, DIST_MAX)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist + 45.0, DIST_MIN, DIST_MAX)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_cam_yaw -= mm.relative.x * 0.0055
		_cam_pitch = clampf(_cam_pitch + mm.relative.y * 0.004, PITCH_MIN, PITCH_MAX)
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).keycode
		if key == KEY_F1:
			_help_panel.visible = not _help_panel.visible
		elif key == KEY_TAB:
			_spawn_ranger((_ranger_index + 1) % RANGER_NAMES.size())
		elif key >= KEY_1 and key <= KEY_5:
			_spawn_ranger(key - KEY_1)
		elif key == KEY_R:
			_ranger_pos = Vector3(0.0, 0.10, 150.0)
			_ranger_yaw = 0.0
			_cam_yaw = 0.0
			_cam_pitch = 0.23
			_cam_dist = 520.0
			_update_camera(0.0)


## 供实机探针/调试直接设机位
func set_view(yaw: float, pitch: float, dist: float) -> void:
	_cam_yaw = yaw
	_cam_pitch = clampf(pitch, PITCH_MIN, PITCH_MAX)
	_cam_dist = clampf(dist, DIST_MIN, DIST_MAX)
	_update_camera(0.0)
