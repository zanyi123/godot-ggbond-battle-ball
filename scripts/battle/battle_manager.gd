extends Node2D
## 比赛主场景 - 管理一场比赛的完整流程
## 场景树:FieldZone + Ball + 6 Players + UI

const AIProfile = preload("res://scripts/battle/ai_profile.gd")
const MatchStats = preload("res://scripts/battle/match_stats.gd")

## 3D 场景模式开关：false=2.5D 像素风（默认，run_sim/AI 模拟必须走此路），true=3D 场景视觉
## 详见 scripts/battle3d/README.md；改完必须跑 run_sim.sh 对比基线
const USE_3D_SCENE := true

# 场地配置
const FIELD_WIDTH: float = 1300.0
const FIELD_HEIGHT: float = 780.0

# 节点引用(动态创建)
var field_zone: Node2D  # FieldZone
var ball_node: Area2D
var ui_layer: CanvasLayer

# 隔离墙节点
var penalty_walls: Node2D  # 保存所有隔离墙

# 球员列表
var team_a_players: Array[CharacterBody2D] = []
var team_b_players: Array[CharacterBody2D] = []

# 子系统
var input_mgr: Node  # InputManager
var skill_state_manager: Node  # Q15收口：SkillStateManager 全局实例（AI 输入源/操控链共用）
var ai_mgr: Node     # AIManager
var comm_system: Node  # AICommunication
var preparation_ui: Control  # 备战界面
var field_physics: Node  # FieldPhysicsManager
var obstacle_manager: Node  # ObstacleManager
var spirit_system: Node  # SpiritSystemManager
var field_zone_manager: Node  # FieldZoneManager
var illusion_manager: Node  # IllusionManager
var skill_visual_manager: Node  # SkillVisualManager（技能轮廓视觉反馈）

# 消息气泡显示
var message_bubbles: Array[Dictionary] = []  # [{label, timer, player}]

# 比赛是否已开始
var match_started: bool = false

# 中场休息备战标记（区分开场备战和中场备战）
var _is_half_time_prep: bool = false

# === P1方案A：自动模拟模式（headless 验证用，跳过备战面板）===
var auto_simulate: bool = false       # 是否自动开始比赛（命令行 --sim 开启）
# === 10工单P1：完全体AI观察模式（--fullai）：自动开赛+全AI接管（复用 sim 既有路径），保留 3D 场景供实机观战 ===
var full_ai_observe: bool = false
var sim_via_cli: bool = false         # 工单01 S0.3：CLI 传 --sim/--fullai 才置位（程序化预设不拦）     # 观察模式（命令行 --fullai 开启；速度/半场时长用 --speed/--half 调）
var dev_prep_mode: bool = false       # 开发者测试备战模式（命令行 --dev-prep 开启）
var sim_time_scale: float = 6.0       # 模拟加速倍率（默认 6：物理稳定上限，更高会穿墙失真）
# 默认快速模式参数（可被命令行覆盖）：每半场8秒 → 约30秒一场
const DEFAULT_SIM_HALF: float = 8.0
var match_stats: Node = null          # 指标采集器
var player_stats: Node = null         # 个人数据采集器（MatchPlayerStats）
var match_duration: float = 0.0       # 比赛总时长（秒）
var result_ui: Control = null         # 结算界面

# 违规处理队列
var pending_transfers: Array[Dictionary] = []  # [{player, offset_index, timer}]
const TRANSFER_DELAY: float = 1.0  # 传送延迟

# 违规状态追踪(防重复触发)
var violating_players: Dictionary = {}  # {player: violation_type}

# 瞄准绘制
var aim_line: Line2D
var _path_highlighted: Array = []  # P1 当前被命中预览高亮的球员
var bridge_3d: Node = null         # P1 3D 桥接层引用（场地投影光标用；sim/2D 模式为 null）
var _aim_cursor_highlight: bool = false  # P1 场地光标红色态（瞄准且路径标中球员）


## P1 玩家是否瞄准中（场地光标红色态的前提）
func is_input_aiming() -> bool:
	return input_mgr != null and input_mgr.get("is_aiming") == true
var aim_dots: Array[Node2D] = []  # 瞄准虚线的点
var mouse_cursor: ColorRect  # 鼠标光标点
var aim_arrow: Polygon2D  # 瞄准线末端箭头

# 鼠标圆环动画
var cursor_ring: Polygon2D

# 球员朝向箭头
var player_arrows: Dictionary = {}  # {player: arrow_node}


func _ready() -> void:
	# === P1方案A：sim 种子必须最先设（抢在 Godot 自动 randomize() 后重新固化）===
	_parse_sim_args()
	# 工单01 S0.3：CLI --sim/--fullai 与联机会话互斥，冲突拒绝启动（程序化预设=联机 host 对局本体，不拦）
	if sim_via_cli and NetManager.active:
		print("[Net] --sim/--fullai 与联机会话互斥（工单01 S0.3），拒绝启动")
		get_tree().quit(1)
		return
	if GameManager and GameManager.last_menu_mode == "admin" and not dev_prep_mode:
		dev_prep_mode = true
	if auto_simulate:
		# sim 模式固定物理帧率，消除墙钟 delta 漂移导致的非确定性
		Engine.physics_ticks_per_second = 60
	_create_field()
	_create_ball()
	_setup_input_manager()
	# 提前加载食物存档（必须在_setup_teams之前，否则球员初始化时读不到食物加成）
	if NutritionManager != null:
		NutritionManager.load_from_save()
	# ★ 2026-10-31 修（主人实机：1v1 却生成 3v3）：**联机配置必须在 _setup_teams 之前认领**。
	#   原代码把这段放在 :174（_setup_teams 之后），_setup_teams 跑的时候 _match_config 还是空
	#   → 走单机硬编码 3v3 路径 → 场面永远是 3v3，与联机模式无关。
	#   这是"1v1 变 3v3"的真正根因（先前补的 is_1v1 判断根本没机会执行）。
	if NetManager.active and _match_config.is_empty() and NetManager.session != null and not NetManager.session._match_config.is_empty():
		configure_match(NetManager.session._match_config)
		print("[Net] 已认领联机配置（mode=%s）" % str(_match_config.get("mode")))
	_setup_teams()
	_setup_ui()
	_setup_ai_manager()
	_setup_comm_system()
	_setup_preparation_ui()
	_setup_field_physics_manager()
	_setup_obstacle_manager()
	_setup_summon_manager()   # 23-F1 召唤物系统（工单23 时期1）
	_setup_item_granter()     # 23-F3 道具兑换口
	_setup_field_zone_manager()
	_setup_illusion_manager()
	_setup_spirit_system()

	GameManager.phase_changed.connect(_on_phase_changed)
	GameManager.match_paused.connect(_on_match_paused)
	GameManager.match_resumed.connect(_on_match_resumed)
	# ★ 2026-10-31 修（断点C：联机打完一局游戏直接消失）：
	#   match_ended 全项目只连了 sim 专用的 _on_sim_match_ended（其结尾无条件 get_tree().quit()），
	#   联机 host 一终局就把进程关掉，结算界面/回大厅全部无从谈起。
	#   这里补一条**联机专用**订阅（_is_net_match 守卫，单机/sim 一律短路，零影响）。
	GameManager.match_ended.connect(_on_net_match_ended)

	if field_zone:
		field_zone.player_transition_completed.connect(_on_player_transition_completed)

	# 不在这里 start_match,等备战完成后由 _on_prep_match_started 触发
	GameManager.match_phase = GameManager.MatchPhase.PREP

	# 启动违规处理定时器
	set_process(true)

	# 初始化瞄准线
	_create_aim_visuals()

	# 连接输入信号
	if input_mgr:
		input_mgr.aim_info_updated.connect(_on_aim_info_updated)
		input_mgr.cursor_info_updated.connect(_on_cursor_info_updated)
	# 箭头更新改为 _process 中统一处理,不再依赖信号

	# === P1方案A：自动模拟模式启动（种子已在 _ready 开头解析）===
	if auto_simulate:
		# 默认快速模式（每半场80秒→约30秒一场），除非命令行已指定 --half
		if GameManager.sim_half_duration_override <= 0.0:
			GameManager.sim_half_duration_override = DEFAULT_SIM_HALF
		# sim 无人操作：清空玩家控制位，AI 接管全部球员
		# （否则球一旦传入控制位手中无人投球，全场僵死——seed3 根因，2026-09-13）
		if input_mgr:
			input_mgr.set_controlled_player(null)
			print("[Sim] 已清空玩家控制位，AI 接管全部球员")
		# 连接比赛结束信号 → 采集结束 + 输出报告 + 退出
		GameManager.match_ended.connect(_on_sim_match_ended)
		# 跳过备战面板，延时自动开始（等 _ready 全完成）
		call_deferred("_on_prep_match_started")
		print("[Sim] 自动模拟模式已启动 time_scale=%.1f 半场=%.1f秒" % [sim_time_scale, GameManager.sim_half_duration_override])

	# === 事件总线（副系统·E1）：玩法事件六大类，判定点 emit / 响应器订阅 ===
	var event_bus := Node.new()
	event_bus.name = "BattleEventBus"
	event_bus.set_script(load("res://scripts/systems/event_bus/event_bus.gd"))
	add_child(event_bus)
	event_bus.add_to_group("battle_event_bus")
	event_bus.wire_sources(ball_node, team_a_players + team_b_players)
	# E6-1：sim 模式开启事件账本（比赛结束落盘 sim_results/eventlog_seedN.json）
	if auto_simulate:
		event_bus.log_enabled = true

	# === 工单01 S5-2：联机会话配置自认领（已上移到 _ready 开头、_setup_teams 之前——见上方修复注释）===
	# === 工单01 S5-2：联机 guest 副本模式（快照驱动渲染+输入上行；不做本地模拟/开赛）===
	if NetManager.active and NetManager.session != null and not NetManager.session.is_host:
		_net_guest_init()
	# === 断点B 修复（2026-10-31）：大厅层不是 current_scene，切场景换不掉它 → 战场进场后主动接管销毁 ===
	_net_adopt_lobby()
	# === 工单01 主人实测反馈：联机 host 进战场自动开赛（S7 备战门 UI 一期未接——单机备战面板语义不适用联机）===
	# （不动 sim_half_duration_override：e2e worker 依赖其预设；真机本就为 0=正常时长）
	if NetManager.active and NetManager.session != null and NetManager.session.is_host and not auto_simulate:
		call_deferred("_on_prep_match_started")
	# 装备在 _on_prep_match_started 内（HUD 构建后）→挂 deferred 重刷（等装备完成）
	call_deferred("_net_refresh_hud_after_equip")

	# === 3D 场景桥接层（USE_3D_SCENE=true 时激活；2D 逻辑零改动，bridge 只读同步）===
	if USE_3D_SCENE and (not auto_simulate or full_ai_observe):  # sim 强制纯 2D（基线可比）；--fullai 观察模式保留 3D（10工单P1）
		var bridge := Node.new()
		bridge.name = "BattleArena3DBridge"
		bridge.set_script(load("res://scripts/battle3d/battle_arena_3d_bridge.gd"))
		add_child(bridge)
		bridge.setup(self)
		bridge_3d = bridge


## 解析命令行参数（--sim / --speed=N / --seed=N / --half=N / --dev-prep）
func _parse_sim_args() -> void:
	for arg in OS.get_cmdline_args():
		if arg == "--sim":
			auto_simulate = true
			sim_via_cli = true
		elif arg == "--fullai":
			# 10工单P1观察模式：复用 sim 自动开赛+全AI路径，但保留 3D（不强制纯 2D）
			full_ai_observe = true
			auto_simulate = true
			sim_via_cli = true
		elif arg == "--dev-prep":
			dev_prep_mode = true
		elif arg.begins_with("--speed="):
			sim_time_scale = float(arg.substr(8))
		elif arg.begins_with("--seed="):
			var s: int = int(arg.substr(7))
			seed(s)
			print("[Sim] 随机种子=%d" % s)
		elif arg.begins_with("--half="):
			var h: float = float(arg.substr(7))
			if h > 0.0:
				GameManager.sim_half_duration_override = h
				print("[Sim] 半场时长=%.1f秒" % h)


func _create_field() -> void:
	"""创建场地区域管理器(含视觉+碰撞+区域判定)"""
	var field_script := load("res://scripts/battle/field_zone.gd")
	field_zone = Node2D.new()
	field_zone.name = "FieldZone"
	field_zone.set_script(field_script)
	add_child(field_zone)

	# 边界碰撞墙(仅场地最外围,防止球员/球飞出场地)
	_create_wall(Vector2(-FIELD_WIDTH / 2.0, 0.0), Vector2(10.0, FIELD_HEIGHT))    # 左
	_create_wall(Vector2(FIELD_WIDTH / 2.0,  0.0), Vector2(10.0, FIELD_HEIGHT))    # 右
	_create_wall(Vector2(0.0, -FIELD_HEIGHT / 2.0), Vector2(FIELD_WIDTH, 10.0))   # 上
	_create_wall(Vector2(0.0, FIELD_HEIGHT / 2.0), Vector2(FIELD_WIDTH, 10.0))    # 下

	# 不在内/外场边界创建空气墙--AI靠逻辑不越线,球/球员可物理跨越
	# 隔离墙仅为被惩罚球员动态创建
	_create_penalty_walls()
	
	print("[Match] 场地创建完成")


func _create_wall(pos: Vector2, size: Vector2) -> void:
	"""创建边界碰撞墙"""
	var wall := StaticBody2D.new()
	wall.position = pos
	var wall_shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = size
	wall_shape.shape = rect
	wall.add_child(wall_shape)
	add_child(wall)


func _create_ball() -> void:
	"""创建全局唯一实球"""
	var ball_script := load("res://scripts/battle/ball.gd")
	var ball := Area2D.new()
	ball.name = "Ball"
	ball.set_script(ball_script)
	ball_node = ball
	add_child(ball_node)


func _setup_input_manager() -> void:
	"""创建输入管理器"""
	var input_script := load("res://scripts/battle/input_manager.gd")
	input_mgr = Node.new()
	input_mgr.name = "InputManager"
	input_mgr.set_script(input_script)
	add_child(input_mgr)

	# Q15收口（0928-10 主人批）：SkillStateManager 全局唯一实例挂 battle_manager——
	# 全 AI（无人类接管）场景 input_manager 的懒建永不触发，AI 输入源登记链需它存在；
	# 注入给 input_manager 复用（其懒建保留兜底，信号连接幂等由彼侧守卫）
	var ssm_script := load("res://scripts/systems/spirit_system/skill_state_manager.gd")
	skill_state_manager = Node.new()
	skill_state_manager.name = "SkillStateManager"
	skill_state_manager.set_script(ssm_script)
	add_child(skill_state_manager)
	input_mgr.skill_state_manager = skill_state_manager

	input_mgr.player_switch_requested.connect(_on_player_switch)
	input_mgr.throw_requested.connect(_on_throw_requested)
	input_mgr.throw_cancelled.connect(_on_throw_cancelled)
	input_mgr.catch_state_entered.connect(_on_catch_entered)
	input_mgr.catch_state_exited.connect(_on_catch_exited)
	input_mgr.skill_requested.connect(_on_skill_requested)
	input_mgr.skill_cancel_requested.connect(_on_skill_cancel_requested)
	input_mgr.quick_command_requested.connect(_on_quick_command)


# 工单01 S5：模式化比赛配置（联机/1v1 等由 NetManager 侧下发；单机默认空=现 3v3 硬编码路径，读数不变。
# S5 深改造批在 _setup_teams 内消费此配置：模式/双方球员 id 序/出生点表/槽位→peer 映射）
var _match_config: Dictionary = {}
var _net_bridge: NetBattleBridge = null   # 工单01 S5：联机战斗桥（仅 host 侧 attach）

## 联机开赛配置入口（工单01 S5；NetManager.active 时由大厅调用；调用前后单机行为零差异）
func configure_match(config: Dictionary) -> void:
	_match_config = config


# ══════════════ 断点C：联机终局收尾（2026-10-31）══════════════
# 问题：match_ended 只连了 sim 专用回调（结尾无条件 quit），联机 host 一终局进程就没了。
# 修法：联机专用订阅——host 广播 RESULT 但不 quit；挂 30 秒回大厅；guest 只等 RESULT。
var _is_net_match: bool = false        # 本局是否联机对局（host 在开赛时置位）


## ★ 2026-11-01：客机窗口焦点提示（双开测试用；只在 guest 侧创建）
## 为什么要有：双窗口下键鼠只送给聚焦窗口，没聚焦时操作无回显，肉眼极难判断。
var _guest_focus_hint: Label = null

func _setup_guest_focus_hint() -> void:
	if ui_layer == null:
		return
	if _guest_focus_hint != null and is_instance_valid(_guest_focus_hint):
		_guest_focus_hint.queue_free()
	var lb := Label.new()
	lb.name = "GuestFocusHint"
	lb.text = "客机窗口"
	lb.add_theme_font_size_override("font_size", 16)
	lb.position = Vector2(12, 46)   # 避开 HUD 顶栏（计时在 y≈8~38）
	lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(lb)
	_guest_focus_hint = lb


func _update_guest_focus_hint() -> void:
	if _guest_focus_hint == null or not is_instance_valid(_guest_focus_hint):
		return
	var focused := DisplayServer.window_is_focused()
	_guest_focus_hint.text = "客机窗口 · 焦点：%s%s" % [
		"有（键鼠生效）" if focused else "无（点一下本窗口）",
		"" if focused else "  ← 键鼠当前发给了另一个窗口"]
	_guest_focus_hint.add_theme_color_override("font_color",
		Color(0.55, 1.0, 0.55) if focused else Color(1.0, 0.45, 0.45))


## ★ 2026-11-01：联机对局"失焦大字提示"（host/guest 都显示）
## 单机双开时，键鼠只送当前聚焦窗口；没聚焦的窗口按键完全没反应，
## 玩起来就是"我这个窗口死了"。这里在不聚焦时盖一条居中大字，直接告诉玩家"点我"。
var _focus_banner: Label = null

func _ensure_focus_banner() -> void:
	if _focus_banner != null and is_instance_valid(_focus_banner):
		return
	if ui_layer == null:
		return
	var lb := Label.new()
	lb.name = "FocusBanner"
	lb.text = "本窗口未获得焦点\n点一下这个窗口，键鼠才会生效"
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lb.add_theme_font_size_override("font_size", 30)
	lb.add_theme_color_override("font_color", Color(1.0, 0.86, 0.35))
	lb.set_anchors_preset(Control.PRESET_FULL_RECT)
	lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lb.visible = false
	ui_layer.add_child(lb)
	_focus_banner = lb


func _update_focus_banner() -> void:
	if _focus_banner == null or not is_instance_valid(_focus_banner):
		return
	_focus_banner.visible = not DisplayServer.window_is_focused()


## ★ 2026-11-01：联机对局判定（host/guest 通吃；sim/e2e 一律 false，单机与基线零影响）
## 与 _is_net_match 的区别：后者只有 host 开赛时置位，guest 永远为 false，不能用于"两端都要走"的分支。
func _is_net_battle() -> bool:
	return NetManager.active and NetManager.session != null and not auto_simulate


## ★ 2026-11-01：guest 端一次性自检（实机排查用；只打一行日志，不参与任何判定）
var _is_net_guest: bool = false
var _guest_selftest_done: bool = false

func _maybe_guest_selftest() -> void:
	if _guest_selftest_done or _net_bridge == null:
		return
	if _net_bridge.latest_snap.is_empty() and _net_bridge.apply_calls < 5:
		return
	_guest_selftest_done = true
	var hud_node: CanvasItem = ui_layer.get_node_or_null("HUD") if ui_layer != null else null
	var d3d_ok := false
	if bridge_3d != null and is_instance_valid(bridge_3d):
		var rect = bridge_3d.get("_display_rect")
		d3d_ok = rect != null and is_instance_valid(rect) and rect.visible
	print("[Net] guest 自检：快照帧=%s 应用次数=%d HUD=%s 3D显示=%s match_started=%s 阶段=%d 计时=%.1f 暂停=%s" % [
		str(_net_bridge.last_snap_frame), _net_bridge.apply_calls,
		str(hud_node != null and hud_node.visible), str(d3d_ok), str(match_started),
		int(GameManager.match_phase), GameManager.match_time, str(GameManager.is_paused)])
var _net_match_ended: bool = false     # 收尾已执行（防 match_ended / phase_changed 双触发）
var _net_return_timer: float = -1.0    # 回大厅倒计时
var _net_return_done: bool = false


## match_ended 的联机专用订阅（单机/sim 一律短路，_on_sim_match_ended 行为零变化）
func _on_net_match_ended(score_a: int, score_b: int, result: String) -> void:
	if not NetManager.active or auto_simulate or NetManager.session == null:
		return
	if _net_match_ended:
		return
	_net_match_ended = true
	var session = NetManager.session
	if session.is_host and _net_bridge != null:
		var winner := "A" if score_a > score_b else ("B" if score_b > score_a else "draw")
		session.end_match({"score": {"A": score_a, "B": score_b}, "winner": winner,
			"reason": "normal", "result": result})
		print("[Net] 联机终局已广播：A %d : %d B" % [score_a, score_b])
	else:
		print("[Net] guest 不本地结算，等待房主 RESULT")
	# 联机绝不 quit 进程（quit 仅属 sim 路径），30 秒后回大厅
	_net_return_timer = 30.0
	print("[Net] 30 秒后自动返回大厅")


## 联机终局返回大厅：会话复位 + 切回主菜单（不碰单机状态字段）
func _net_return_to_menu() -> void:
	if _net_return_done:
		return
	_net_return_done = true
	print("[Net] 返回大厅")
	if NetManager.session != null and not NetManager.session.is_host:
		NetManager.leave()
	get_tree().change_scene_to_file.call_deferred("res://scenes/main/main_menu.tscn")


## 断点B 修复（2026-10-31）：联机开赛后接管并销毁孤儿大厅层
## 背景：大厅层由 main_menu.gd:378-380 以 new() 叠在主菜单上，**不是 current_scene**——
##       change_scene_to_file 只换 current_scene，大厅层会变成孤儿节点继续绘制在屏幕上
##       （房间槽位/准备按钮一像素不变＝玩家报"点开始没反应"的直因）。
## 查找要点（两次踩坑）：
##   ①new() 出来的节点以脚本 resource_path 作名字且**不带 .gd**，按名字前缀找会漏
##   ②大厅层可能挂在 main_menu 之下（真机）或测试实现层之下（套件），**只扫 root 直子层会漏**
##   → 必须**全树递归**按 get_script().resource_path 找。
## 销毁要点：call_deferred → 避开 change_scene 的节点增删临界区（"Parent node is busy"）。
func _net_adopt_lobby() -> void:
	if not NetManager.active or NetManager.session == null:
		return
	var root := get_tree().root
	if root == null:
		return
	var targets: Array = []
	_collect_lobby_layers(root, targets)
	for node in targets:
		if node.has_method("shutdown_after_handoff"):
			node.call_deferred("shutdown_after_handoff")
	if targets.size() > 0:
		print("[Net] 接管大厅层 %d 个（延后销毁）" % targets.size())
	else:
		print("[Net] 未发现大厅层（可能是 e2e 直连场景，属正常）")


## 递归收集全部 net_lobby_ui 实例（跳过自己，防自引用）
func _collect_lobby_layers(node: Node, acc: Array) -> void:
	if node == null or not is_instance_valid(node) or node == self:
		return
	var scr = node.get_script()
	if scr != null and str(scr.resource_path).ends_with("scripts/ui/net_lobby_ui.gd"):
		acc.append(node)
		return   # 找到即停，不往已找到的大厅层内部再钻
	for child in node.get_children():
		_collect_lobby_layers(child, acc)


## 工单01 S5-2：guest 副本模式初始化（快照渲染；本地输入只上行不驱动）
func _net_guest_init() -> void:
	_is_net_guest = true
	_net_bridge = NetBattleBridge.new()
	_net_bridge.bm = self   # guest 侧桥必须持 battle 引用（apply_snapshot_to_scene 依赖 bm）
	_net_bridge.bind_snapshots()
	# 工单01 S5（E9b）：guest 本地 AI 暂停——本地 AI 每物理帧抢写副本球员位置，会盖掉 host 快照钉位
	if ai_mgr != null:
		ai_mgr.set_physics_process(false)
		ai_mgr.set_process(false)
	if input_mgr != null:
		# ★ 2026-11-01 修（主人实机：guest 画面比例变形/视角不对）：
		#   原来直接 set_controlled_player(null) → 相机没有跟随目标，视角与 host 完全不同。
		#   改为**保留受控位**用于相机跟随与 HUD 显示；本地物理仍由快照钉位（不改这点）。
		var own: CharacterBody2D = _net_local_player()
		if own != null:
			input_mgr.set_controlled_player(own)
			print("[Net] guest 受控位已绑定本端球员（相机跟随）")
		else:
			input_mgr.set_controlled_player(null)
	if preparation_ui != null and is_instance_valid(preparation_ui):
		preparation_ui.visible = false
	# ★ 2026-11-01 修（真双开实测：客机画面像贴图 / 3D 模型完全不动 / 双方像不在一个场）：
	#   根因链：_setup_preparation_ui() 开场把 field_zone / ball / players 全部 visible=false（单机备战语义），
	#   host 在 _on_prep_match_started 里有恢复块，而 **guest 从不走那条路** →
	#   客机 field_zone.visible 恒为 false → 3D 桥 _process 每帧卡在 `if not field_visible: return`
	#   → _sync_players/_sync_ball 一次都不执行 → 3D 代理钉在出生点。
	#   实测佐证：客机 2D 坐标 -482/-426 与 host 完全一致，而 3D 代理恒为 -260/260。
	#   修法：guest 进战场即恢复场地/球/球员可见（等价 host 开赛时的显隐块）。
	if field_zone != null:
		field_zone.visible = true
	if ball_node != null:
		ball_node.visible = true
	for pl in team_a_players + team_b_players:
		if pl != null and is_instance_valid(pl):
			pl.visible = true
	# ★ 2026-11-01 修（主人真双开：客机窗口键鼠没反应、画面像贴图）：
	#   成因链：双窗口时 Windows 只把键鼠送给**当前聚焦**的窗口；客机窗口如果没拿到焦点，
	#   键盘/鼠标事件根本进不了本进程 → Input.get_vector 恒 0 → 操作无回显，看起来像贴图。
	#   这里做两件事：①进战场把客机窗口主动提到前台 ②HUD 左上角常驻一行"焦点状态"，
	#   让"没聚焦"这件事以后肉眼可见（不再是玄学）。
	DisplayServer.window_move_to_foreground()
	_setup_guest_focus_hint()
	# ★ 2026-11-01 修（主人实测：guest 端"完全没有实时画面/不可操作/看不到 HUD"）：
	#   ①HUD 显式置可见（原来假设它一直是可见的，没有任何一处为 guest 兜底）
	#   ②match_started / input_mgr.match_started 置 true —— guest **从不走** _on_prep_match_started，
	#     这两个闸一直是 false（输入锁、动画刷新、部分 HUD 逻辑都以它为条件）
	#   ③本地物理全停 —— 位置完全由快照钉位；否则本地 move_and_slide 会和外插进来的位置打架
	#     （表现为画面抖动或"卡住不动"）
	var hud_node: CanvasItem = ui_layer.get_node_or_null("HUD") if ui_layer != null else null
	if hud_node != null:
		hud_node.visible = true
	match_started = true
	if input_mgr != null:
		input_mgr.match_started = true
	for pl in team_a_players + team_b_players:
		if pl != null and is_instance_valid(pl):
			pl.set_physics_process(false)
	# 对局聊天 HUD（S13.2/D23 最小版；主人在用窗口期仅落码未测）
	# ★ 2026-11-01 修（实机报错 instance_create: Control 不能赋给 Node → 整段后续订阅失效）：
	#   net_battle_chat_hud.gd 是 extends Control，容器必须也是 Control
	var hud := Control.new()
	hud.set_script(load("res://scripts/ui/net_battle_chat_hud.gd"))
	add_child(hud)
	# ★ 2026-10-31 修（主人实机：游客在战场里被踢出去却毫无提示）：
	#   战场内**没有任何人订阅 host_lost**（全项目 grep：scripts/battle/*.gd 里 0 处），
	#   所以 host 一断，guest 只是默默停在战场画面（本地 AI 已停、快照不来）＝"被踢"。
	#   修：订阅 host_lost，给出可见提示并退回主菜单（D9 的 guest 侧最小落地）。
	if NetManager.session != null and NetManager.session.has_signal("host_lost"):
		NetManager.session.host_lost.connect(_on_host_lost_in_battle)
	# ★ 2026-10-31 修（guest 终局无收尾）：_on_net_match_ended 挂在 GameManager.match_ended 上，
	#   但 guest 端 game_manager._process 被禁本地推进 → 该信号**永不触发**，
	#   于是 guest ①不回大厅 ②把宿主正常退出误判成掉线。改为订阅会话的 match_result 记终局。
	if NetManager.session != null and NetManager.session.has_signal("match_result"):
		NetManager.session.match_result.connect(_on_net_guest_result)
	# ★ 2026-11-01：guest 侧副本球员也要装技能（HUD 显示用）。
	#   注意 _on_prep_match_started 只有 host 会调（_ready 里 is_host 守卫），guest 必须在这里装。
	_net_equip_spirits_from_picks()
	# 工单01：装备发生在 HUD 构建之后（?号根因）——按最新 equipped 重刷技能栏
	var _hud_n: Node = ui_layer.get_node_or_null("HUD") if ui_layer != null else null
	if _hud_n != null and _hud_n.has_method("setup_players"):
		var own: CharacterBody2D = _net_local_player()
		var own_team: Array = team_b_players if str((NetManager.session._match_config.get("roster_b", [{}])[0] if NetManager.session._match_config.get("roster_b", []).size() > 0 else {"team": "b"}).get("team")) == "b" else team_a_players
		var other_team: Array = team_a_players if own_team == team_b_players else team_b_players
		_hud_n.setup_players(own_team, other_team)
	print("[Net] guest 副本模式：快照驱动渲染+输入上行+聊天 HUD")


## guest：找到"本端玩家"对应的战场球员（用于相机跟随；按 roster 里的 peer_id 匹配）
func _net_local_player() -> CharacterBody2D:
	if NetManager.session == null:
		return null
	var my_peer := NetManager.session.local_peer_id()
	for roster_key in ["roster_a", "roster_b"]:
		var roster: Array = _match_config.get(roster_key, [])
		var players: Array = team_a_players if roster_key == "roster_a" else team_b_players
		for i in mini(roster.size(), players.size()):
			if int((roster[i] as Dictionary).get("peer_id", 0)) == my_peer:
				var pl = players[i]
				if pl != null and is_instance_valid(pl):
					return pl
	return null


## guest 收到房主 RESULT：标记终局并启回大厅计时（与 host 侧 30s 口径一致）
func _on_net_guest_result(_r: Dictionary) -> void:
	if _net_match_ended:
		return
	_net_match_ended = true
	print("[Net] guest 收到 RESULT，30 秒后返回大厅")
	_net_return_timer = 30.0


## 战场内 host 失联（game_view 侧最小处理：提示 + 回主菜单；完整 D9 托管/重连后置）
var _host_lost_handled: bool = false

func _on_host_lost_in_battle() -> void:
	if _host_lost_handled:
		return
	# 终局后房主正常退出属预期，不当掉线处理
	if _net_match_ended:
		return
	_host_lost_handled = true
	print("[Net] *** 与房主失去连接，退出对局回主菜单")
	if ui_layer != null:
		var lb := Label.new()
		lb.name = "DisconnectToast"
		lb.text = "与房主失去连接，正在返回主菜单…"
		lb.theme_type_variation = "LblTitle"
		lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lb.set_anchors_preset(Control.PRESET_FULL_RECT)
		lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ui_layer.add_child(lb)
	NetManager.leave()
	await get_tree().create_timer(1.2).timeout
	get_tree().change_scene_to_file.call_deferred("res://scenes/main/main_menu.tscn")

## guest 输入上行（20Hz 节流；移动走 InputMap 动作；4/5/6 技能槽边沿上行；聊天输入条打开时暂停上行防误发）
## ★ 2026-11-01 扩（主人实机：联机 guest 只有走路+3个技能键，投球/瞄准/切人全没了）：
##   补上三项，全部走既有的 InputCommand 载荷（不新增消息类型）：
##     · 投球：鼠标左键 → 携带瞄准方向与力度
##     · 切人：1/2/3 键 → target_id
##   命中判定/球物理仍全部在 host 权威端执行，guest 只上报意图。
func _net_guest_forward_input(delta: float) -> void:
	_net_input_t += delta
	if _net_input_t < 0.05:
		return
	_net_input_t = 0.0
	if NetManager.session == null:
		return
	var mv := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var slot := -1
	for i in range(3):
		var key: int = [KEY_4, KEY_5, KEY_6][i]
		var pressed := Input.is_key_pressed(key)
		var prev: bool = _net_skill_prev.get(key, false)
		if pressed and not prev:
			slot = i
		_net_skill_prev[key] = pressed
	# 切人：1/2/3 → target_id（0/1/2）
	var switch_idx := -1
	for i in range(3):
		var k2: int = [KEY_1, KEY_2, KEY_3][i]
		var p2 := Input.is_key_pressed(k2)
		var pr2: bool = _net_switch_prev.get(k2, false)
		if p2 and not pr2:
			switch_idx = i
		_net_switch_prev[k2] = p2
	# 投球：鼠标左键边沿 + 当前光标方向/力度
	var do_throw := false
	var aim := Vector2.ZERO
	var power := 0.5
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		if not _net_throw_prev:
			do_throw = true
			var lp := get_local_mouse_position()
			var own: Node = input_mgr.controlled_player if input_mgr else null
			if own != null and is_instance_valid(own):
				var own2d := own as Node2D
				if own2d != null:
					aim = (lp - own2d.global_position).normalized()
				else:
					aim = Vector2.RIGHT
			else:
				aim = Vector2.RIGHT
		_net_throw_prev = true
	else:
		_net_throw_prev = false
	# W2 鼠标引导朝向（持续语义）：鼠标方向变化>5° 即随包上行（host 每包设 facing，与单机 update_aim_from_mouse 同字段）
	var aim_now := Vector2.ZERO
	var own: Node = input_mgr.controlled_player if input_mgr else null
	if own != null and is_instance_valid(own):
		var own2d := own as Node2D
		if own2d != null:
			var dv: Vector2 = get_local_mouse_position() - own2d.global_position
			if dv.length_squared() > 100.0:
				aim_now = dv.normalized()
	var aim_moved: bool = aim_now != Vector2.ZERO and (_net_last_aim == Vector2.ZERO or absf(aim_now.angle_to(_net_last_aim)) > 0.09)
	if aim_now != Vector2.ZERO:
		_net_last_aim = aim_now
	# 变化触发式上行：零输入且无事件且朝向未变不发包（省带宽；host 侧 0.5s 超时归零）
	if mv == Vector2.ZERO and slot == -1 and switch_idx == -1 and not aim_moved:
		return
	var cmd: Dictionary = NetSchema.make_input_command(
		NetManager.session.local_peer_id(), 0, mv, slot, switch_idx)
	if do_throw:
		cmd["aim_dir"] = aim
		cmd["throw_power"] = power
	elif aim_now != Vector2.ZERO and aim_moved:
		cmd["aim_dir"] = aim_now   # 鼠标引导朝向包（host 持续设 facing）
	NetManager.session.transport.send_to_host(NetSchema.MSG_INPUT_CMD, cmd)

var _net_switch_prev: Dictionary = {}
var _net_throw_prev: bool = false

var _net_input_t: float = 0.0
var _net_last_aim: Vector2 = Vector2.ZERO
var _net_skill_prev: Dictionary = {}

## 工单01 S5：联机三档通用阵容——roster 条目按 slot 落标准点位（1v1 单点位/COOP 与 6P 标准 3v3 点位），
## 空侧=AI 默认三人（COOP 敌队）；人类 peer≠1 标 net_human meta（ai_manager 排除，桥按指令驱动）
func _setup_net_teams_impl() -> void:
	var is_1v1 := str(_match_config.get("mode")) == "MP_1V1"
	var pa_pos: Array = [Vector2(-260, 0)] if is_1v1 else [Vector2(-260, -130), Vector2(-320, 0), Vector2(-260, 130)]
	var pb_pos: Array = [Vector2(260, 0)] if is_1v1 else [Vector2(260, -130), Vector2(320, 0), Vector2(260, 130)]
	var ra: Array = _match_config.get("roster_a", [])
	var rb: Array = _match_config.get("roster_b", [])
	for i in mini(ra.size(), pa_pos.size()):
		var e: Dictionary = ra[i]
		var cid := str(e.get("char_id", "")) if str(e.get("char_id", "")) != "" else "char_00%d" % (i + 1)
		var pl := _create_player(cid, "a", i == 0, pa_pos[i])
		team_a_players.append(pl)
		var pid := int(e.get("peer_id", 1))
		if pid != 1:
			pl.set_meta("net_human_peer", pid)   # 远端人类位（AI 排除；桥按指令驱动）
	for i in mini(rb.size(), pb_pos.size()):
		var e: Dictionary = rb[i]
		var cid := str(e.get("char_id", "")) if str(e.get("char_id", "")) != "" else "char_00%d" % (i + 4)
		var pl := _create_player(cid, "b", false, pb_pos[i])
		team_b_players.append(pl)
		pl.set_meta("net_human_peer", int(e.get("peer_id", 0)))
	# COOP 空敌侧=AI 默认三人（§二：队伍B=3 AI）
	# ★ 2026-10-31 修（主人实机截图：1v1 却生成 3 个敌人）：
	#   原条件只有 rb.is_empty()，**没判模式**——1v1 时 roster_b 一旦为空（或 guest peer 没对上）
	#   就给 B 队无条件塞 3 个 AI，变成 3v3。is_1v1 变量在 :388 已算好却只用在了出生点上。
	#   修法：AI 补位只在**非 1v1**模式生效；1v1 的 B 队永远是单人类位。
	if rb.is_empty() and not is_1v1:
		var ai_ids := ["char_004", "char_005", "char_006"]
		var ai_pos := [Vector2(260, -130), Vector2(320, 0), Vector2(260, 130)]
		for i in 3:
			team_b_players.append(_create_player(ai_ids[i], "b", false, ai_pos[i]))
	# 1v1 兜底：B 队必须恰好 1 人（roster_b 缺失时给一个 AI，不补三人）
	if is_1v1 and team_b_players.is_empty():
		team_b_players.append(_create_player("char_004", "b", false, Vector2(260, 0)))
		print("[Net] 1v1 兜底：B 队补 1 个 AI（roster_b 为空）")
	var na := team_a_players.size()
	var nb := team_b_players.size()
	print("[Net] 联机阵容生成（%s）: A=%d 人 B=%d 人" % [str(_match_config.get("mode")), na, nb])


func _setup_teams() -> void:
	"""创建双方球队"""
	if dev_prep_mode:
		return
	# 工单01 S5：联机阵容（configure_match 下发）——三档通用：roster 条目按 slot 落标准点位，空侧=AI 默认三人
	if NetManager.active and not _match_config.is_empty():
		_setup_net_teams_impl()
		# ★ 2026-11-01 修（主人实机：host 自己也控制不了球员）：
		#   _setup_net_teams_impl 提前 return，**跳过了单机分支末尾的 set_controlled_player**，
		#   导致联机对局里连 host 都没有受控位（相机不跟随、不能投球）。
		#   这里补：host 绑定自己 A 队 0 号位；guest 由 _net_guest_init 绑定本端球员。
		if input_mgr != null and team_a_players.size() > 0:
			var host_is_host: bool = NetManager.session == null or NetManager.session.is_host
			if host_is_host:
				input_mgr.all_team_players = team_a_players
				input_mgr.set_controlled_player(team_a_players[0])
				print("[Net] host 受控位已绑定 A 队 0 号位")
		return

	var team_a_ids := ["char_001", "char_002", "char_003"]
	var team_a_positions := [
		Vector2(-260, -130),
		Vector2(-320, 0),
		Vector2(-260, 130)
	]

	for i in range(3):
		var player := _create_player(team_a_ids[i], "a", i == 0, team_a_positions[i])
		team_a_players.append(player)

	var team_b_ids := ["char_004", "char_005", "char_006"]
	var team_b_positions := [
		Vector2(260, -130),
		Vector2(320, 0),
		Vector2(260, 130)
	]

	for i in range(3):
		var player := _create_player(team_b_ids[i], "b", false, team_b_positions[i])
		team_b_players.append(player)

	if auto_simulate:
		_auto_equip_spirits_for_sim()

	input_mgr.all_team_players = team_a_players
	input_mgr.set_controlled_player(team_a_players[0])

	GameManager.team_a = team_a_players
	GameManager.team_b = team_b_players


func _create_player(char_id: String, team_name: String, controlled: bool, start_pos: Vector2) -> CharacterBody2D:
	var player_script := load("res://scripts/battle/player.gd")
	var player := CharacterBody2D.new()
	player.name = "Player_%s_%d" % [team_name, team_a_players.size() + team_b_players.size()]
	player.set_script(player_script)
	player.position = start_pos
	player.collision_layer = 1
	player.collision_mask = 1  # layer 1 only(球员互碰),layer 5隔离墙由set_penalized动态控制
	add_child(player)
	player.initialize(char_id, team_name, controlled)
	# 连接被击败信号
	player.defeated.connect(_on_player_defeated)
	return player


func _assign_initial_ball() -> void:
	var coin := randi() % 2
	# P1方案A bug 修复：初始球不能分给玩家控制位（sim模式无人按键→全场僵死）
	# team_x_players[0] 是玩家位，[1]/[2] 是 AI 队友。sim 模式下优先分给 AI
	var team_a_carrier_idx: int = 1 if auto_simulate else 0
	var team_b_carrier_idx: int = 0  # 队B全是 AI
	if coin == 0:
		ball_node.return_to_player(team_a_players[team_a_carrier_idx])
	else:
		ball_node.return_to_player(team_b_players[team_b_carrier_idx])
	print("[Match] 初始球权分配给队%s 位置%d" % ["A" if coin == 0 else "B", (team_a_carrier_idx if coin == 0 else team_b_carrier_idx) + 1])


func _setup_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UILayer"
	ui_layer.layer = 10
	add_child(ui_layer)

	var hud_script := load("res://scripts/battle/battle_hud.gd")
	var hud := Control.new()
	hud.name = "HUD"
	hud.set_script(hud_script)
	ui_layer.add_child(hud)

	# 绑定球员引用到HUD
	var team_a_arr: Array[CharacterBody2D] = []
	team_a_arr.assign(team_a_players)
	var team_b_arr: Array[CharacterBody2D] = []
	team_b_arr.assign(team_b_players)
	# 快捷技能栏名册数据源（d18fee1）：_setup_ui 先于 _setup_spirit_system 执行，此处 spirit_system 可为 null（防御）
	hud.spirit_trigger = (spirit_system.skill_trigger if "skill_trigger" in spirit_system else null) if spirit_system != null else null
	# 工单01 主人实测（面板对称）：guest 视角=本端队(B)在底、敌方(A)在顶——两端各自按本端队构建=天然对称
	var local_team := "b" if (NetManager.active and NetManager.session != null and not NetManager.session.is_host) else "a"
	if local_team == "b":
		hud.setup_players(team_b_arr, team_a_arr)
	else:
		hud.setup_players(team_a_arr, team_b_arr)

	# 通信系统在 _setup_ai_manager 之后创建,这里先保存HUD引用
	# HUD的comm_system连接在 _setup_comm_system 中完成


# ===== 信号处理 =====

func _on_player_switch(index: int) -> void:
	var players: Array[CharacterBody2D] = input_mgr.all_team_players
	if index < players.size():
		var target: CharacterBody2D = players[index]
		input_mgr.set_controlled_player(target)
		print("[Match] 切换控制球员 -> %s" % (target.char_data.get("name") if target.char_data.has("name") else ""))


func _on_throw_requested(direction: Vector2, power: float) -> void:
	var player: CharacterBody2D = input_mgr.controlled_player
	if player == null or not player.is_carrying_ball:
		return

	var damage: float = player._get_effective_value("attack", player.attack_power)
	var max_dist: float = 300.0 + power * 500.0

	var skills: Array[Dictionary] = []
	for skill_id in player.equipped_skills:
		var skill_data: Dictionary = DataManager.get_skill_by_id(str(skill_id))
		if not skill_data.is_empty():
			skills.append(skill_data)

	player.set_carrying_ball(false)
	# P0 空中斜线：空中出手时带球点高度与俯角（地面发球 start_z=-1 恒高不变）
	var throw_start_z: float = input_mgr.last_throw_start_z if input_mgr else -1.0
	var throw_pitch: float = input_mgr.last_throw_pitch_deg if input_mgr else 0.0
	ball_node.launch(player.global_position, direction, damage, max_dist, player, skills, throw_start_z, throw_pitch)
	# P1 发球后清路径高亮（场地光标常驻，由 cursor 信号继续驱动）
	_clear_path_highlights()


## ★ 2026-11-01：host 侧执行 guest 上报的投球（照抄 _on_throw_requested 的球物理，仅换成指定球员）
## guest 只报"往哪投、多大力"，命中/伤害/球轨迹全部在这里算，保持 host 权威。
func apply_remote_throw(player: CharacterBody2D, direction: Vector2, power: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	if not player.is_carrying_ball:
		return
	var damage: float = player._get_effective_value("attack", player.attack_power)
	var max_dist: float = 300.0 + power * 500.0
	var skills: Array[Dictionary] = []
	for skill_id in player.equipped_skills:
		var skill_data: Dictionary = DataManager.get_skill_by_id(str(skill_id))
		if not skill_data.is_empty():
			skills.append(skill_data)
	player.set_carrying_ball(false)
	# guest 无本地瞄准高度数据：地面发球（start_z=-1 恒高，与单机默认一致）
	ball_node.launch(player.global_position, direction, damage, max_dist, player, skills, -1.0, 0.0)
	print("[Net] 执行远端投球：%s 方向=%s 力度=%.2f" % [str(player.char_data.get("name", "?")), str(direction), power])


func _on_throw_cancelled() -> void:
	print("[Match] 发球取消")
	# 清除瞄准线
	if aim_line:
		aim_line.visible = false
	_cleanup_old_aim_lines()
	# P1 清除命中预览高亮
	_clear_path_highlights()


## P1 清除全部路径高亮
func _clear_path_highlights() -> void:
	for pl in _path_highlighted:
		if is_instance_valid(pl):
			pl.set_path_highlight(false)
	_path_highlighted = []
	_aim_cursor_highlight = false


func _on_catch_entered() -> void:
	pass


func _on_catch_exited() -> void:
	pass


func _on_skill_requested(slot: int) -> void:
	var player: CharacterBody2D = input_mgr.controlled_player
	if player:
		player.use_skill(slot)


func _on_skill_cancel_requested(player_id: int) -> void:
	"""C键取消技能请求"""
	var player: CharacterBody2D = input_mgr.controlled_player
	if player and player.get_instance_id() == player_id:
		player.clear_active_skill()
		print("[BattleManager] 玩家技能已取消")


func _on_quick_command(command: int) -> void:
	"""玩家快捷指令 → 通过通信系统发送"""
	if comm_system and input_mgr and input_mgr.controlled_player:
		comm_system.try_send_message(input_mgr.controlled_player, command)


func _on_comm_message_sent(sender: CharacterBody2D, msg_type: int, team: String) -> void:
	"""通信消息发送后:显示气泡 + 记录消息"""
	comm_system.record_message(sender, msg_type)

	var player_team: String = "a"
	if input_mgr and input_mgr.controlled_player:
		player_team = input_mgr.controlled_player.team

	if team == player_team:
		var text: String = ""
		match msg_type:
			0: text = "防守!"
			1: text = "传我!"
			2: text = "别传!"
			_: text = "..."
		_show_message_bubble(sender, text, 0.5)
	else:
		_show_opponent_dots(sender, 0.5)


func _show_message_bubble(player: CharacterBody2D, text: String, duration: float) -> void:
	"""在球员头顶显示消息气泡"""
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 0.8))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.z_index = 100
	add_child(label)
	message_bubbles.append({"label": label, "timer": duration, "player": player})


func _show_opponent_dots(player: CharacterBody2D, duration: float) -> void:
	"""在对手球员右下角显示省略号"""
	var label := Label.new()
	label.text = "。。。"
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.6))
	label.z_index = 100
	add_child(label)
	message_bubbles.append({"label": label, "timer": duration, "player": player, "is_opponent": true})


func _update_message_bubbles(delta: float) -> void:
	"""每帧更新消息气泡位置和计时"""
	var expired: Array[Dictionary] = []

	for bubble in message_bubbles:
		bubble["timer"] -= delta
		if bubble["timer"] <= 0.0:
			expired.append(bubble)
			continue

		var player: CharacterBody2D = bubble["player"]
		var label: Label = bubble["label"]
		if not is_instance_valid(player) or not is_instance_valid(label):
			expired.append(bubble)
			continue

		var pos: Vector2 = player.global_position
		# 区分对手省略号(右下角)和队友消息(头顶)
		if bubble.get("is_opponent", false):
			label.global_position = Vector2(pos.x + 20.0, pos.y + 20.0)
		else:
			label.global_position = Vector2(pos.x - label.size.x / 2.0, pos.y - 65.0)

	for bubble in expired:
		if is_instance_valid(bubble["label"]):
			bubble["label"].queue_free()
		message_bubbles.erase(bubble)


func _on_player_defeated(player: CharacterBody2D) -> void:
	"""处理球员被击败事件:移动到外场并设置惩罚状态"""
	var pname: String = player.char_data.get("name", "?") if player.char_data else "?"
	print("[Match] %s (队%s) 被击败,移动到外场" % [pname, player.team])

	# 暂停比赛（单机语义：暂停等玩家处置；联机=D7/D11 出局不干扰比赛进行，流放转外场照走）
	if not NetManager.active:
		GameManager.pause_match()

	# 计算偏移量(避免多个球员同时被击败时重叠)
	var defeated_count: int = 0
	for p in team_a_players + team_b_players:
		if p.is_defeated and p != player:
			defeated_count += 1

	# 移动到外场
	field_zone.start_field_transition(player, defeated_count)

	# 等待【自己的】传送完成（忽略其他球员的传送信号）
	var completed_player: CharacterBody2D = await field_zone.player_transition_completed
	while completed_player != player:
		completed_player = await field_zone.player_transition_completed

	# 设置惩罚状态(限制在外场内) + 碰撞层
	# 注：_on_player_transition_completed 也会设置惩罚和建墙
	# 这里双重保障，确保不遗漏
	if not player.is_penalized:
		player.set_penalized(true)
		_build_penalty_enclosure(player.team)
		_ensure_all_penalty_enclosures()

	# 恢复比赛
	GameManager.resume_match()

	print("[Match] %s (队%s) 已移动到外场并设置惩罚状态" % [pname, player.team])


# ===== 违规检测与处理 =====

func _check_violations() -> void:
	"""每帧检查所有球员是否违规"""
	var players_to_clear: Array[CharacterBody2D] = []

	for player: CharacterBody2D in team_a_players + team_b_players:
		# 跳过无效/已击败/传送中/被惩罚球员
		if not player or not is_instance_valid(player):
			players_to_clear.append(player)
			continue
		if player.is_defeated or field_zone.is_player_transitioning(player):
			players_to_clear.append(player)
			continue
		var penalized_val = player.get("is_penalized")
		if penalized_val != null and penalized_val:
			players_to_clear.append(player)
			continue

		var violation: int = field_zone.check_zone_violation(player)

		# 检查是否新违规
		if violation != field_zone.ViolationType.NONE:
			if player not in violating_players:
				# 新违规,触发处理
				_handle_violation(player, violation)
				violating_players[player] = violation
		else:
			# 未违规,清除记录
			if player in violating_players:
				violating_players.erase(player)

	# 清理无效记录
	for player in players_to_clear:
		violating_players.erase(player)


func _handle_violation(player: CharacterBody2D, violation_type: int) -> void:
	"""处理违规事件"""
	# 暂停比赛（单机语义：暂停等玩家处置；联机=D7/D11 出局不干扰比赛进行，流放转外场照走）
	if not NetManager.active:
		GameManager.pause_match()

	# 计算对手得分
	var scoring_team := "b" if player.team == "a" else "a"
	GameManager.add_score(scoring_team)

	# 播报违规
	var violation_text: String
	match violation_type:
		field_zone.ViolationType.BLUE_BOUNDARY:
			violation_text = "越出禁区"
		field_zone.ViolationType.CROSS_MIDLINE:
			violation_text = "越中线"
		field_zone.ViolationType.CROSS_FIELD_BOUNDARY:
			violation_text = "越内外场边界"
		_:
			violation_text = "未知违规"
	print("[Match] 违规: %s %s! 队%s 得分" % [(player.char_data.get("name") if player.char_data.has("name") else ""), violation_text, scoring_team.to_upper()])

	# 安排传送(1秒延迟后)
	_schedule_transfer(player, violation_type)


func _schedule_transfer(player: CharacterBody2D, violation_type: int) -> void:
	"""安排传送到自己的外场(防重叠)"""
	# 计算偏移索引(同一外场已安排的传送数)
	var offset_index := 0
	for item in pending_transfers:
		var p = item["player"]
		if p and p.team == player.team:
			offset_index += 1

	pending_transfers.append({
		"player": player,
		"offset_index": offset_index,
		"timer": TRANSFER_DELAY
	})
	print("[Match] 安排传送: %s -> 偏移%d, %s后执行" % [(player.char_data.get("name") if player.char_data.has("name") else ""), offset_index, TRANSFER_DELAY])


func _process(delta: float) -> void:
	"""每帧处理:违规检测 + 传送队列 + 朝向箭头 + 通信 + 气泡"""
	# 累计比赛时长
	if match_started and not GameManager.is_paused:
		match_duration += delta
	# 断点C：联机终局回大厅倒计时
	if _net_return_timer > 0.0:
		_net_return_timer -= delta
		if _net_return_timer <= 0.0:
			_net_return_timer = -1.0
			_net_return_to_menu()
	# 2026-11-01：联机中场倒计时文案
	if _is_net_half:
		_update_net_half_notice()
	# 2026-11-01：客机窗口焦点提示（每帧刷，成本仅一次字符串拼接）
	if _is_net_guest:
		_update_guest_focus_hint()
	# 2026-11-01：联机对局失焦大字提示（host/guest 通用）
	if _is_net_battle():
		_ensure_focus_banner()
		_update_focus_banner()
	# 工单01 S5：联机 host 快照 20Hz 出向
	if _net_bridge != null:
		_net_bridge.tick(delta)
	# 工单01 S5-2：host 远端指令驱动 / guest 快照渲染+输入上行
	if _net_bridge != null and NetManager.active and NetManager.session != null:
		if NetManager.session.is_host:
			_net_bridge.apply_remote(delta)
		else:
			_net_bridge.apply_snapshot_to_scene(delta)
			_net_guest_forward_input(delta)
			_maybe_guest_selftest()
	
	_check_violations()
	_update_all_player_arrows()
	_update_message_bubbles(delta)

	# AI通信评估(仅比赛中)
	if match_started and comm_system:
		comm_system.evaluate_ai_messages(delta)

	# 处理传送队列（违规传送）
	if pending_transfers.is_empty():
		return

	var all_done := true
	for item in pending_transfers:
		var p = item["player"]
		var offset = item["offset_index"] if item.has("offset_index") else 0
		if p and is_instance_valid(p):
			item["timer"] -= delta
			if item["timer"] <= 0:
				# 执行传送（传送完成后 _on_player_transition_completed 会设置惩罚+建墙）
				field_zone.start_field_transition(p, offset)
				item["player"] = null  # 标记已完成
			else:
				all_done = false

	# 所有传送完成后恢复比赛
	if all_done:
		pending_transfers.clear()
		GameManager.resume_match()
		GameManager.resume_match()
		print("[Match] 传送完成,比赛恢复")


func _on_match_paused() -> void:
	"""比赛暂停时停止输入"""
	if input_mgr:
		input_mgr.set_physics_process(false)

	# 工单01 S5 欠账补：暂停/恢复双端同步（NOTICE pause；guest 转真暂停）
	if NetManager.active and NetManager.session != null and NetManager.session.is_host:
		NetManager.session.broadcast_notice_raw(NetSchema.make_notice("pause", "", "true"))

func _on_match_resumed() -> void:
	"""比赛恢复时恢复输入"""
	if input_mgr:
		input_mgr.set_physics_process(true)
	# 重新启用所有玩家物理处理
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			player.set_physics_process(true)

	# 工单01 S5 欠账补：恢复同步广播
	if NetManager.active and NetManager.session != null and NetManager.session.is_host:
		NetManager.session.broadcast_notice_raw(NetSchema.make_notice("pause", "", "false"))

func _on_phase_changed(new_phase: int) -> void:
	match new_phase:
		GameManager.MatchPhase.FIRST_HALF:
			print("[Match] 上半场开始!")
		GameManager.MatchPhase.HALF_TIME:
			print("[Match] 中场休息")
			# 自动模拟模式跳过备战面板，直接等倒计时进入下半场
			if auto_simulate:
				return
			# ★ 2026-11-01 修（主人实测：联机中场双方不同步、且推不动下一阶段）：
			#   原实现无条件走单机中场：弹备战面板 + 藏场地/球/球员/HUD + 要求本地点按钮/等倒计时，
			#   联机下 guest 没有这条流程（且 host 端那套"本地备战"语义根本不存在）→ 两端各走各的。
			#   联机分支：不弹单机面板、不藏场地，只压一条"中场休息"提示 + 冻结，
			#   GameManager 的中场倒计时到点自动进下半场（不依赖任何人点按钮）。
			if _is_net_battle():
				_is_net_half = true
				match_started = false
				if input_mgr:
					input_mgr.match_started = false
				_freeze_all_for_half_time()
				_show_net_half_notice()
				return
			_is_half_time_prep = true
			# 锁定输入（比赛停止，但倒计时继续）
			match_started = false
			if input_mgr:
				input_mgr.match_started = false
			# 冻结全场（球员停止、球停止）
			_freeze_all_for_half_time()
			# 显示中场备战面板（倒计时自动结束，无需玩家点按钮）
			_show_half_time_prep()
		GameManager.MatchPhase.SECOND_HALF:
			print("[Match] 下半场开始!")
			# ★ 2026-11-01：联机中场收尾（撤提示 + 解锁 + 球恢复），与单机备战面板分支并列
			if _is_net_half:
				_is_net_half = false
				_hide_net_half_notice()
				match_started = true
				if input_mgr:
					input_mgr.match_started = true
				if ball_node != null and "is_active" in ball_node:
					ball_node.is_active = true
				if ai_mgr != null and ai_mgr.has_method("refresh_all_speeds"):
					ai_mgr.refresh_all_speeds()
				print("[Net] 联机中场结束，自动进入下半场")
			# 从中场休息恢复：隐藏备战面板、恢复场地、解锁输入
			if _is_half_time_prep:
				_is_half_time_prep = false
				_hide_half_time_prep()
				# 2026-09-28 平台窗口修复（主人实机报告"下半场卡死"）：--fullai/平台双队全 AI
				# 无人点击备战面板，解锁+球恢复住在 _on_prep_match_started 点击流——此处对
				# 全 AI 观察态补恢复，否则 match_started=false 使 AI 总闸停摆+ball is_active=false，
				# 下半场全场冻结至终场（实测三种子 88~91s 起僵死，探针僵死检测抓取）
				if not auto_simulate and input_mgr != null and input_mgr.controlled_player == null:
					match_started = true
					input_mgr.match_started = true
					if ball_node != null and "is_active" in ball_node:
						ball_node.is_active = true
					if ai_mgr != null and ai_mgr.has_method("refresh_all_speeds"):
						ai_mgr.refresh_all_speeds()
		GameManager.MatchPhase.RESULTS:
			print("[Match] 比赛结束! 最终比分: %d - %d" % [GameManager.score_team_a, GameManager.score_team_b])
			# 锁定输入（防止结算期间玩家继续操作）
			match_started = false
			if input_mgr:
				input_mgr.match_started = false
			# 比赛结束，清空已吃食物
			if NutritionManager != null:
				NutritionManager.clear_active_food()
			# ★ 2026-11-01 修（主人实测：联机终局端到"结算"就走不动 / 弹的是单机结算）：
			#   联机结算入口只有一个：会话 RESULT（host 广播 → guest 收）+ 30 秒回大厅（_on_net_match_ended）。
			#   若在这里再弹单机结算界面，就会出现"两套收尾打架 + 联机重复发单人奖励/战绩"。
			#   单机/sim 路径零影响（_is_net_battle() 在 sim 恒 false）。
			if _is_net_battle():
				print("[Net] 联机终局：跳过单机结算界面（会话 RESULT 已发，30 秒后回大厅）")
				return
			# 停止个人数据采集
			if player_stats:
				player_stats.stop_recording()
				# 记录最终体力
				for p in team_a_players + team_b_players:
					if p and is_instance_valid(p):
						player_stats.record_final_stamina(p)
				player_stats.print_report()
			# 延迟2秒后弹出结算界面
			_show_result_ui_delayed()


## 中场休息冻结全场
func _freeze_all_for_half_time() -> void:
	# 球员停止移动
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			player.velocity = Vector2.ZERO
	# 球停止（Area2D 使用 is_active 控制飞行）
	if ball_node and ball_node.has_method("set"):
		ball_node.is_active = false
	print("[Match] 中场休息：全场已冻结")


## ★ 2026-11-01 联机中场提示（替代单机备战面板）
## 要点：不藏场地/球/球员（联机两边都要看得见场上），不依赖点击，倒计时到点自动进下半场。
var _is_net_half: bool = false
var _net_half_label: Label = null

func _show_net_half_notice() -> void:
	_hide_net_half_notice()
	if ui_layer == null:
		return
	var lb := Label.new()
	lb.name = "NetHalfNotice"
	lb.text = "中场休息"
	lb.theme_type_variation = "LblTitle"
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lb.add_theme_font_size_override("font_size", 52)
	lb.set_anchors_preset(Control.PRESET_FULL_RECT)
	lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(lb)
	_net_half_label = lb
	print("[Net] 联机中场：显示休息提示（不弹单机备战面板，倒计时自动进下半场）")


func _hide_net_half_notice() -> void:
	if _net_half_label != null and is_instance_valid(_net_half_label):
		_net_half_label.queue_free()
	_net_half_label = null


## 每帧刷新联机中场倒计时文案（只在联机中场期间生效）
func _update_net_half_notice() -> void:
	if _net_half_label == null or not is_instance_valid(_net_half_label):
		return
	var left: float = maxf(0.0, GameManager.match_time)
	_net_half_label.text = "中场休息　%02d:%02d" % [int(left) / 60, int(left) % 60]


## 显示中场休息备战面板（倒计时自动结束，无需玩家点按钮）
func _show_half_time_prep() -> void:
	# 注意：不暂停 GameManager，倒计时正常走，时间到自动进下半场

	# 隐藏比赛场地
	if field_zone:
		field_zone.visible = false
	if ball_node:
		ball_node.visible = false
	for p: CharacterBody2D in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			p.visible = false
	if penalty_walls:
		penalty_walls.visible = false
	if aim_line:
		aim_line.visible = false
	if mouse_cursor:
		mouse_cursor.visible = false
	if aim_arrow and is_instance_valid(aim_arrow):
		aim_arrow.visible = false
	if cursor_ring and is_instance_valid(cursor_ring):
		cursor_ring.visible = false

	# 隐藏比赛HUD
	var hud_node = ui_layer.get_node_or_null("HUD") if ui_layer else null
	if hud_node:
		hud_node.visible = false

	# 显示备战界面
	preparation_ui.visible = true

	# 设置中场休息模式（隐藏开始按钮，显示倒计时）
	if preparation_ui.has_method("set_half_time_mode"):
		preparation_ui.set_half_time_mode(true)

	print("[Match] 中场休息备战面板已显示")


## 隐藏中场休息备战面板，恢复下半场
func _hide_half_time_prep() -> void:
	# 恢复中场休息模式（恢复按钮等）
	if preparation_ui.has_method("set_half_time_mode"):
		preparation_ui.set_half_time_mode(false)

	# 隐藏备战界面
	preparation_ui.visible = false

	# 显示比赛场地
	if field_zone:
		field_zone.visible = true
	if ball_node:
		ball_node.visible = true
	for p: CharacterBody2D in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			p.visible = true
	if penalty_walls:
		penalty_walls.visible = true
	if aim_line:
		aim_line.visible = true
	if mouse_cursor:
		mouse_cursor.visible = true
	if aim_arrow and is_instance_valid(aim_arrow):
		aim_arrow.visible = true
	if cursor_ring and is_instance_valid(cursor_ring):
		cursor_ring.visible = true

	# 显示比赛HUD
	var hud_node = ui_layer.get_node_or_null("HUD") if ui_layer else null
	if hud_node:
		hud_node.visible = true

	# 解锁输入
	match_started = true
	if input_mgr:
		input_mgr.match_started = true

	# 重新计算属性加成（确保中场换的装备/食物生效）
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player) and player.has_method("refresh_bonuses"):
			player.refresh_bonuses()
	# 刷新AI速度
	if ai_mgr and ai_mgr.has_method("refresh_all_speeds"):
		ai_mgr.refresh_all_speeds()

	# 刷新主控球员技能
	if input_mgr and input_mgr.has_method("refresh_controlled_skills"):
		input_mgr.refresh_controlled_skills()

	print("[Match] 中场休息结束，下半场已恢复")


# ===== 隔离墙管理 =====

func _create_penalty_walls() -> void:
	"""创建外场隔离墙容器(初始为空,按需为被惩罚球员动态添加)"""
	penalty_walls = Node2D.new()
	penalty_walls.name = "PenaltyWalls"
	add_child(penalty_walls)
	print("[Match] 隔离墙容器创建完成(按需动态添加)")


func _create_penalty_wall(pos: Vector2, size: Vector2, wall_name: String = "PenaltyWall") -> void:
	"""创建单个隔离墙"""
	var wall := StaticBody2D.new()
	wall.position = pos
	wall.name = wall_name

	# 设置碰撞层:layer 5 (penalty_walls)
	wall.collision_layer = 1 << 4  # bit 4 = layer 5
	wall.collision_mask = 0  # 墙不检测任何碰撞,只阻挡球员

	var wall_shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = size
	wall_shape.shape = rect
	wall.add_child(wall_shape)

	penalty_walls.add_child(wall)


func _build_penalty_enclosure(team: String) -> void:
	"""为指定队伍的外场动态创建完整隔离墙(匹配凹字形)"""
	var wall_prefix: String = "enclosure_%s_" % team
	#  先清理该队伍旧的隔离 墙
	_remove_penalty_enclosure(team)

	var wall_count: int = 0
	if team == "a":
		# 右外场 凹字形隔离
		# 外围4面(矩形外框)
		_create_penalty_wall(Vector2(249.0, 0.0), Vector2(2.0, 650.0), wall_prefix + "left")    # 左边 x=249
		_create_penalty_wall(Vector2(511.0, 0.0), Vector2(2.0, 650.0), wall_prefix + "right")   # 右边 x=511
		_create_penalty_wall(Vector2(380.0, -326.0), Vector2(260.0, 2.0), wall_prefix + "top")    # 上边
		_create_penalty_wall(Vector2(380.0, 325.0), Vector2(260.0, 2.0), wall_prefix + "bot")     # 下边
		# 缺口密封墙(封堵上下臂之间的内场缺口 x=[250,380] y=[-260,260])
		_create_penalty_wall(Vector2(381.0, 0.0), Vector2(2.0, 520.0), wall_prefix + "gap_inner")  # 主体内侧 x=381, y=[-260,260]
		_create_penalty_wall(Vector2(315.0, -261.0), Vector2(130.0, 2.0), wall_prefix + "gap_top")  # 缺口上边 y=-261, x=[250,380]
		_create_penalty_wall(Vector2(315.0, 261.0), Vector2(130.0, 2.0), wall_prefix + "gap_bot")   # 缺口下边 y=261, x=[250,380]
		wall_count = 7
	else:
		# 左外场 凹字形隔离
		# 外围4面(矩形外框)
		_create_penalty_wall(Vector2(-511.0, 0.0), Vector2(2.0, 650.0), wall_prefix + "left")   # 左边 x=-511
		_create_penalty_wall(Vector2(-249.0, 0.0), Vector2(2.0, 650.0), wall_prefix + "right")  # 右边 x=-249
		_create_penalty_wall(Vector2(-380.0, -326.0), Vector2(260.0, 2.0), wall_prefix + "top")   # 上边
		_create_penalty_wall(Vector2(-380.0, 325.0), Vector2(260.0, 2.0), wall_prefix + "bot")    # 下边
		# 缺口密封墙(封堵上下臂之间的内场缺口 x=[-380,-250] y=[-260,260])
		_create_penalty_wall(Vector2(-381.0, 0.0), Vector2(2.0, 520.0), wall_prefix + "gap_inner")  # 主体内侧 x=-381, y=[-260,260]
		_create_penalty_wall(Vector2(-315.0, -261.0), Vector2(130.0, 2.0), wall_prefix + "gap_top")  # 缺口上边 y=-261, x=[-380,-250]
		_create_penalty_wall(Vector2(-315.0, 261.0), Vector2(130.0, 2.0), wall_prefix + "gap_bot")   # 缺口下边 y=261, x=[-380,-250]
		wall_count = 7

	print("[Match] 队%s 外场隔离墙已建(%d面)" % [team, wall_count])


func _remove_penalty_enclosure(team: String) -> void:
	"""移除指定队伍的隔离墙"""
	if not penalty_walls or not is_instance_valid(penalty_walls):
		return
	var wall_prefix: String = "enclosure_%s_" % team
	var to_remove: Array[Node] = []
	for child in penalty_walls.get_children():
		if child.name.begins_with(wall_prefix):
			to_remove.append(child)
	for child in to_remove:
		child.queue_free()
	if to_remove.size() > 0:
		print("[Match] 队%s 旧隔离墙已清除(%d面)" % [team, to_remove.size()])


func _ensure_all_penalty_enclosures() -> void:
	"""确保所有有被淘汰球员的队伍都有隔离墙（兜底，防止遗漏）"""
	for team_name: String in ["a", "b"]:
		var has_defeated: bool = false
		var players: Array = team_a_players if team_name == "a" else team_b_players
		for p: CharacterBody2D in players:
			if p and is_instance_valid(p) and p.is_defeated:
				has_defeated = true
				break
		if has_defeated:
			# 检查是否已有隔离墙
			var wall_prefix: String = "enclosure_%s_" % team_name
			var has_walls: bool = false
			if penalty_walls and is_instance_valid(penalty_walls):
				for child in penalty_walls.get_children():
					if child.name.begins_with(wall_prefix):
						has_walls = true
						break
			if not has_walls:
				print("[Match] ⚠️ 队%s 有被淘汰球员但缺少隔离墙，补建!" % team_name)
				_build_penalty_enclosure(team_name)
				# 补设置惩罚状态
				for p: CharacterBody2D in players:
					if p and is_instance_valid(p) and p.is_defeated:
						if not p.is_penalized:
							p.set_penalized(true)
							print("[Match] ⚠️ 补设置 %s 惩罚状态" % (p.char_data.get("name", "?") if p.char_data else "?"))


func _on_player_transition_completed(player: CharacterBody2D) -> void:
	"""球员传送完成：设置惩罚状态+建墙（违规传送和击败传送都走这里）"""
	if player and player.has_method("set_penalized"):
		if not player.is_penalized:
			player.set_penalized(true)
			_build_penalty_enclosure(player.team)
			_ensure_all_penalty_enclosures()
	var pname: String = player.char_data.get("name", "?") if player and player.char_data else "?"
	print("[Match] %s 传送完成" % pname)


# ===== 瞄准可视化 =====

func _create_aim_visuals() -> void:
	"""创建瞄准线可视化"""
	# 瞄准虚线
	aim_line = Line2D.new()
	aim_line.width = 3.0
	aim_line.default_color = Color(1, 1, 0, 0.7)  # 黄色半透明
	add_child(aim_line)
	aim_line.visible = false

	# 鼠标光标点(十字准星)
	mouse_cursor = ColorRect.new()
	mouse_cursor.size = Vector2(10, 10)
	mouse_cursor.position = Vector2(-5, -5)
	mouse_cursor.color = Color(1, 1, 0, 0.9)
	add_child(mouse_cursor)
	mouse_cursor.visible = false


func _on_aim_info_updated(aim_info: Dictionary) -> void:
	"""瞄准信息更新"""
	if not aim_info["aiming"]:
		aim_line.visible = false
		mouse_cursor.visible = false
		_cleanup_old_aim_lines()
		_clear_path_highlights()
		# 场地投影光标为常驻功能（由 cursor 信号每帧驱动），此处不关闭
		return

	var start: Vector2 = aim_info["start"]
	var end: Vector2 = aim_info["end"]
	var power: float = aim_info["power"]
	var direction: Vector2 = aim_info["direction"]
	var distance: float = aim_info["distance"]

	# 清理旧的虚线段
	_cleanup_old_aim_lines()

	# 绘制新的虚线效果(通过多个短线实现)
	_draw_dashed_line(start, end, direction, distance)

	# 更新瞄准线
	aim_line.clear_points()
	aim_line.add_point(start)
	aim_line.add_point(end)
	aim_line.width = 2.0 + power * 2.0  # 力度越大线越粗
	aim_line.default_color = Color(1, 1, 0, 0.5 + power * 0.5)  # 力度越大线越明显
	aim_line.visible = true

	# 更新鼠标光标点
	mouse_cursor.global_position = end
	mouse_cursor.visible = true

	# 更新瞄准线末端箭头
	_update_aim_arrow(end, direction)

	# P1 命中预览：瞄准路径经过的球员高亮（提示非锁定）
	_update_path_highlights(aim_info)


## P1 命中预览高亮：瞄准路径上"球会经过其可命中高度窗口"的玩家亮头像
func _update_path_highlights(aim_info: Dictionary) -> void:
	var p = input_mgr.controlled_player if input_mgr else null
	if p == null:
		return
	var start_z: float = p.get_ball_origin_z()
	# 俯角与 input_manager 发球口径一致：空中出手俯向鼠标点，地面出手恒高
	var pitch: float = 0.0
	if p.z_height > 0.0:
		pitch = -rad_to_deg(atan2(start_z, aim_info["distance"]))
	var hits: Array = ball_node.preview_path_hits(
		p.global_position, start_z, pitch, aim_info["distance"],
		aim_info["direction"], _get_all_players())
	# diff 更新高亮集合
	for pl in _path_highlighted:
		if is_instance_valid(pl) and not hits.has(pl):
			pl.set_path_highlight(false)
	for pl in hits:
		if is_instance_valid(pl) and not _path_highlighted.has(pl):
			pl.set_path_highlight(true)
	_path_highlighted = hits
	# 场地光标红色态 = 路径上有命中者（显示与否由 cursor 常显驱动统一处理）
	_aim_cursor_highlight = not hits.is_empty()


func _get_all_players() -> Array:
	var all: Array = []
	if team_a_players:
		all.append_array(team_a_players)
	if team_b_players:
		all.append_array(team_b_players)
	return all


func _draw_dashed_line(start: Vector2, end: Vector2, direction: Vector2, total_distance: float) -> void:
	"""绘制虚线效果"""
	const dash_length: float = 15.0  # 虚线段长
	const gap_length: float = 10.0   # 虚线间隙

	var current_dist: float = 0.0
	var dash_on := true

	while current_dist < total_distance:
		var segment_length: float
		if dash_on:
			segment_length = min(dash_length, total_distance - current_dist)
		else:
			segment_length = min(gap_length, total_distance - current_dist)

		if dash_on:
			# 添加虚线段
			var line_start := start + direction * current_dist
			var line_end := start + direction * (current_dist + segment_length)

			var line := Line2D.new()
			line.width = 2.0
			line.default_color = Color(1, 1, 0, 0.6)
			line.add_point(line_start)
			line.add_point(line_end)
			add_child(line)
			aim_dots.append(line)

		current_dist += segment_length
		dash_on = not dash_on


func _cleanup_old_aim_lines() -> void:
	"""清理旧的虚线段"""
	for line in aim_dots:
		if is_instance_valid(line):
			line.queue_free()
	aim_dots.clear()


func _on_cursor_info_updated(cursor_info: Dictionary) -> void:
	"""鼠标光标圆环更新"""
	var pos: Vector2 = cursor_info["pos"]
	var timer: float = cursor_info["timer"]
	var max_radius: float = cursor_info["max_radius"]

	# 计算动态半径(呼吸效果)
	var radius: float = max_radius * (0.7 + 0.3 * sin(timer))

	# 创建或更新圆环
	if not cursor_ring or not is_instance_valid(cursor_ring):
		cursor_ring = Polygon2D.new()
		add_child(cursor_ring)
		cursor_ring.z_index = 100  # 在最上层

	var circle_points: PackedVector2Array = _create_circle_points(pos, radius, 32)
	cursor_ring.polygon = circle_points
	cursor_ring.color = Color(1, 1, 0, 0.6)  # 黄色半透明
	cursor_ring.antialiased = true
	cursor_ring.visible = true

	# P1 场地投影光标常显：鼠标在球场内（±650/±390=3D 场地范围）即显示，出界隐藏。
	# 与瞄准解耦（永久性功能）；瞄准标中球员时由 _aim_cursor_highlight 置红
	if bridge_3d and bridge_3d.has_method("set_aim_cursor"):
		# FP 期间鼠标被捕获（无屏幕位置），场地光标一并隐藏
		var in_field: bool = absf(pos.x) <= 650.0 and absf(pos.y) <= 390.0 \
			and (input_mgr == null or input_mgr.get("fp_mode") != true)
		bridge_3d.set_aim_cursor(in_field, pos, _aim_cursor_highlight and is_input_aiming())


func _update_all_player_arrows() -> void:
	"""统一更新所有球员的朝向箭头(每帧调用)"""
	var all_players: Array = []
	for p in team_a_players:
		if p and is_instance_valid(p):
			all_players.append(p)
	for p in team_b_players:
		if p and is_instance_valid(p):
			all_players.append(p)

	for player: CharacterBody2D in all_players:
		if player not in player_arrows:
			player_arrows[player] = _create_player_arrow()
			add_child(player_arrows[player])

		var arrow: Polygon2D = player_arrows[player]
		if not arrow or not is_instance_valid(arrow):
			player_arrows.erase(player)
			continue

		var direction: Vector2 = player.facing_direction
		_update_player_arrow(arrow, player.global_position, direction, player)


func _create_player_arrow() -> Polygon2D:
	"""创建球员朝向箭头(仅三角形尖尖)"""
	var arrow := Polygon2D.new()
	arrow.color = Color.CYAN
	arrow.antialiased = true
	return arrow


func _update_player_arrow(arrow: Polygon2D, player_pos: Vector2, direction: Vector2, player: CharacterBody2D = null) -> void:
	"""更新球员朝向箭头(仅三角形尖尖)+ 按队伍/控制状态区分颜色"""
	if not arrow or not is_instance_valid(arrow):
		return

	var distance: float = 35.0
	var start_pos := player_pos + direction * 10.0
	var tip_pos := start_pos + direction * distance

	const arrow_width: float = 12.0
	var perp := Vector2(-direction.y, direction.x)

	var points: PackedVector2Array = [
		tip_pos,
		start_pos + perp * arrow_width * 0.5,
		start_pos - perp * arrow_width * 0.5
	]

	arrow.polygon = points

	# 颜色区分:玩家青色 / 队友浅蓝半透明 / 对手浅红半透明
	if player and player.is_player_controlled:
		arrow.color = Color.CYAN
	elif player and player.team == "a":
		arrow.color = Color(0.5, 0.8, 1.0, 0.7)  # 浅蓝半透明
	else:
		arrow.color = Color(1.0, 0.5, 0.5, 0.5)  # 浅红半透明

	arrow.antialiased = true
	arrow.z_index = 50
	arrow.global_position = Vector2.ZERO


func _update_aim_arrow(end_pos: Vector2, direction: Vector2) -> void:
	"""更新瞄准线末端箭头"""
	if not aim_arrow or not is_instance_valid(aim_arrow):
		aim_arrow = Polygon2D.new()
		add_child(aim_arrow)
		aim_arrow.z_index = 99
		aim_arrow.visible = false

	aim_arrow.visible = true

	# 创建箭头形状(三角形)
	var arrow_length: float = 20.0
	var arrow_width: float = 15.0

	var perp := Vector2(-direction.y, direction.x)  # 垂直向量

	var tip := end_pos + direction * arrow_length
	var left := end_pos + perp * arrow_width * 0.5
	var right := end_pos - perp * arrow_width * 0.5

	var points: PackedVector2Array = [left, tip, right]
	aim_arrow.polygon = points
	aim_arrow.color = Color(1, 1, 0, 0.8)  # 黄色
	aim_arrow.antialiased = true


func _create_circle_points(center: Vector2, radius: float, segments: int) -> PackedVector2Array:
	"""创建圆的点集"""
	var points: PackedVector2Array = []
	for i in range(segments + 1):
		var angle: float = float(i) * PI * 2.0 / float(segments)
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return points


# ===== AI和备战界面 =====

func _setup_ai_manager() -> void:
	"""设置AI管理器"""
	# 工单01 S5：AI 只在 host 跑（guest 副本由快照钉位渲染，本地 AI 会抢占副本球员位置——E9b 根因）
	if NetManager.active and NetManager.session != null and not NetManager.session.is_host:
		print("[Net] guest 副本：跳过本地 AI 注册（快照驱动渲染）")
		return
	var ai_script := load("res://scripts/battle/ai_manager.gd")
	ai_mgr = Node.new()
	ai_mgr.name = "AIManager"
	ai_mgr.set_script(ai_script)
	add_child(ai_mgr)
	ai_mgr.initialize(self, input_mgr)

	if dev_prep_mode:
		return

	# 队A:3个角色分工(前锋/后卫/支援)+ balanced
	var team_a_roles := ["attacker", "defender", "supporter"]
	for i in range(team_a_players.size()):
		var profile: AIProfile = AIProfile.get_role_preset(team_a_roles[i])
		AIProfile.apply_team_strategy(profile, "balanced")
		AIProfile.apply_difficulty(profile, "normal")
		AIProfile.apply_sandbox_override(profile)  # 22-A 沙盒钩子（文件缺省=零效果）
		ai_mgr.register_player(team_a_players[i], "a", i, profile)

	# 队B:随机角色(保证不重复)+ 随机策略 + 随机弱点
	var roles := ["attacker", "defender", "supporter"]
	roles.shuffle()
	var strategies := ["offensive", "defensive", "balanced"]
	var team_b_strategy: String = strategies[randi() % strategies.size()]

	for i in range(team_b_players.size()):
		var profile: AIProfile = AIProfile.get_role_preset(roles[i])
		AIProfile.apply_team_strategy(profile, team_b_strategy)
		# 随机弱点(30%无弱点)
		if randf() < 0.7:
			var weaknesses := ["slow_reaction", "ball_focused", "over_chase", "predictable_target"]
			var w: String = weaknesses[randi() % weaknesses.size()]
			AIProfile.apply_weakness(profile, w)
		AIProfile.apply_difficulty(profile, "normal")
		AIProfile.apply_sandbox_override(profile)  # 22-A 沙盒钩子（文件缺省=零效果）
		ai_mgr.register_player(team_b_players[i], "b", i, profile)

	print("[Match] AI管理器初始化完成 队B策略=%s" % team_b_strategy)


func _setup_comm_system() -> void:
	"""创建通信系统并连接信号"""
	var comm_script := load("res://scripts/battle/ai_communication.gd")
	comm_system = Node.new()
	comm_system.name = "AICommunication"
	comm_system.set_script(comm_script)
	add_child(comm_system)

	comm_system.set_ai_manager(ai_mgr)
	comm_system.set_ball(ball_node)

	# 连接消息信号
	comm_system.message_sent.connect(_on_comm_message_sent)

	# 连接玩家快捷指令(已在 _setup_input_manager 中连接,无需重复)

	# 连接HUD的通信系统
	if ui_layer:
		var hud = ui_layer.get_node_or_null("HUD")
		if hud and hud.has_method("set_comm_system"):
			hud.set_comm_system(comm_system)

	print("[Match] 通信系统初始化完成")


func _setup_preparation_ui() -> void:
	"""设置备战界面"""
	if dev_prep_mode:
		var prep_script := load("res://scripts/dev_tools/dev_test_preparation.gd")
		preparation_ui = Control.new()
		preparation_ui.name = "DevTestPreparationUI"
		preparation_ui.set_script(prep_script)

		if ui_layer:
			ui_layer.add_child(preparation_ui)
		else:
			add_child(preparation_ui)

		preparation_ui.match_started.connect(_on_dev_prep_match_started)
		preparation_ui.back_to_menu_requested.connect(_on_back_to_menu)
	else:
		var prep_script := load("res://scripts/ui/preparation_ui.gd")
		preparation_ui = Control.new()
		preparation_ui.name = "PreparationUI"
		preparation_ui.set_script(prep_script)

		if ui_layer:
			ui_layer.add_child(preparation_ui)
		else:
			add_child(preparation_ui)

		# 加载数据
		preparation_ui.load_battle_data(team_a_players)

		# 连接AI管理器
		if ai_mgr:
			preparation_ui.set_ai_manager(ai_mgr)

		# 连接信号
		preparation_ui.strategy_changed.connect(_on_strategy_changed)
		preparation_ui.player_substituted.connect(_on_player_substituted)
		preparation_ui.spirit_changed.connect(_on_spirit_changed)
		preparation_ui.match_started_from_prep.connect(_on_prep_match_started)
		preparation_ui.back_to_menu_requested.connect(_on_back_to_menu)

	# 隐藏比赛场地(只显示备战窗口)
	if field_zone:
		field_zone.visible = false
	if ball_node:
		ball_node.visible = false
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			player.visible = false
	# 隐藏比赛HUD（备战中不应显示计时/比分/返回按钮，3D 亮背景下尤其冲突）
	var prep_hud = ui_layer.get_node_or_null("HUD")
	if prep_hud:
		prep_hud.visible = false

	# 显示备战界面时暂停比赛处理
	set_process(false)


## 场地物理管理器
func _setup_field_physics_manager() -> void:
	"""创建场地物理管理器
	
	管理场地的全局物理属性：
	- 摩擦系数 μ（影响球员击退距离）
	- 弹性系数 e（影响球碰撞反弹）
	"""
	var physics_script := load("res://scripts/battle/field_physics_manager.gd")
	field_physics = Node.new()
	field_physics.name = "FieldPhysicsManager"
	field_physics.set_script(physics_script)
	add_child(field_physics)
	if ball_node:
		field_physics.ball_ref = ball_node  # 波7 #6a：摩擦地形区按球位置分区查询
	
	# 连接信号（可选，用于调试/通知）
	if field_physics.has_signal("friction_changed"):
		field_physics.friction_changed.connect(_on_friction_changed)
	if field_physics.has_signal("bounciness_changed"):
		field_physics.bounciness_changed.connect(_on_bounciness_changed)
	
	print("[BattleManager] 场地物理管理器已创建: 默认 μ=1.0, e=0.0")


func _on_friction_changed(new_friction: float, source: String) -> void:
	"""摩擦系数改变回调"""
	print("[BattleManager] 场地摩擦改变: μ=%.2f (来源: %s)" % [new_friction, source])


func _on_bounciness_changed(new_bounciness: float, source: String) -> void:
	"""弹性系数改变回调"""
	print("[BattleManager] 场地弹性改变: e=%.2f (来源: %s)" % [new_bounciness, source])


func _setup_summon_manager() -> void:
	"""23-F1：召唤物系统管理器（组 summon_managers；类型表驱动，缺表 fail-closed）"""
	var sm_script := load("res://scripts/systems/summon/summon_manager.gd")
	var sm := Node.new()
	sm.name = "SummonManager"
	sm.set_script(sm_script)
	add_child(sm)


func _setup_item_granter() -> void:
	"""23-F3：道具兑换口（组 battle_item_granters；比赛内临时账本）"""
	var ig_script := load("res://scripts/battle/battle_item_granter.gd")
	var ig := Node.new()
	ig.name = "BattleItemGranter"
	ig.set_script(ig_script)
	add_child(ig)


func _setup_obstacle_manager() -> void:
	"""创建障碍物管理器"""
	var obs_script := load("res://scripts/battle/obstacle_manager.gd")
	obstacle_manager = Node.new()
	obstacle_manager.name = "ObstacleManager"
	obstacle_manager.set_script(obs_script)
	add_child(obstacle_manager)
	if ball_node:
		obstacle_manager.ball_ref = ball_node  # 波7 #6b：削能墙感应用
	print("[BattleManager] 障碍物管理器已创建")


## 场地区域管理器
func _setup_field_zone_manager() -> void:
	"""创建场地区域管理器（加速/减速/危险/安全/治疗区）"""
	var zm_script := load("res://scripts/battle/field_zone_manager.gd")
	field_zone_manager = Node.new()
	field_zone_manager.name = "FieldZoneManager"
	field_zone_manager.set_script(zm_script)
	add_child(field_zone_manager)
	# 波5 #12：注入球引用 + 穿越信号连线（manager 聚合转发 → ball 消费，皮影原则）
	if ball_node:
		field_zone_manager.ball_ref = ball_node
		if field_zone_manager.has_signal("zone_ball_passed") and ball_node.has_method("_on_zone_ball_passed"):
			field_zone_manager.zone_ball_passed.connect(ball_node._on_zone_ball_passed)
	print("[BattleManager] 场地区域管理器已创建")


## 幻象管理器
func _setup_illusion_manager() -> void:
	"""创建幻象管理器（虚假目标/路径）"""
	var im_script := load("res://scripts/battle/illusion_manager.gd")
	illusion_manager = Node.new()
	illusion_manager.name = "IllusionManager"
	illusion_manager.set_script(im_script)
	add_child(illusion_manager)
	print("[BattleManager] 幻象管理器已创建")


func _setup_spirit_system() -> void:
	"""创建元灵技能系统管理器并连接链路"""
	var ss_script := load("res://scripts/systems/spirit_system/spirit_system_manager.gd")
	spirit_system = Node.new()
	spirit_system.name = "SpiritSystemManager"
	spirit_system.set_script(ss_script)
	add_child(spirit_system)

	# 等待下一帧确保子节点初始化完成
	# 延迟初始化，确保子节点 _ready 完成
	call_deferred("_deferred_init_spirit_system")

	print("[BattleManager] 元灵技能系统已创建")


func _deferred_init_spirit_system() -> void:
	"""延迟初始化：确保 SpiritSystemManager 子节点 _ready 完成"""
	if not spirit_system or not is_instance_valid(spirit_system):
		return

	var all_players: Array[Node] = []
	for p in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			all_players.append(p)
	spirit_system.initialize(self, all_players, ball_node)

	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			var skill_ids: Array[String] = player.get_equipped_skills()
			var pid: int = player.get_instance_id()
			spirit_system.set_player_skills(pid, skill_ids)
			# 2026-09-17 单表化：球员CD判定/显示统一走 trigger 权威表
			player.spirit_trigger = spirit_system.skill_trigger
			# 2026-09-20 P1-1：球节点引用（球技能光环 player→ball 通知路径）
			player.ball_ref = ball_node

			# 2026-06-19：每个球员绑定自身实例作为施法者（避免误用 controlled_player）
			if not player.skill_used.is_connected(_on_player_skill_used):
				player.skill_used.connect(_on_player_skill_used.bind(player))

	# 2026-06-19：创建技能视觉轮廓管理器
	var svm_script := load("res://scripts/systems/spirit_system/skill_visual_manager.gd")
	skill_visual_manager = Node.new()
	skill_visual_manager.name = "SkillVisualManager"
	skill_visual_manager.set_script(svm_script)
	add_child(skill_visual_manager)
	var all_players_arr: Array = []
	for p in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			all_players_arr.append(p)
	skill_visual_manager.setup(self, ball_node, all_players_arr)

	# 连接 SpiritSystemManager 的效果结束信号 → 清除球员/场地轮廓
	if spirit_system and spirit_system.has_signal("effect_finished"):
		if not spirit_system.effect_finished.is_connected(_on_skill_effect_finished):
			spirit_system.effect_finished.connect(_on_skill_effect_finished)

	if ai_mgr and ai_mgr.has_method("refresh_spirit_ai_skills"):
		ai_mgr.refresh_spirit_ai_skills()

	print("[BattleManager] 元灵技能系统初始化完成")


## 2026-06-19：技能效果结束 → 通知视觉管理器清除对应轮廓
func _on_skill_effect_finished(_tag_id: String, effect_data: Dictionary) -> void:
	if not skill_visual_manager:
		return
	# effect_finished 的 effect 字典结构：{tag_id, params, duration, remaining, ...}
	# caster_id 在 params._caster_id 里（由 spirit_skill_trigger 注入）
	var params: Dictionary = effect_data.get("params", {})
	var caster_id: int = int(params.get("_caster_id", -1))
	if caster_id >= 0 and skill_visual_manager.has_method("on_effect_finished"):
		skill_visual_manager.on_effect_finished(caster_id)


func _on_player_skill_used(skill_id: String, skill_data: Dictionary, caster: CharacterBody2D) -> void:
	"""球员使用技能 → 转发到 SpiritSystemManager + 触发视觉轮廓
	2026-06-19：caster 由信号 bind 注入，是该技能的实际释放者（玩家或AI）"""
	if not caster or not is_instance_valid(caster):
		print("[诊断技能] caster 无效，跳过")
		return
	var player_id: int = caster.get_instance_id()
	if spirit_system and spirit_system.has_method("use_skill"):
		spirit_system.use_skill(player_id, skill_id)
	# 2026-06-19：触发技能视觉轮廓（按技能包含的标签 target_type 分发）
	# 2026-06-20 诊断：定位轮廓不显示的断点
	var tag_ids: Array = skill_data.get("tags", [])
	print("[诊断技能] _on_player_skill_used skill=%s caster=%s tags=%d svm=%s" % [skill_id, caster.char_data.get("name","?"), tag_ids.size(), is_instance_valid(skill_visual_manager)])
	if skill_visual_manager and skill_visual_manager.has_method("on_skill_triggered"):
		skill_visual_manager.on_skill_triggered(skill_id, caster, tag_ids)
	else:
		print("[诊断技能] ✗ skill_visual_manager 未就绪或无 on_skill_triggered 方法")


func _show_preparation_ui() -> void:
	"""显示备战界面，隐藏比赛场地"""
	# 隐藏比赛场地(只显示备战窗口)
	if field_zone:
		field_zone.visible = false
	if ball_node:
		ball_node.visible = false
	for p: CharacterBody2D in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			p.visible = false
	if penalty_walls:
		penalty_walls.visible = false
	# 隐藏瞄准线等视觉元素
	if aim_line:
		aim_line.visible = false
	if mouse_cursor:
		mouse_cursor.visible = false
	if aim_arrow and is_instance_valid(aim_arrow):
		aim_arrow.visible = false
	if cursor_ring and is_instance_valid(cursor_ring):
		cursor_ring.visible = false

	# 隐藏比赛HUD（备战期间不显示）
	var hud_node = ui_layer.get_node_or_null("HUD") if ui_layer else null
	if hud_node:
		hud_node.visible = false

	# 显示备战界面
	preparation_ui.visible = true

	# 暂停比赛（单机语义：暂停等玩家处置；联机=D7/D11 出局不干扰比赛进行，流放转外场照走）
	if not NetManager.active:
		GameManager.pause_match()

	# 锁定输入
	match_started = false
	if input_mgr:
		input_mgr.match_started = false

	print("[Match] 备战界面初始化完成")


func _on_strategy_changed(player_strategy: int, team_strategy: int) -> void:
	"""策略变更 - profile更新已由 preparation_ui._rebuild_team_a_profiles 处理"""
	print("[Match] 策略变更信号接收: 个人=%d, 团队=%d (profile已由备战面板更新)" % [player_strategy, team_strategy])


func _on_player_substituted(index: int, new_char_id: String) -> void:
	"""球员替补（2026-09-10 实现）：重初始化该位置球员 + B队自动补全不重复角色
	重初始化走 player.initialize（重载 char_data/属性 + _setup_visuals 幂等重建），
	节点/碰撞/信号引用不变；3D 代理由 bridge 检测 character_id 变化自动重建。"""
	print("[Match] 球员%d替补请求 → %s" % [index, new_char_id])
	if new_char_id == "" or index < 0 or index >= team_a_players.size():
		return
	var player: CharacterBody2D = team_a_players[index]
	if player == null or not is_instance_valid(player):
		return
	# 注：UI 侧已做同 id 早退，这里不早退——即使 A 队已由 UI 切换，B 队补全也必须执行
	if str(player.character_id) != new_char_id:
		# 清旧角色元灵技能残留，再按新角色重初始化
		if player.has_method("unequip_spirit"):
			player.unequip_spirit()
		player.initialize(new_char_id, "a", index == 0)
	# B队自动补全：角色池中排除 A队当前选择，替换与 A队重复的 B队角色
	_autofill_team_b()
	print("[Match] 球员%d替补为 %s 完成（B队已自动补全）" % [index, new_char_id])


func _autofill_team_b() -> void:
	"""B队（AI）从角色系统已有角色自动补全，保证与 A队不重复"""
	var taken: Array = []
	for p in team_a_players:
		if p and is_instance_valid(p):
			taken.append(str(p.character_id))
	for i in range(team_b_players.size()):
		var bp: CharacterBody2D = team_b_players[i]
		if bp == null or not is_instance_valid(bp):
			continue
		var cur := str(bp.character_id)
		if not taken.has(cur):
			continue
		# 该角色与 A队重复 → 从角色池选一个全场未用的
		var pick := ""
		for c in DataManager.characters:
			var cid := str(c.get("id", ""))
			if cid == "":
				continue
			var used := false
			for p2 in team_a_players + team_b_players:
				if p2 and is_instance_valid(p2) and str(p2.character_id) == cid:
					used = true
					break
			if not used:
				pick = cid
				break
		if pick == "":
			continue  # 角色池耗尽，保留原角色
		if bp.has_method("unequip_spirit"):
			bp.unequip_spirit()
		bp.initialize(pick, "b", false)
		print("[Match] B队%d 自动补全为 %s" % [i + 1, pick])


func _on_spirit_changed(index: int, spirit_id: String) -> void:
	"""元灵切换 → 更新 spirit_system 技能注册"""
	print("[Match] 位置%d切换元灵为 %s" % [index, spirit_id])

	if index < 0 or index >= team_a_players.size():
		return
	var player: CharacterBody2D = team_a_players[index]
	if not player or not is_instance_valid(player):
		return

	# 更新 spirit_system 中该球员的技能注册
	if spirit_system and spirit_system.has_method("set_player_skills"):
		var pid: int = player.get_instance_id()
		var skill_ids: Array[String] = player.get_equipped_skills()
		spirit_system.set_player_skills(pid, skill_ids)
		# 2026-09-17 单表化：保持 CD 权威表引用最新
		player.spirit_trigger = spirit_system.skill_trigger
		print("[BattleManager] 元灵切换后更新技能: %s" % str(skill_ids))

	# 35/36：正式路径补白球补充器注册（此前只在 LoadoutLoader/36 平台注册→正式比赛按技无球可指挥）
	var sm_spirit := get_tree().get_first_node_in_group("summon_managers") if is_inside_tree() else null
	if sm_spirit != null and sm_spirit.has_method("ensure_ball_spawner_for_player"):
		sm_spirit.ensure_ball_spawner_for_player(player)

	# 同步刷新 HUD 技能栏
	var hud = ui_layer.get_node_or_null("HUD")
	if hud and hud.has_method("_update_player_skill_icons"):
		hud._update_player_skill_icons(index)

	# 同步刷新技能状态机（备战时选/卸元灵后，重新读取最新 equipped_skills）
	if input_mgr and input_mgr.has_method("refresh_controlled_skills"):
		input_mgr.refresh_controlled_skills()


var _pre_match_equipment: Dictionary = {}

## Gate A 幂等闸：首次开场 start_match 只执行一次（中场恢复走 _is_half_time_prep 分支，不受影响）
var _match_first_start_done: bool = false


func _on_prep_match_started() -> void:
	"""备战界面点击开始比赛后:恢复场地、开始比赛、发球、解锁输入"""
	print("[Match] 备战完成,开始比赛!")
	# 工单01 S5：联机 host 对局→战斗桥（快照 20Hz 出向+结算转发）
	if NetManager.active and NetManager.session != null and NetManager.session.is_host:
		_net_bridge = NetBattleBridge.new()
		_net_bridge.attach(self, NetManager.session)
		_net_bridge.bind_commands()
		_is_net_match = true
		print("[Net] 战斗桥已挂接（host 权威出向+远端指令驱动）")

	# ★ 2026-11-01：联机开赛即按选角结果装元灵/技能（原代码只有 sim 才装 → 联机零技能、发不了球）
	if _is_net_match or (NetManager.active and NetManager.session != null):
		_net_equip_spirits_from_picks()
		# guest 侧副本球员也要有技能（仅供 HUD 显示图标；实际释放仍由 host 权威执行）
		if NetManager.session != null and not NetManager.session.is_host:
			_net_equip_spirits_from_picks()

	# 重新计算所有球员的属性加成（确保备战界面换的装备/吃的食物生效）
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player) and player.has_method("refresh_bonuses"):
			player.refresh_bonuses()
	# 刷新AI速度profile（player.speed变了，AI的速度系数也要更新）
	if ai_mgr and ai_mgr.has_method("refresh_all_speeds"):
		ai_mgr.refresh_all_speeds()

	# 显示比赛场地
	if field_zone:
		field_zone.visible = true
	if ball_node:
		ball_node.visible = true
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			player.visible = true
	if penalty_walls:
		penalty_walls.visible = true

	# 隐藏备战界面
	preparation_ui.visible = false

	# 恢复备战面板标题和按钮文本
	if preparation_ui.has_method("set_half_time_mode"):
		preparation_ui.set_half_time_mode(false)

	# 显示比赛HUD
	var hud_node = ui_layer.get_node_or_null("HUD") if ui_layer else null
	if hud_node:
		hud_node.visible = true

	# 解锁
	match_started = true
	if input_mgr:
		input_mgr.match_started = true
		if input_mgr.has_method("refresh_controlled_skills"):
			input_mgr.refresh_controlled_skills()

	# E5 队伍天赋：event 型订阅 + manual 型技能注入主控
	if has_node("/root/TalentSystem"):
		var talent = get_node("/root/TalentSystem")
		talent.setup_battle()
		var ctrl_player: CharacterBody2D = input_mgr.controlled_player if input_mgr else null
		var skills_before: Array = ctrl_player.get_equipped_skills() if ctrl_player else []
		talent.apply_manual_skills(ctrl_player)
		# 2026-09-17：manual 解锁技能增量同步进 trigger 名册（修名册缺失导致技能被拒）
		if ctrl_player and spirit_system:
			for sid in ctrl_player.get_equipped_skills():
				if not sid in skills_before:
					spirit_system.skill_trigger.add_player_skill(ctrl_player.get_instance_id(), sid)

	if _is_half_time_prep:
		# ===== 中场休息后恢复下半场 =====
		_is_half_time_prep = false
		# 切换到下半场阶段，设置下半场时间，恢复倒计时
		GameManager._set_phase(GameManager.MatchPhase.SECOND_HALF)
		GameManager.match_time = GameManager.get_second_half_duration()
		GameManager.is_paused = false
		GameManager.match_resumed.emit()
		print("[Match] 中场休息结束，下半场恢复")
	else:
		# ===== 开场备战后正式开始比赛 =====
		# 记录赛前装备耐久状态（用于结算显示损耗）
		_pre_match_equipment = {}
		if PlayerSaveManager and PlayerSaveManager.has_method("get_all_equipped"):
			_pre_match_equipment = PlayerSaveManager.get_all_equipped()

		# 正式开始比赛
		# ★ 2026-10-31 修（Gate A：start_match 被调两次 → 上半场时间重算/首球重发/比分清零）：
		#   单机正常路径下本人只会走一次；但_ready 的联机自动开赛 + 后续真人/逻辑重复调用时
		#   会二次执行。start_match() 内部会把比分归零并重置半场时间——调用两次＝开球重发。
		#   修：首次开场加幂等闸；中场恢复走 else 分支（_is_half_time_prep），不受影响。
		if _match_first_start_done:
			print("[Match] 开场已执行过，跳过重复 start_match（Gate A 幂等）")
		else:
			_match_first_start_done = true
			GameManager.start_match()

		# === P1方案A：自动模拟模式下创建指标采集器 + 加速 ===
		if auto_simulate:
			match_stats = MatchStats.new()
			add_child(match_stats)
			match_stats.start_recording(ball_node)
			if ai_mgr:
				ai_mgr.match_stats = match_stats
			Engine.time_scale = sim_time_scale

		# === 个人数据采集器 ===
		var mps_script := load("res://scripts/battle/match_player_stats.gd")
		player_stats = Node.new()
		player_stats.set_script(mps_script)
		player_stats.name = "MatchPlayerStats"
		add_child(player_stats)
		player_stats.start_recording()
		for p in team_a_players + team_b_players:
			if p and is_instance_valid(p):
				player_stats.register_player(p)
		match_duration = 0.0

	# 35/36：正式路径开局兜底（幂等）——按已装元灵技能注册白球补充器
	var sm_start := get_tree().get_first_node_in_group("summon_managers")
	if sm_start != null and sm_start.has_method("ensure_ball_spawner_for_player"):
		for p_start in team_a_players + team_b_players:
			if p_start != null and is_instance_valid(p_start):
				sm_start.ensure_ball_spawner_for_player(p_start)

	# 发球:球给随机一方
	_assign_initial_ball()


func _on_dev_prep_match_started(team_a_data: Array[Dictionary], team_b_data: Array[Dictionary], control_index: int, control_team: String) -> void:
	"""开发者测试备战模式：根据选择的数据创建球员并开始比赛"""
	print("[Match] 开发者测试模式开始比赛")

	# dev 模式球员此时才创建 → 事件总线补接线（内部防重复）
	var dev_bus := get_tree().get_first_node_in_group("battle_event_bus")
	if dev_bus:
		dev_bus.wire_sources(ball_node, team_a_players + team_b_players)

	var team_a_positions := [
		Vector2(-260, -130),
		Vector2(-320, 0),
		Vector2(-260, 130)
	]
	var team_b_positions := [
		Vector2(260, -130),
		Vector2(320, 0),
		Vector2(260, 130)
	]

	for i in range(3):
		var data = team_a_data[i]
		if data["char_id"] != "":
			var is_controlled = control_team == "a" and i == control_index
			var player := _create_player(data["char_id"], "a", is_controlled, team_a_positions[i])
			team_a_players.append(player)
			_apply_player_data(player, data)

	for i in range(3):
		var data = team_b_data[i]
		if data["char_id"] != "":
			var is_controlled = control_team == "b" and i == control_index
			var player := _create_player(data["char_id"], "b", is_controlled, team_b_positions[i])
			team_b_players.append(player)
			_apply_player_data(player, data)

	input_mgr.all_team_players = team_a_players if control_team == "a" else team_b_players
	if input_mgr.all_team_players.size() > 0:
		input_mgr.set_controlled_player(input_mgr.all_team_players[control_index])

	GameManager.team_a = team_a_players
	GameManager.team_b = team_b_players

	# 为开发者模式初始化 AI 管理器
	_setup_ai_for_dev_prep()

	# 为开发者模式初始化元灵系统
	_setup_spirit_for_dev_prep()

	var hud_node = ui_layer.get_node_or_null("HUD") if ui_layer else null
	if hud_node and hud_node.has_method("setup_players"):
		hud_node.setup_players(team_a_players, team_b_players)

	# 显示比赛场地
	if field_zone:
		field_zone.visible = true
	if ball_node:
		ball_node.visible = true
	for p: CharacterBody2D in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			p.visible = true
	if penalty_walls:
		penalty_walls.visible = true
	if aim_line:
		aim_line.visible = true
	if mouse_cursor:
		mouse_cursor.visible = true
	if aim_arrow and is_instance_valid(aim_arrow):
		aim_arrow.visible = true
	if cursor_ring and is_instance_valid(cursor_ring):
		cursor_ring.visible = true

	# 显示比赛HUD
	if hud_node:
		hud_node.visible = true

	# 隐藏备战界面
	preparation_ui.visible = false

	match_started = true
	if input_mgr:
		input_mgr.match_started = true

	_pre_match_equipment = {}
	if PlayerSaveManager and PlayerSaveManager.has_method("get_all_equipped"):
		_pre_match_equipment = PlayerSaveManager.get_all_equipped()

	GameManager.start_match()

	var mps_script := load("res://scripts/battle/match_player_stats.gd")
	player_stats = Node.new()
	player_stats.set_script(mps_script)
	player_stats.name = "MatchPlayerStats"
	add_child(player_stats)
	player_stats.start_recording()
	for p in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			player_stats.register_player(p)

	_assign_initial_ball()


func _setup_ai_for_dev_prep() -> void:
	"""开发者模式下初始化 AI 管理器"""
	if not ai_mgr:
		return

	var team_a_roles := ["attacker", "defender", "supporter"]
	for i in range(team_a_players.size()):
		var profile: AIProfile = AIProfile.get_role_preset(team_a_roles[i])
		AIProfile.apply_team_strategy(profile, "balanced")
		AIProfile.apply_difficulty(profile, "normal")
		AIProfile.apply_sandbox_override(profile)  # 22-A 沙盒钩子（文件缺省=零效果）
		ai_mgr.register_player(team_a_players[i], "a", i, profile)

	var roles := ["attacker", "defender", "supporter"]
	roles.shuffle()
	var strategies := ["offensive", "defensive", "balanced"]
	var team_b_strategy: String = strategies[randi() % strategies.size()]

	for i in range(team_b_players.size()):
		var profile: AIProfile = AIProfile.get_role_preset(roles[i])
		AIProfile.apply_team_strategy(profile, team_b_strategy)
		if randf() < 0.7:
			var weaknesses := ["slow_reaction", "ball_focused", "over_chase", "predictable_target"]
			var w: String = weaknesses[randi() % weaknesses.size()]
			AIProfile.apply_weakness(profile, w)
		AIProfile.apply_difficulty(profile, "normal")
		AIProfile.apply_sandbox_override(profile)  # 22-A 沙盒钩子（文件缺省=零效果）
		ai_mgr.register_player(team_b_players[i], "b", i, profile)

	print("[Match] 开发者模式 AI 管理器初始化完成")


func _setup_spirit_for_dev_prep() -> void:
	"""开发者模式下初始化元灵系统"""
	if not spirit_system:
		return

	var all_players: Array[Node] = []
	for p in team_a_players + team_b_players:
		if p and is_instance_valid(p):
			all_players.append(p)
	spirit_system.initialize(self, all_players, ball_node)

	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player):
			var skill_ids: Array[String] = player.get_equipped_skills()
			var pid: int = player.get_instance_id()
			spirit_system.set_player_skills(pid, skill_ids)
			# 2026-09-20 P1-1：球节点引用（dev 路径同注入；ball 为空时 player 侧回退组查询）
			player.ball_ref = ball_node

			if not player.skill_used.is_connected(_on_player_skill_used):
				player.skill_used.connect(_on_player_skill_used.bind(player))

	# 技能视觉管理器
	if skill_visual_manager and skill_visual_manager.has_method("setup"):
		var all_players_arr: Array = []
		for p in team_a_players + team_b_players:
			if p and is_instance_valid(p):
				all_players_arr.append(p)
		skill_visual_manager.setup(self, ball_node, all_players_arr)

	print("[Match] 开发者模式元灵系统初始化完成")


func _apply_player_data(player: CharacterBody2D, data: Dictionary) -> void:
	"""为球员应用元灵、装备、食物数据（开发者模式，不修改存档）"""
	var char_id = player.char_data.get("id", "")

	if data["spirit_id"] != "":
		var spirit_data = DataManager.get_spirit_by_id(data["spirit_id"])
		if not spirit_data.is_empty():
			player.equip_spirit(spirit_data)

	for slot in ["glove", "jersey", "shoes"]:
		var item_id = data["equipment"].get(slot, "")
		if item_id != "":
			var item_def = InventoryManager.get_item_def(item_id)
			if not item_def.is_empty():
				var stats = item_def.get("stats", {})
				for stat_key in stats:
					var bonus_val = int(stats[stat_key])
					if bonus_val != 0:
						var buff_id = "dev_equip_%s_%s" % [slot, stat_key]
						player.add_buff(buff_id, stat_key, 1.0, float(bonus_val), 0.0, "dev_test")

	if data["food"] != "" and NutritionManager:
		var food_data = NutritionManager.get_food(data["food"])
		if not food_data.is_empty():
			var effect = food_data.get("effect", {})
			if effect.has("stat") and effect.has("value"):
				var stat_key = effect["stat"]
				var bonus_val = int(effect["value"])
				if bonus_val != 0:
					player.add_buff("dev_food_%s" % stat_key, stat_key, 1.0, float(bonus_val), 0.0, "dev_test")

	player.refresh_bonuses()


func _on_back_to_menu() -> void:
	"""备战界面点击返回主菜单：切回主菜单场景"""
	print("[Match] 返回主菜单")
	# 重置比赛状态
	GameManager.match_phase = GameManager.MatchPhase.PREP
	GameManager.score_team_a = 0
	GameManager.score_team_b = 0
	GameManager.match_time = 0.0
	GameManager.is_paused = false
	# 切回主菜单
	get_tree().change_scene_to_file("res://scenes/main/main_menu.tscn")


## 自动模拟模式：比赛结束回调→停止采集+输出报告+退出
func _on_sim_match_ended(score_a: int, score_b: int, _result: String) -> void:
	# 工单01 S5：联机 host 对局结束 → 会话结算广播（guest 收 RESULT）
	if _net_bridge != null and NetManager.active and NetManager.session != null:
		var winner := "A" if score_a > score_b else ("B" if score_b > score_a else "draw")
		NetManager.session.end_match({"score": {"A": score_a, "B": score_b}, "winner": winner, "reason": "normal"})
	Engine.time_scale = 1.0  # 恢复正常速度
	if match_stats:
		match_stats.stop_recording()
		match_stats.set_final_score(score_a, score_b)
		match_stats.print_report()
	# E6-1：事件账本落盘
	_dump_event_log(score_a, score_b)
	print("[Sim] 比赛结束，退出")
	# 工单01 S5：联机 host 对局=延迟退（给 RESULT/终局帧留网络缓冲冲刷窗；单机 sim 保持立即退不变）
	if NetManager.active and NetManager.session != null:
		await get_tree().create_timer(1.2).timeout
	get_tree().quit()


func _dump_event_log(score_a: int, score_b: int) -> void:
	var bus = get_tree().get_first_node_in_group("battle_event_bus")
	if bus == null or not bus.log_enabled:
		return
	var seed_id := 0
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--seed="):
			seed_id = int(arg.substr(7))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://sim_results"))
	var out := {
		"seed": seed_id,
		"score": "%d-%d" % [score_a, score_b],
		"duration": match_duration,
		"category_stats": bus.category_stats(),
		"events": bus.dump_log(),
	}
	var path := "res://sim_results/eventlog_seed%d.json" % seed_id
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(out, "	"))
		f.close()
		print("[E6] 📜 事件账本: %s（%d 条事件）" % [path, out["events"].size()])


func _auto_equip_spirits_for_sim() -> void:
	var spirits = DataManager.spirits
	if spirits.size() == 0:
		return
	var spirit_index = 0
	for player: CharacterBody2D in team_a_players + team_b_players:
		if player and is_instance_valid(player) and player.has_method("equip_spirit"):
			var spirit_data = spirits[spirit_index % spirits.size()]
			player.equip_spirit(spirit_data)
			spirit_index += 1
	print("[Sim] 自动装备元灵完成")


## ★ 2026-11-01 修（主人实机：联机里技能根本没导入、发球都发不了）：
##   原代码只有 auto_simulate（跑测试）才装元灵，联机对局 auto_simulate=false → 一个技能都没有。
##   联机装技能的**原始链路**照抄备战面板（preparation_ui.gd:1660 `player.equip_spirit(spirit_data)`）：
##   区别只在于数据来源——优先用**选角阶段锁定的 spirit_id**（这才是玩家的选择），
##   选角缺失（超时/AI 补选异常）才按顺序兜底，与 sim 同款。
func _net_equip_spirits_from_picks() -> void:
	var equipped := 0
	for roster_key in ["roster_a", "roster_b"]:
		var roster: Array = _match_config.get(roster_key, [])
		var players: Array = team_a_players if roster_key == "roster_a" else team_b_players
		for i in mini(roster.size(), players.size()):
			var pl: CharacterBody2D = players[i]
			if pl == null or not is_instance_valid(pl) or not pl.has_method("equip_spirit"):
				continue
			var sid := str((roster[i] as Dictionary).get("spirit_id", ""))
			var sd: Dictionary = DataManager.get_spirit_by_id(sid) if sid != "" else {}
			if sd.is_empty():
				# 选角缺失兜底：按序号取一个正式元灵（不重复）
				var spirits = DataManager.spirits
				if spirits.is_empty():
					continue
				sd = spirits[equipped % spirits.size()]
			pl.equip_spirit(sd)
			_sync_player_skill_tables(pl)   # 工单01：equip_spirit 只填 equipped_skills——键表/上场表必须同步（单机备战链刷新，联机链缺=『没有该位置技能』）
			equipped += 1
	# 无 roster（walk-in 或 AI 补位）的球员也必须有技能，否则同样是"打不了"
	if equipped < (team_a_players.size() + team_b_players.size()):
		var spirits = DataManager.spirits
		if not spirits.is_empty():
			var k := 0
			for pl2: CharacterBody2D in team_a_players + team_b_players:
				if pl2 == null or not is_instance_valid(pl2):
					continue
				if pl2.has_method("get_equipped_skills") and pl2.get_equipped_skills().is_empty():
					pl2.equip_spirit(spirits[k % spirits.size()])
					_sync_player_skill_tables(pl2)
					k += 1
					equipped += 1
	print("[Net] 联机技能导入完成：%d 名球员已装备元灵" % equipped)


## 工单01：联机装备完成后重刷 HUD 技能栏（?号根因=HUD 构建早于装备）
func _net_refresh_hud_after_equip() -> void:
	var _hud_n: Node = ui_layer.get_node_or_null("HUD") if ui_layer != null else null
	if _hud_n == null or not _hud_n.has_method("setup_players"):
		return
	var is_guest_side: bool = NetManager.session != null and not NetManager.session.is_host
	var own_arr: Array = team_b_players if is_guest_side else team_a_players
	var other_arr: Array = team_a_players if is_guest_side else team_b_players
	_hud_n.setup_players(own_arr, other_arr)

## 工单01：把球员 equipped_skills 同步进技能系统两表（skill_state_manager 键表+spirit_system 上场表）
func _sync_player_skill_tables(pl: CharacterBody2D) -> void:
	var pid: int = pl.get_instance_id()
	var skill_ids: Array[String] = []
	for sid in pl.get_equipped_skills():
		skill_ids.append(str(sid))
	# ⚠ 入口名铁律：键表=setup_player_skills（复数 s 结尾；set_ 版不存在→has_method 静默跳过=无声失败实锤）
	if skill_state_manager != null and skill_state_manager.has_method("setup_player_skills"):
		skill_state_manager.setup_player_skills(pid, skill_ids)
	if spirit_system != null and spirit_system.has_method("set_player_skills"):
		spirit_system.set_player_skills(pid, skill_ids)
	if spirit_system != null and "skill_trigger" in spirit_system:
		pl.spirit_trigger = spirit_system.skill_trigger


# ===== 结算界面 =====

func _show_result_ui_delayed() -> void:
	"""延迟2秒后弹出结算界面"""
	GameManager.freeze_all()
	# 延迟显示
	get_tree().create_timer(2.0).timeout.connect(_show_result_ui)


func _show_result_ui() -> void:
	"""弹出结算界面"""
	var score_a: int = GameManager.score_team_a
	var score_b: int = GameManager.score_team_b
	var result: String = ""
	if score_a > score_b:
		result = "win"
	elif score_b > score_a:
		result = "lose"
	else:
		result = "draw"
	
	# 计算奖励
	var rewards: Dictionary = RewardSystem.grant_rewards(result)
	
	# 获取统计数据
	var stats_data: Dictionary = {}
	if player_stats:
		stats_data = player_stats.get_report()

	# 记录比赛历史（中途退出走_forfeit_match不会到这里）
	RewardSystem.record_match_history(result, score_a, score_b, match_duration, stats_data, rewards)

	# 创建结算界面
	var script := load("res://scripts/ui/match_result_ui.gd")
	result_ui = Control.new()
	result_ui.set_script(script)
	result_ui.setup(score_a, score_b, match_duration, result, rewards, stats_data, _pre_match_equipment)
	result_ui.result_confirmed.connect(_on_result_confirmed)
	
	# 添加到CanvasLayer上
	if ui_layer:
		ui_layer.add_child(result_ui)
	else:
		add_child(result_ui)
	
	print("[Match] 结算界面已显示")


func _on_result_confirmed() -> void:
	"""结算界面确认返回"""
	print("[Match] 结算确认，返回主菜单")
	GameManager.match_phase = GameManager.MatchPhase.PREP
	GameManager.score_team_a = 0
	GameManager.score_team_b = 0
	GameManager.match_time = 0.0
	GameManager.is_paused = false
	GameManager.last_menu_mode = GameManager.last_menu_mode  # 保持模式
	get_tree().change_scene_to_file("res://scenes/main/main_menu.tscn")


# ===== 中途退出 =====

func _unhandled_input(event: InputEvent) -> void:
	"""ESC键中途退出比赛（不发奖励、不记历史）"""
	if event.is_action_pressed("ui_cancel"):
		var phase: int = GameManager.match_phase
		if match_started and (phase == GameManager.MatchPhase.FIRST_HALF or phase == GameManager.MatchPhase.SECOND_HALF):
			_forfeit_match()


func _forfeit_match() -> void:
	"""中途退出：不发奖励、不更新连胜、不记录对局历史"""
	print("[Match] 中途退出，不结算，返回主菜单")
	
	# 停止数据采集
	if player_stats and player_stats.is_recording():
		player_stats.stop_recording()
	
	# 清空全场状态
	GameManager.freeze_all()
	GameManager.match_phase = GameManager.MatchPhase.PREP
	GameManager.score_team_a = 0
	GameManager.score_team_b = 0
	GameManager.match_time = 0.0
	GameManager.is_paused = false
	
	get_tree().change_scene_to_file("res://scenes/main/main_menu.tscn")
