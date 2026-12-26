## 3D 场景桥接总线（battle3d · Phase 2）
## 2D 逻辑层（权威） → 3D 视觉代理层（只读），单向不回写。
## 由 battle_manager._ready 末尾在 USE_3D_SCENE=true 时 spawn，setup() 同步建层。
## 2D 层零逻辑改动：显隐信标 = field_zone.visible（battle_manager 全部显隐块都包含它）；
## 2D 占位视觉（field_zone 场线子节点 / player avatar×3 / ball visual×2）由本层隐藏，碰撞/逻辑不动。
extends Node

const CFG = preload("res://scripts/battle3d/battle3d_const.gd")

var battle_mgr: Node2D = null

var _vp: SubViewport = null            # 3D 渲染视口（独立 World3D）
var _world: Node3D = null              # SubViewport 内世界根
var _cam: Camera3DController = null    # 四模式相机
var _display_layer: CanvasLayer = null # 3D 画面贴回层
var _display_rect: TextureRect = null

var _player_proxies: Dictionary = {}   # player_2d(Node) -> PlayerProxy3D
var _ball_proxy: BallProxy3DV2 = null
var _ball_2d: Node2D = null
var _dbg_tick: int = 0                 # 挂点调试打印节流（步骤④实测用）
var _field_zone: Node2D = null

# 07工单：障碍物 3D 镜像（3D 模式下 2D 色块被全屏贴图遮蔽；同盾先例只读消费，轮询补建/清理）
var _obstacle_manager: Node = null
var _obstacle_proxies: Dictionary = {} # obstacle_2d(Node) -> ObstacleVisual3D
# 07工单·zone段（操控UI-0929-1 已批）：场地效果区 3D 镜像（同上先例，轮询 field_zone_manager.zones）
var _zone_proxies: Dictionary = {}     # zone_2d(Node) -> ZoneVisual3D
# 24号 A1/A2 随行美术：召唤物 3D 镜像（水鲨鱼/魔术白球模型；事件总线订阅补建/清理，召唤系统零改动只读消费）
var _summon_proxies: Dictionary = {}   # summon_2d(Node) -> Node3D
var _summon_bus: Node = null           # battle_event_bus 懒查找缓存（总线战斗内后建）
# 24号 B3 增补（主人令 2026-10-01）：三道具 3D 显示（锅/药/烟花；ITEM_ACQUIRED/USED 只读消费）
var _item_visuals: Dictionary = {}     # pid(int) -> {proxy: Node3D, player: Node, item_id: String}
var _item_bus: Node = null             # 与 _summon_bus 同总线，独立缓存防订阅重复
# D14：快道放置预览 3D 主轨（镜像 2D placer 预览权威位姿；非放置态隐藏）
var _zone_preview_proxy: MeshInstance3D = null

var _placeholders_hidden: bool = false
var _last_field_visible: bool = false
var _hud_label: Label = null
var _fps_timer: float = 0.0  # P5 性能验收：开赛后每 10 秒打印帧率
## 恒源星火场（独立场景）接入开关：默认关闭；置 true 时 _spawn_field_model 改加载场地场景并交规则权威
var use_venue_arena: bool = CFG.USE_VENUE_ARENA
var _venue_model: Node3D = null

## P3：白线双轨实时校验（每帧 6 球员比对 2D field_zone vs 3D FieldRules3D）
const PARITY_CHECK := true
var _field_zone_script: GDScript = null
var _parity_error_count: int = 0
## P4：特效适配器
var _fx_adapter: SkillFx3DAdapter = null
var _aim_cursor: MeshInstance3D = null  # P1 场地投影落点光标（贴地环）
var _fp_crosshair: ColorRect = null     # P2 第一人称中心准星
var _fp_prev_mode: int = 0              # 进 FP 前的相机模式（退出恢复）

## ==================== 构建 ====================

func setup(mgr: Node2D) -> void:
	battle_mgr = mgr
	_field_zone = battle_mgr.field_zone
	_ball_2d = battle_mgr.ball_node
	_build_display()
	_build_world()
	_spawn_field_model()
	_spawn_player_proxies()
	_spawn_ball_proxy()
	_setup_fx_adapter()
	_setup_parity_check()
	_spawn_aim_cursor()
	# 操1 大点5：操作交互反馈 3D 载体（AIM 预览/目标圈；入组供 input_manager 查找）
	var ofb_script: GDScript = load("res://scripts/battle3d/visual/operator_feedback_3d.gd")
	if ofb_script != null:
		var ofb: Node3D = Node3D.new()
		ofb.set_script(ofb_script)
		ofb.name = "OperatorFeedback3D"
		add_child(ofb)
	# 13-C 基础 UI：盾本体 3D 主件（订阅盾生成信号，代理表每帧同步 2D 盾体位姿）
	var om = battle_mgr.get_node_or_null("ObstacleManager") if battle_mgr != null else null
	if om != null and om.has_signal("player_shield_spawned"):
		om.player_shield_spawned.connect(_on_shield_spawned_3d)
	# 07工单：障碍物 3D 镜像（不接信号，_sync_obstacles 每帧轮询 obstacles 数组，obstacle_manager 零改动）
	if om != null:
		_obstacle_manager = om
	# 07工单·zone段：zone manager 经 battle_mgr.field_zone_manager 属性直取（zones 数组每帧轮询）
	print("[Bridge3D] ✅ 3D 场景层构建完成 (players=%d)" % _player_proxies.size())

## P1 场地投影落点光标：贴地环（黄=瞄准中，红=路径标中球员），显示在鼠标地面投影处
func _spawn_aim_cursor() -> void:
	_aim_cursor = MeshInstance3D.new()
	_aim_cursor.name = "AimCursor"
	var torus := TorusMesh.new()
	torus.inner_radius = 14.0
	torus.outer_radius = 20.0
	_aim_cursor.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.85, 0.2, 0.85)
	mat.no_depth_test = false
	_aim_cursor.material_override = mat
	_aim_cursor.visible = false
	_world.add_child(_aim_cursor)


## battle_manager 瞄准时每帧调用；pos2d=鼠标地面投影点（2D 坐标 1:1）
func set_aim_cursor(show: bool, pos2d: Vector2, highlight: bool = false) -> void:
	if _aim_cursor == null or _world == null:
		return
	_aim_cursor.visible = show and _world.visible
	if _aim_cursor.visible:
		_aim_cursor.global_position = Vector3(pos2d.x, 0.6, pos2d.y)
		var mat := _aim_cursor.material_override as StandardMaterial3D
		if mat:
			mat.albedo_color = Color(1.0, 0.25, 0.2, 0.95) if highlight else Color(1.0, 0.85, 0.2, 0.85)


## P2 第一人称：读 input_manager.fp_mode 切相机、喂视角参数、准星显隐
## （2D 权威：FP 状态全部存 2D 层 input_manager，bridge 只读渲染）
func _sync_fp_mode(_delta: float) -> void:
	if _cam == null:
		return
	var input_mgr = battle_mgr.input_mgr if battle_mgr else null
	var want_fp: bool = input_mgr != null and input_mgr.get("fp_mode") == true
	var ctrl = battle_mgr.input_mgr.controlled_player if input_mgr != null else null

	if want_fp and _cam.mode != Camera3DController.Mode.FIRST_PERSON:
		_fp_prev_mode = _cam.mode
		_cam.set_mode(Camera3DController.Mode.FIRST_PERSON)
		_show_fp_crosshair(true)
	elif not want_fp and _cam.mode == Camera3DController.Mode.FIRST_PERSON:
		_cam.set_mode(_fp_prev_mode as Camera3DController.Mode)
		_show_fp_crosshair(false)
		_set_fp_own_proxy_visible(true, null)  # 退出：恢复全部代理可见
		return
	if not want_fp or ctrl == null:
		return

	# FP 期间隐藏自机代理（标准 FPS 做法：低头/转身不再穿模看到自己身体内部；
	# 每帧强制——兼容 FP 中 Tab 换人/代理重建）
	_set_fp_own_proxy_visible(false, ctrl)

	# 每帧喂视角数据（球员移动+鼠标转动）
	_cam.fp_pos2d = ctrl.global_position
	_cam.fp_height_z = ctrl.get("z_height") + 60.0  # 眼高=跳跃高度+60
	_cam.fp_yaw = input_mgr.fp_yaw
	_cam.fp_pitch = input_mgr.fp_pitch

	# 准星高亮：视线直线命中预览（复用 preview_path_hits）
	if _cam.mode == Camera3DController.Mode.FIRST_PERSON:
		var hits: Array = battle_mgr.ball_node.preview_path_hits(
			ctrl.global_position, _cam.fp_height_z, rad_to_deg(input_mgr.fp_pitch),
			600.0, Vector2(cos(input_mgr.fp_yaw), sin(input_mgr.fp_yaw)),
			battle_mgr._get_all_players())
		if _fp_crosshair:
			_fp_crosshair.color = Color(1.0, 0.25, 0.2) if not hits.is_empty() else Color(1.0, 1.0, 1.0, 0.9)


## P2 准星（屏心十字块，CanvasLayer 上叠）
func _show_fp_crosshair(show_it: bool) -> void:
	if show_it and _fp_crosshair == null:
		_fp_crosshair = ColorRect.new()
		_fp_crosshair.size = Vector2(6, 6)
		_fp_crosshair.color = Color(1, 1, 1, 0.9)
		_display_layer.add_child(_fp_crosshair)
	if _fp_crosshair:
		var vp_size: Vector2 = get_viewport().size if get_viewport() else Vector2(1440, 900)
		_fp_crosshair.position = vp_size / 2.0 - Vector2(3, 3)
		_fp_crosshair.visible = show_it
		if show_it:
			_fp_crosshair.color = Color(1, 1, 1, 0.9)  # 重置为白色


## P2 FP 自机代理显隐：visible=true 时恢复全部；false 时只藏 controlled（换人也正确）
func _set_fp_own_proxy_visible(visible_flag: bool, controlled) -> void:
	for p2d in _player_proxies:
		var proxy = _player_proxies[p2d]
		if proxy == null or not is_instance_valid(proxy):
			continue
		var is_own: bool = visible_flag == false and p2d == controlled
		proxy.visible = not is_own


func _setup_fx_adapter() -> void:
	var adapter_script: GDScript = load("res://scripts/battle3d/visual/skill_fx_3d_adapter.gd")
	_fx_adapter = adapter_script.new()
	_fx_adapter.name = "SkillFx3DAdapter"
	add_child(_fx_adapter)
	_fx_adapter.setup(_player_proxies, _ball_proxy, _ball_2d, battle_mgr.spirit_system)

func _setup_parity_check() -> void:
	if PARITY_CHECK and _field_zone != null:
		_field_zone_script = _field_zone.get_script()
		print("[Bridge3D] P3 双轨白线校验已开启")

func _build_display() -> void:
	_display_layer = CanvasLayer.new()
	_display_layer.name = "Bridge3DDisplay"
	_display_layer.layer = 1  # HUD(layer=10)之下、2D 场景之上
	add_child(_display_layer)
	_display_rect = TextureRect.new()
	_display_rect.name = "Bridge3DRect"
	_display_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_display_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_display_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 不挡鼠标（瞄准/UI 依赖）
	_display_layer.add_child(_display_rect)

func _build_world() -> void:
	_vp = SubViewport.new()
	_vp.name = "Bridge3DViewport"
	# 踩坑三件套：独立 World3D + Environment + UPDATE_ALWAYS
	_vp.world_3d = World3D.new()
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var win := DisplayServer.window_get_size()
	_vp.size = Vector2i(maxi(win.x, 64), maxi(win.y, 64))  # headless 下窗口尺寸为 0，兜底
	_vp.handle_input_locally = false
	add_child(_vp)

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.38, 0.45, 0.55)
	sky_mat.sky_horizon_color = Color(0.65, 0.67, 0.7)
	sky_mat.ground_bottom_color = Color(0.2, 0.17, 0.13)
	sky_mat.ground_horizon_color = Color(0.65, 0.67, 0.7)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color(1.0, 1.0, 1.0)
	env.ambient_light_energy = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	_world = Node3D.new()
	_world.name = "Bridge3DWorld"
	_vp.add_child(_world)
	_world.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "SunLight"
	sun.rotation_degrees = Vector3(-45.0, 90.0, 0.0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	_world.add_child(sun)

	var cam_script: GDScript = load("res://scripts/battle3d/visual/camera_3d_controller.gd")
	_cam = cam_script.new()
	_world.add_child(_cam)
	_cam.setup(Camera3DController.Mode.UNITY)
	_display_rect.texture = _vp.get_texture()

func _spawn_field_model() -> void:
	if use_venue_arena:
		_spawn_venue_field_model()
		return
	var scene: PackedScene = load(CFG.FIELD_GLB_PATH)
	if scene == null:
		push_error("[Bridge3D] 球场 GLB 加载失败")
		return
	var field := scene.instantiate()
	field.name = "BattleFieldModel"
	if field is Node3D:
		(field as Node3D).position = CFG.FIELD_ROOT_OFFSET
		(field as Node3D).scale = Vector3.ONE
	_world.add_child(field)
	_apply_field_materials(field)


## 恒源星火场模式（默认关；验收后由 CFG.USE_VENUE_ARENA=true 启用）
## 场地场景以 1:1 世界坐标放在桥的 _world 原点，预览角色/镜头/HUD 由 bind_match_runtime 停用；
## 规则与判罚仍完全由 2D field_zone（_field_zone）负责；桥自己的相机/球员代理/双轨校验照旧。
func _spawn_venue_field_model() -> void:
	var scene: PackedScene = load("res://scenes/venue/arena_venue.tscn")
	if scene == null:
		push_error("[Bridge3D] 恒源星火场场景加载失败")
		return
	var venue: Node3D = scene.instantiate()
	venue.name = "BattleVenueModel"
	if venue.has_method("bind_match_runtime"):
		venue.bind_match_runtime(_field_zone)
	_world.add_child(venue)
	_venue_model = venue
	# 场地自带 WorldEnvironment/天空与主辅光；移除桥的占位环境与 SunLight，避免同 World3D 双环境。
	for c in _world.get_children():
		if c == venue:
			continue
		if c is WorldEnvironment or (c is DirectionalLight3D and c.name == "SunLight"):
			_world.remove_child(c)
			c.queue_free()
	print("[Bridge3D] 🏟 恒源星火场视觉层已加载（开关 use_venue_arena=true；2D 规则权威不变）")

func _spawn_player_proxies() -> void:
	var all: Array = battle_mgr.team_a_players + battle_mgr.team_b_players
	for p in all:
		if p == null or not is_instance_valid(p):
			continue
		var proxy := PlayerProxy3D.new()
		_world.add_child(proxy)
		var team_color := TEAM_COLOR_A if p.team == "a" else TEAM_COLOR_B
		proxy.setup(str(p.character_id), team_color)
		_attach_name_label(proxy, p)
		proxy.sync_from_2d(p.global_position, Vector2.ZERO, Vector2(1.0 if p.team == "a" else -1.0, 0.0))
		_player_proxies[p] = proxy

const TEAM_COLOR_A := Color(0.2, 0.45, 0.95, 0.8)
const TEAM_COLOR_B := Color(0.95, 0.3, 0.3, 0.8)

func _spawn_ball_proxy() -> void:
	if _ball_2d == null:
		push_warning("[Bridge3D] ball_node 为空，跳过球代理")
		return
	_ball_proxy = BallProxy3DV2.new()
	_world.add_child(_ball_proxy)
	_ball_proxy.setup()
	_ball_proxy.set_idle(_ball_2d.global_position)

## 球场材质分组（P1 验证过的 17 规则，同 unity_scene_parity_test）
func _apply_field_materials(field: Node) -> void:
	var mats := {}
	_make_mat(mats, "grass", Color(0.12, 0.38, 0.12), 0.9, 0.0)
	_make_mat(mats, "street", Color(0.45, 0.45, 0.42), 0.95, 0.0)
	_make_mat(mats, "wall", Color(0.0, 0.65, 0.75), 0.3, 0.1)
	_make_mat(mats, "line", Color(0.0, 0.7, 0.8), 0.5, 0.0)
	_make_mat(mats, "foliage_dark", Color(0.05, 0.32, 0.08), 0.85, 0.0)
	_make_mat(mats, "foliage_mid", Color(0.08, 0.42, 0.12), 0.8, 0.0)
	_make_mat(mats, "foliage_light", Color(0.12, 0.52, 0.15), 0.75, 0.0)
	_make_mat(mats, "trunk", Color(0.45, 0.28, 0.12), 0.9, 0.0)
	_make_mat(mats, "lamp_pole", Color(0.12, 0.12, 0.15), 0.2, 0.9)
	_make_mat(mats, "lamp_head", Color(1.0, 0.88, 0.45), 0.5, 0.0)
	var rules := [
		["Grass", "grass"], ["Street", "street"], ["Wall", "wall"], ["Trunk", "trunk"],
		["F1", "foliage_dark"], ["Foliage_1", "foliage_dark"],
		["F2", "foliage_mid"], ["Foliage_2", "foliage_mid"],
		["F3", "foliage_light"], ["Foliage_3", "foliage_light"],
		["Tree", "foliage_mid"], ["Foliage", "foliage_mid"],
		["Pole", "lamp_pole"], ["Post", "lamp_pole"],
		["Head", "lamp_head"], ["Bulb", "lamp_head"], ["Lamp", "lamp_head"],
	]
	_apply_materials_recursive(field, mats, rules)

func _make_mat(mats: Dictionary, key: String, color: Color, rough: float, metal: float) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	mat.metallic = metal
	mats[key] = mat

func _apply_materials_recursive(node: Node, mats: Dictionary, rules: Array) -> void:
	if node is MeshInstance3D:
		var node_name: String = node.name
		var mat: StandardMaterial3D = null
		for rule in rules:
			if rule[0] in node_name:
				mat = mats[rule[1]]
				break
		if mat == null:
			mat = mats["line"]
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for surf in range(mi.mesh.get_surface_count()):
				mi.mesh.surface_set_material(surf, mat)
	for child in node.get_children():
		_apply_materials_recursive(child, mats, rules)

## ==================== 每帧：显隐信标 + 同步 ====================

func _process(delta: float) -> void:
	if battle_mgr == null or _field_zone == null:
		return
	_sync_shields()
	_sync_obstacles()
	_sync_zones()
	_sync_summons()
	_sync_item_visuals()
	_sync_zone_preview()
	_sync_command_selection()
	_sync_ball_firework_form()
	# 换人重建检测：不受 field_visible 限制（备战阶段换人也要重建，开赛即正确）
	_check_roster_rebuild()
	var field_visible: bool = _field_zone.visible
	if field_visible != _last_field_visible:
		_last_field_visible = field_visible
		_on_battle_visuals_changed(field_visible)
	if not field_visible:
		return  # 备战/中场/结算：3D 层已隐，跳过同步
	_sync_players()
	_sync_ball()
	_sync_camera()
	_sync_fp_mode(delta)
	_fps_timer += delta
	if _fps_timer >= 10.0:
		_fps_timer = 0.0
		print("[P5][Perf] FPS=%d proxies=%d 双轨错误=%d" % [
			Engine.get_frames_per_second(), _player_proxies.size(), _parity_error_count])
	if PARITY_CHECK:
		_parity_tick()

var _shield_proxies: Dictionary = {}   # 13-C：{2D盾: 3D代理}


func _on_shield_spawned_3d(shield: StaticBody2D) -> void:
	if shield == null or not is_instance_valid(shield) or _shield_proxies.has(shield):
		return
	var vis_script: GDScript = load("res://scripts/battle3d/visual/shield_visual_3d.gd")
	if vis_script == null:
		return
	var proxy: Node3D = Node3D.new()
	proxy.set_script(vis_script)
	_world.add_child(proxy)
	proxy.setup(shield)
	_shield_proxies[shield] = proxy


func _sync_shields() -> void:
	var dead: Array = []
	for shield2d in _shield_proxies:
		var proxy = _shield_proxies[shield2d]
		if shield2d == null or not is_instance_valid(shield2d) or proxy == null or not is_instance_valid(proxy):
			dead.append(shield2d)
			continue
		proxy.sync_from_2d(shield2d.global_position, shield2d.rotation)
	for shield2d in dead:
		var proxy = _shield_proxies[shield2d]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_shield_proxies.erase(shield2d)


## 07工单：障碍物 3D 镜像同步（轮询 obstacles 数组补建/清理/贴位姿；obstacle_manager 零改动，只读消费）
func _sync_obstacles() -> void:
	if _obstacle_manager == null:
		return
	# 补建：2D 障碍存在但代理缺失（AI 直生/玩家放置统一走这里）
	for obs in _obstacle_manager.obstacles:
		if obs == null or not is_instance_valid(obs) or _obstacle_proxies.has(obs):
			continue
		var vis_script: GDScript = load("res://scripts/battle3d/visual/obstacle_visual_3d.gd")
		if vis_script == null:
			return
		var proxy: Node3D = Node3D.new()
		proxy.set_script(vis_script)
		_world.add_child(proxy)
		proxy.setup(obs)
		_obstacle_proxies[obs] = proxy
		print("[Bridge3D] 🧱 障碍 3D 代理补建 → shape=%s hp=%.0f pos=(%d,%d)" % [
			str(obs.get("shape_type")), float(obs.get("obstacle_hp")),
			int(obs.global_position.x), int(obs.global_position.y)])
	# 清理：已销毁的 2D 障碍（球磨碎/到期/remove）
	var dead: Array = []
	for obs in _obstacle_proxies:
		if obs == null or not is_instance_valid(obs):
			dead.append(obs)
	for obs in dead:
		var proxy = _obstacle_proxies[obs]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_obstacle_proxies.erase(obs)
	# 贴位姿（每帧，单位制 (x, 0, y)）
	for obs in _obstacle_proxies:
		if obs != null and is_instance_valid(obs):
			_obstacle_proxies[obs].sync_from_2d(obs.global_position, obs.rotation)


## 07工单·zone段（操控UI-0929-1 已批）：场地效果区 3D 镜像同步（轮询 field_zone_manager.zones，
## 同障碍先例；zone_manager 零改动，只读消费）
func _sync_zones() -> void:
	if battle_mgr == null or battle_mgr.get("field_zone_manager") == null:
		return
	var zm: Node = battle_mgr.field_zone_manager
	# 补建：2D zone 存在但代理缺失
	for zone in zm.zones:
		if zone == null or not is_instance_valid(zone) or _zone_proxies.has(zone):
			continue
		var vis_script: GDScript = load("res://scripts/battle3d/visual/zone_visual_3d.gd")
		if vis_script == null:
			return
		var proxy: Node3D = Node3D.new()
		proxy.set_script(vis_script)
		_world.add_child(proxy)
		proxy.setup(zone)
		_zone_proxies[zone] = proxy
		print("[Bridge3D] 🟩 zone 3D 代理补建 → type=%d size=(%d,%d) pos=(%d,%d)" % [
			int(zone.get("zone_type")), int(zone.get("zone_size").x), int(zone.get("zone_size").y),
			int(zone.global_position.x), int(zone.global_position.y)])
	# 清理：已到期的 2D zone
	var dead: Array = []
	for zone in _zone_proxies:
		if zone == null or not is_instance_valid(zone):
			dead.append(zone)
	for zone in dead:
		var proxy = _zone_proxies[zone]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_zone_proxies.erase(zone)
	# 贴位姿（每帧，单位制 (x, 0, y)）
	for zone in _zone_proxies:
		if zone != null and is_instance_valid(zone):
			_zone_proxies[zone].sync_from_2d(zone.global_position, zone.rotation)


## D14：快道放置预览 3D 主轨（镜像 2D placer 预览权威：位姿/尺寸全读 preview_node 现状；
## 仅放置中的快道显示，非放置态隐藏；placer 零改动只读消费）
func _sync_zone_preview() -> void:
	var placer: Node = null
	if battle_mgr != null and battle_mgr.get("field_zone_manager") != null:
		placer = battle_mgr.field_zone_manager.get_node_or_null("FieldZonePlacer")
	var pv: Node2D = placer.get("preview_node") if placer != null else null
	var active: bool = placer != null and is_instance_valid(placer) and placer.current_mode == placer.Mode.PLACING \
		and pv != null and is_instance_valid(pv) and int(placer.place_params.get("zone_type", -1)) == 6
	if not active:
		if _zone_preview_proxy != null and is_instance_valid(_zone_preview_proxy):
			_zone_preview_proxy.visible = false
		return
	# 懒建：贴地半透明长条（水色系与 2D 预览同源配色）
	if _zone_preview_proxy == null or not is_instance_valid(_zone_preview_proxy):
		_zone_preview_proxy = MeshInstance3D.new()
		_zone_preview_proxy.name = "ZonePathPreview3D"
		_zone_preview_proxy.mesh = BoxMesh.new()
		var pm := StandardMaterial3D.new()
		pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		pm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		pm.albedo_color = Color(0.1, 0.55, 0.75, 0.3)
		_zone_preview_proxy.material_override = pm
		_world.add_child(_zone_preview_proxy)
	# 镜像 2D 预览权威：位置/旋转/尺寸（fill.size=长×宽实时值）
	_zone_preview_proxy.visible = true
	_zone_preview_proxy.global_position = Vector3(pv.global_position.x, 1.0, pv.global_position.y)
	_zone_preview_proxy.rotation.y = -pv.rotation  # D12 取负同向
	var fill: ColorRect = placer.get("_preview_fill")
	var size: Vector2 = fill.size if fill != null and is_instance_valid(fill) else Vector2(600.0, 48.0)
	(_zone_preview_proxy.mesh as BoxMesh).size = Vector3(maxf(size.x, 1.0), 2.0, maxf(size.y, 1.0))


## 24号 A1/A2 随行美术：召唤物 3D 镜像（水鲨鱼/魔术白球模型；事件总线订阅补建/清理+
## 每帧位姿同步+失效兜底清理，同盾先例；召唤系统零改动，只读消费）
func _sync_summons() -> void:
	# 懒订阅：事件总线战斗内后建（照 summon_entity 组查找口径），找到即订一次
	if _summon_bus == null or not is_instance_valid(_summon_bus):
		_summon_bus = get_tree().get_first_node_in_group("battle_event_bus") if get_tree() else null
		if _summon_bus != null:
			_summon_bus.subscribe(_summon_bus.GameEvent.SUMMON_SPAWNED, _on_summon_spawned_3d)
			_summon_bus.subscribe(_summon_bus.GameEvent.SUMMON_DESPAWNED, _on_summon_despawned_3d)
	# 清理：已注销/失效的 2D 召唤物（despawn 事件为主，失效兜底双保险）
	var dead: Array = []
	for ent in _summon_proxies:
		if ent == null or not is_instance_valid(ent):
			dead.append(ent)
	for ent in dead:
		var proxy = _summon_proxies[ent]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_summon_proxies.erase(ent)
	# 贴位姿（每帧，单位制 (x, 0, y)）+ 24号B3 符号牌敌我分流喂观测方
	# 观测方=人类操控者队；无人类（fullai）=空→全员亮（D6 双向观测先例）；球主队未知由显示层 fail-closed 不亮
	var input_mgr = battle_mgr.input_mgr if battle_mgr != null else null
	var ctrl = input_mgr.controlled_player if input_mgr != null and input_mgr.get("controlled_player") != null else null
	var observer_team := str(ctrl.get("team")) if ctrl != null and is_instance_valid(ctrl) else ""
	for ent in _summon_proxies:
		if ent != null and is_instance_valid(ent):
			var proxy = _summon_proxies[ent]
			if proxy != null and is_instance_valid(proxy):
				if proxy.has_method("set_content_reveal"):
					proxy.set_content_reveal(observer_team)
				proxy.sync_from_2d(ent.global_position, ent.rotation)


func _on_summon_spawned_3d(payload: Dictionary) -> void:
	var ent = payload.get("node")
	if ent == null or not is_instance_valid(ent) or _summon_proxies.has(ent):
		return
	# kind 分型建代理（类型表 kind：shark=鲨鱼 / magic_ball=魔术白球；未知不建，fail-closed）
	var tdef: Dictionary = ent.get("_tdef") if ent.get("_tdef") != null else {}
	var vis_script: GDScript = null
	match str(tdef.get("kind", "")):
		"shark":
			vis_script = load("res://scripts/battle3d/visual/shark_visual_3d.gd")
		"magic_ball":
			vis_script = load("res://scripts/battle3d/visual/magic_ball_visual_3d.gd")
	if vis_script == null:
		return
	var proxy: Node3D = Node3D.new()
	proxy.set_script(vis_script)
	_world.add_child(proxy)
	proxy.setup(ent)
	_summon_proxies[ent] = proxy
	print("[Bridge3D] 🦈 召唤物 3D 代理补建 → kind=%s type=%s pos=(%d,%d)" % [
		str(tdef.get("kind", "")), str(ent.get("summon_type")),
		int(ent.global_position.x), int(ent.global_position.y)])


func _on_summon_despawned_3d(payload: Dictionary) -> void:
	var ent = payload.get("node")
	if ent != null and _summon_proxies.has(ent):
		var proxy = _summon_proxies[ent]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_summon_proxies.erase(ent)


## 24号 B3 增补：三道具 3D 显示（锅/药/烟花；懒订阅 ITEM_ACQUIRED/USED，granter 零改动只读消费）
func _sync_item_visuals() -> void:
	if _item_bus == null or not is_instance_valid(_item_bus):
		_item_bus = get_tree().get_first_node_in_group("battle_event_bus") if get_tree() else null
		if _item_bus != null:
			_item_bus.subscribe(_item_bus.GameEvent.ITEM_ACQUIRED, _on_item_acquired_3d)
			_item_bus.subscribe(_item_bus.GameEvent.ITEM_USED, _on_item_used_3d)
	# 生命周期：玩家失效/代理失效即撤；锅=装备态，拦截标志复位（耐久尽/清账，granter 既有职责）即撤
	var dead: Array = []
	for pid in _item_visuals:
		var entry: Dictionary = _item_visuals[pid]
		var player = entry["player"]
		var proxy = entry["proxy"]
		if player == null or not is_instance_valid(player) or proxy == null or not is_instance_valid(proxy):
			dead.append(pid)
			continue
		# 待用语义（35号S2d）：pending_item_id==显示中道具=仍待用；清空/变化=已结算（ITEM_ACQUIRED 替换口在先，此处兜底）→撤
		# 35号S2b 补：锅=装备态例外——pending 已清但拦截标志存活（耐久尽/摘锅由 granter 撤）→手持锅保持
		var equipped_pan: bool = str(entry["item_id"]) == "fenny_pan" \
				and bool(player.get("defend_intercept_ready")) \
				and str(player.get("defend_intercept_item")) == "fenny_pan"
		if str(player.get("pending_item_id")) != str(entry["item_id"]) and not equipped_pan:
			dead.append(pid)
			continue
		if not bool(entry.get("held", false)):
			proxy.sync_from_player(player.global_position)   # 地面兜底分支才需要每帧贴位（手持挂代理子节点自动跟随）
	for pid in dead:
		_remove_item_visual(pid)


func _on_item_acquired_3d(payload: Dictionary) -> void:
	var player = payload.get("player")
	var item_id := str(payload.get("item_id", ""))
	if player == null or not is_instance_valid(player) or item_id.is_empty():
		return
	var pid: int = player.get_instance_id()
	_remove_item_visual(pid)   # 一球员一显示位：重复获得/换道具=最新为准
	var vis_script: GDScript = load("res://scripts/battle3d/visual/item_visual_3d.gd")
	if vis_script == null:
		return
	var proxy: Node3D = Node3D.new()
	proxy.set_script(vis_script)
	# 手持（主人令 2026-10-15：真实道具模型手持）：挂球员 3D 代理手位随人走；无代理退回 _world 地面点位同步
	var host_proxy: Node3D = _player_proxies.get(player)
	var held := false
	if host_proxy != null and is_instance_valid(host_proxy):
		host_proxy.add_child(proxy)
		proxy.position = proxy.HAND_LOCAL_POS
		held = true
	else:
		_world.add_child(proxy)
	proxy.setup(item_id)
	_item_visuals[pid] = {"proxy": proxy, "player": player, "item_id": item_id, "held": held}
	print("[Bridge3D] 🎒 道具 3D 代理挂载 → %s @ %s (%s)" % [item_id, str(player.get("character_id")), "手持" if held else "地面兜底"])


func _on_item_used_3d(payload: Dictionary) -> void:
	var player = payload.get("player")
	if player == null or not is_instance_valid(player):
		return
	var pid: int = player.get_instance_id()
	var entry = _item_visuals.get(pid)
	# 即时消耗型（药水/烟花）：用即撤（锅无主动使用，走 ready 旗标口）
	if entry != null and str(entry["item_id"]) == str(payload.get("item_id", "")):
		_remove_item_visual(pid)


func _remove_item_visual(pid: int) -> void:
	var entry = _item_visuals.get(pid)
	if entry != null:
		var proxy = entry["proxy"]
		if proxy != null and is_instance_valid(proxy):
			proxy.queue_free()
		_item_visuals.erase(pid)


## 名单同步：迟到球员补建（dev 模式球员在开赛回调才创建，晚于 bridge）
## + 已销毁球员清理 + character_id 变化重建（同 key 覆盖，遍历安全）
func _check_roster_rebuild() -> void:
	# 补建：battle_mgr 中存在但代理表缺失的球员
	var all: Array = battle_mgr.team_a_players + battle_mgr.team_b_players
	for p in all:
		if p == null or not is_instance_valid(p):
			continue
		if _player_proxies.has(p):
			continue
		var team_color := TEAM_COLOR_A if p.team == "a" else TEAM_COLOR_B
		var proxy := PlayerProxy3D.new()
		_world.add_child(proxy)
		proxy.setup(str(p.character_id), team_color)
		_attach_name_label(proxy, p)
		_player_proxies[p] = proxy
		print("[Bridge3D] ➕ 球员 3D 代理补建 → %s" % str(p.character_id))
	# 清理：代理表中已销毁的 2D 球员
	var dead: Array = []
	for p in _player_proxies:
		if p == null or not is_instance_valid(p):
			dead.append(p)
	for p in dead:
		if _player_proxies[p] != null and is_instance_valid(_player_proxies[p]):
			_player_proxies[p].queue_free()
		_player_proxies.erase(p)
	# 换人重建：2D 球员 character_id 与 3D 代理不一致时重建代理
	for p in _player_proxies:
		if p == null or not is_instance_valid(p):
			continue
		var proxy = _player_proxies[p]
		if is_instance_valid(proxy) and proxy.char_id == str(p.character_id):
			continue
		proxy.queue_free()
		var team_color := TEAM_COLOR_A if p.team == "a" else TEAM_COLOR_B
		var rebuilt := PlayerProxy3D.new()
		_world.add_child(rebuilt)
		rebuilt.setup(str(p.character_id), team_color)
		_attach_name_label(rebuilt, p)
		_player_proxies[p] = rebuilt
		print("[Bridge3D] 🔄 换人重建 3D 代理 → %s" % str(p.character_id))

## P3 双轨：每帧比对 2D field_zone 判定 vs 3D FieldRules3D 判定（不一致报错计数）
func _parity_tick() -> void:
	var all: Array = battle_mgr.team_a_players + battle_mgr.team_b_players
	for p in all:
		if p == null or not is_instance_valid(p):
			continue
		var is_penalized: bool = bool(p.get("is_penalized"))
		var r2d: int = int(_field_zone.check_zone_violation(p))
		var r3d: int = FieldRules3D.check_violation(str(p.team), p.global_position, is_penalized)
		if r2d != r3d:
			_parity_error_count += 1
			push_error("[P3][FAIL] 双轨不一致 %s pos=%s → 2D=%d 3D=%d (累计%d)" % [
				p.name, str(p.global_position), r2d, r3d, _parity_error_count])

## 球员头顶名字标签（3D 下消除"谁是谁"歧义；玩家位金色，其余白色）
func _attach_name_label(proxy: Node3D, p: Node2D) -> void:
	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = str(p.char_data.get("name", p.character_id)) if p.get("char_data") != null else str(p.character_id)
	label.position = Vector3(0.0, 62.0, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.pixel_size = 0.35
	label.font_size = 40
	label.outline_size = 10
	label.modulate = Color(1.0, 0.85, 0.3) if input_mgr_is_controlled(p) else Color.WHITE
	proxy.add_child(label)
	_attach_enemy_marker(proxy, p)


## 23号工单：敌方作用对象头顶状态标记·3D 主轨（Label3D 文字串；分流开关 EnemyStatusMarker.show_mode）
func _attach_enemy_marker(proxy: Node3D, p: Node2D) -> void:
	var marker_script: GDScript = load("res://scripts/battle/enemy_status_marker.gd")
	if marker_script == null:
		return
	var controlled: Node = null
	if battle_mgr != null and battle_mgr.get("input_mgr") != null and battle_mgr.input_mgr.get("controlled_player") != null:
		controlled = battle_mgr.input_mgr.controlled_player
	if not marker_script.should_mark(p, controlled):
		return
	var vis_script: GDScript = load("res://scripts/battle3d/visual/enemy_marker_3d.gd")
	if vis_script == null:
		return
	var marker: Node3D = Node3D.new()
	marker.set_script(vis_script)
	marker.name = "EnemyMarker3D"
	proxy.add_child(marker)
	marker.setup(p)

func input_mgr_is_controlled(p: Node2D) -> bool:
	return battle_mgr != null and battle_mgr.input_mgr != null and battle_mgr.input_mgr.controlled_player == p

func _sync_players() -> void:
	var input_mgr = battle_mgr.input_mgr
	for p in _player_proxies:
		var proxy = _player_proxies[p]
		if p == null or not is_instance_valid(p):
			continue
		var facing: Vector2 = p.facing_direction
		# 玩家控制位：直接用鼠标世界坐标定向（p.facing_direction 会被 player 移动时
		# 的 velocity 覆盖，导致"鼠标不引导朝向"；2.5D 语义=正面始终朝鼠标）
		if input_mgr != null and input_mgr.controlled_player == p:
			var mouse_world = input_mgr.get("mouse_world_pos")
			if mouse_world != null and mouse_world != Vector2.ZERO:
				var to_mouse: Vector2 = mouse_world - p.global_position
				if to_mouse.length_squared() > 1.0:
					facing = to_mouse.normalized()
		if facing.length_squared() < 0.001:
			var vel: Vector2 = p.velocity
			if vel.length_squared() > 0.01:
				facing = vel.normalized()
			else:
				facing = Vector2(1.0, 0.0) if p.team == "a" else Vector2(-1.0, 0.0)
		proxy.sync_from_2d(p.global_position, p.velocity, facing, p.get("z_height") if p.get("z_height") != null else 0.0)
		proxy.set_defeated_visual(bool(p.is_defeated))

func _sync_ball() -> void:
	if _ball_proxy == null or _ball_2d == null or not is_instance_valid(_ball_2d):
		return
	# 13-D4：球隐身 3D 半透明（同 2D 参数）
	if _ball_2d.has_method("is_stealthed"):
		_ball_proxy.set_stealth(bool(_ball_2d.is_stealthed()))
	var owner_p = _ball_2d.owner_player
	if owner_p != null and is_instance_valid(owner_p) and _player_proxies.has(owner_p):
		var proxy = _player_proxies[owner_p]
		_ball_proxy.set_carried(proxy.get_hand_proxy())
		# 步骤④实测：右手挂点 vs 右手实测杯心 vs 球 实时全局坐标（每 60 帧一行）
		_dbg_tick += 1
		if _dbg_tick % 60 == 0:
			var hp: Node3D = proxy.get_hand_proxy()
			var cid: String = str(owner_p.get("char_id"))
			print("[挂点调试] owner=%s hand=%s cup_real=%s ball=%s rot_y=%.1f" % [
				cid,
				str(hp.global_position) if hp != null and is_instance_valid(hp) else "null",
				str(proxy.get_cup_center_global()),
				str(_ball_proxy.global_position),
				proxy.rotation_degrees.y,
			])
	elif _ball_2d.is_active:
		# M1 弹道：3D 球高度跟随 2D 层 ball_z（属性缺失时回退常量，由 proxy 内部处理）
		var flight_z: float = _ball_2d.get("ball_z") if _ball_2d.get("ball_z") != null else -1.0
		_ball_proxy.set_flight(_ball_2d.global_position, flight_z)
	else:
		_ball_proxy.set_idle(_ball_2d.global_position)

func _sync_camera() -> void:
	if _cam == null or _cam.mode != Camera3DController.Mode.FOLLOW:
		return
	var input_mgr = battle_mgr.input_mgr
	if input_mgr != null and input_mgr.controlled_player != null:
		if _player_proxies.has(input_mgr.controlled_player):
			_cam.follow_target = _player_proxies[input_mgr.controlled_player]

## ==================== 显隐切换 ====================

## field_zone.visible 变化时触发（battle_manager 的备战/开赛/中场/结算显隐块都改它）
func _on_battle_visuals_changed(field_visible: bool) -> void:
	# 3D 层显隐
	_display_rect.visible = field_visible
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if field_visible else SubViewport.UPDATE_DISABLED
	if field_visible and not _placeholders_hidden:
		_hide_2d_placeholders()
		_placeholders_hidden = true
		_auto_capture_deferred()  # 开赛 2.5 秒后自动截图（验证 3D 层显示）
	print("[Bridge3D] 比赛视觉 → %s" % ("3D 场景" if field_visible else "隐藏(备战/中场)"))

func _auto_capture_deferred() -> void:
	await get_tree().create_timer(2.5).timeout
	if _display_rect == null or not _display_rect.visible:
		return
	var img := _vp.get_texture().get_image()
	if img != null:
		var path := "res://docs/img/3d_p2/p2_smoke.png"
		DirAccess.open("res://docs").make_dir_recursive("img/3d_p2")
		img.save_png(path)
		print("[Bridge3D] 📷 %s (%dx%d)" % [path, img.get_width(), img.get_height()])

## 隐藏 2D 占位视觉（只动 visible，不动碰撞/坐标/逻辑节点）
func _hide_2d_placeholders() -> void:
	# field_zone 场线视觉（_build_visual_field 产物的直接 CanvasItem 子节点）
	if _field_zone != null:
		for child in _field_zone.get_children():
			if child is CanvasItem:
				(child as CanvasItem).visible = false
	# player 2D 占位（avatar_bg/avatar_label/state_indicator）
	for p in _player_proxies:
		if p == null or not is_instance_valid(p):
			continue
		for node_name in ["avatar_bg", "avatar_label", "state_indicator"]:
			var n: Node = p.get_node_or_null(NodePath(node_name))
			if n != null and n is CanvasItem:
				(n as CanvasItem).visible = false
	# ball 2D 占位（ball_visual/ball_shadow/skill_aura）
	if _ball_2d != null and is_instance_valid(_ball_2d):
		for node_name in ["ball_visual", "ball_shadow", "skill_aura"]:
			var bn: Node = _ball_2d.get_node_or_null(NodePath(node_name))
			if bn != null and bn is CanvasItem:
				(bn as CanvasItem).visible = false
	print("[Bridge3D] 2D 占位视觉已隐藏（场线/球员头像/球外观）")

## ==================== 手动按键（F4 切相机 / F8 截图） ====================

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).keycode
		match kc:
			KEY_F4:
				if _cam != null and _display_rect.visible:
					# 2026-09-25 修复（主人报"F4 进 FP 后不可逆"）：根因=FP 由 E 键(2D 权威 fp_mode)
					# 独占，F4 的 next_mode 切走后 _sync_fp_mode 每帧又强拉回 FP → F4 视觉无效。
					# 语义修正：F4 只管四模式可逆环（UNITY→TOP→ANGLED→FOLLOW→UNITY）；
					# FP 中按 F4=退出 FP（经 2D 权威 toggle，bridge 只触发不写状态）；
					# 进 FP = E 键专管（原有，对称可逆）
					var input_mgr = battle_mgr.input_mgr if battle_mgr else null
					if _cam.mode == Camera3DController.Mode.FIRST_PERSON:
						if input_mgr != null and input_mgr.has_method("toggle_fp_mode"):
							input_mgr.toggle_fp_mode()   # 退 FP → _sync 回 _fp_prev_mode
							print("[Bridge3D] F4: 退出第一人称（进 FP 请按 E）")
					else:
						var m = _cam.next_mode()
						print("[Bridge3D] 相机模式 → %s" % Camera3DController.MODE_NAMES[m])
			KEY_F8:
				if _display_rect.visible:
					var img := _vp.get_texture().get_image()
					if img != null:
						var path := "res://docs/img/3d_p2/manual_%d.png" % Time.get_ticks_msec()
						img.save_png(path)
						print("[Bridge3D] 📷 %s" % path)
			KEY_ESCAPE:
				get_tree().quit()


## 34号S7 要点③：白球选择三级高亮（hover/selected 球环置位 + stage2 目标角色描边环）
## 只读轮询 ssm 选择态；人类操控球员限定；零判定
var _sel_ball_proxy_cache: Node = null
var _tgt_ring_red: MeshInstance3D = null
var _tgt_ring_green: MeshInstance3D = null

func _sync_command_selection() -> void:
	var ssm: Node = null
	if battle_mgr != null and battle_mgr.get("input_mgr") != null:
		ssm = battle_mgr.input_mgr.get("skill_state_manager")
	var cp: Node2D = battle_mgr.get("input_mgr").get("controlled_player") if battle_mgr != null and battle_mgr.get("input_mgr") != null else null
	if ssm == null or cp == null:
		return
	var sel: Dictionary = ssm.get_command_selection(cp.get_instance_id())
	if sel.is_empty():
		_clear_selection_rings()
		_clear_ball_highlights()
		return
	# 球环三级：遍历球代理置位（hover/selected 命中者置态，其余归零）
	var hb = sel.get("hovered_ball", null)
	var sb = sel.get("selected_ball", null)
	for ent in _summon_proxies:
		var proxy = _summon_proxies[ent]
		var mode := ""
		if ent == hb:
			mode = "hover"
		elif ent == sb:
			mode = "selected"
		if proxy != null and is_instance_valid(proxy) and proxy.has_method("set_highlight"):
			proxy.set_highlight(mode)
	# stage2 目标角色环（红=敌/绿=友）——34号S7b 修：新建环必须写回成员变量，
	# 旧写法只赋局部 ring→成员恒 null→每帧新建泄漏一个环=主人截图"逐帧红圈拖影"根因
	var hc = sel.get("hovered_char", null)
	if int(sel.get("stage", 0)) == 2 and hc != null and is_instance_valid(hc):
		var enemy: bool = str(hc.get("team")) != str(cp.get("team"))
		var ring: MeshInstance3D = _tgt_ring_red if enemy else _tgt_ring_green
		if ring == null:
			ring = _make_selection_ring(Color(1.0, 0.25, 0.2, 0.9) if enemy else Color(0.3, 1.0, 0.4, 0.9))
			if enemy:
				_tgt_ring_red = ring
			else:
				_tgt_ring_green = ring
		ring.visible = true
		ring.global_position = Vector3(hc.global_position.x, 4.0, hc.global_position.y)
		if enemy:
			if _tgt_ring_green != null and is_instance_valid(_tgt_ring_green):
				_tgt_ring_green.visible = false
		else:
			if _tgt_ring_red != null and is_instance_valid(_tgt_ring_red):
				_tgt_ring_red.visible = false
	else:
		if _tgt_ring_red != null and is_instance_valid(_tgt_ring_red):
			_tgt_ring_red.visible = false
		if _tgt_ring_green != null and is_instance_valid(_tgt_ring_green):
			_tgt_ring_green.visible = false

func _make_selection_ring(color: Color) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 26.0
	torus.outer_radius = 32.0
	ring.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	ring.material_override = mat
	_world.add_child(ring)
	return ring


## 35号S2b②：烟花形态桥同步——读 2D 权威球的 firework_form meta（发球置/命中清），
## 状态变化才调 proxy 形态口（零判定，纯显示镜像）
var _fw_form_last: bool = false

func _sync_ball_firework_form() -> void:
	if _ball_proxy == null or not is_instance_valid(_ball_proxy):
		return
	var on: bool = _ball_2d != null and is_instance_valid(_ball_2d) and _ball_2d.has_meta("firework_form")
	if on != _fw_form_last:
		_ball_proxy.set_firework_form(on)
		_fw_form_last = on
		if on:
			print("[Bridge3D] 🎆 球代理切换烟花形态（橙金+自发光）")

func _clear_selection_rings() -> void:
	if _tgt_ring_red != null and is_instance_valid(_tgt_ring_red):
		_tgt_ring_red.visible = false
	if _tgt_ring_green != null and is_instance_valid(_tgt_ring_green):
		_tgt_ring_green.visible = false

## 34号S7b（2026-10-08 主人判定"印记"实证）：选择模式结束（上下文空）时球代理高亮环
## 必须全归零——旧实现 is_empty 分支只清目标环即 return，最后被 hover/selected 的球
## 永久带环=主人"多次检索白球带来印记（攻/守都有）"根因
func _clear_ball_highlights() -> void:
	for ent in _summon_proxies:
		var proxy = _summon_proxies[ent]
		if proxy != null and is_instance_valid(proxy) and proxy.has_method("set_highlight"):
			proxy.set_highlight("")
