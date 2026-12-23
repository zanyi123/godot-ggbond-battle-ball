extends Node
## AI管理器 - 数据驱动的AI行为引擎
## 所有行为参数从 AIProfile 读取,不硬编码
## 包含:180度朝向视野感知系统、评分决策、阵型跑位

const AIProfile = preload("res://scripts/battle/ai_profile.gd")
## 13号走位消费：场地知识权威（凹字形外场/白线/通道口语义），第二真相禁令——
## ai_manager 私有场地几何常量仅存档对照，判定一律走此知识层
const FieldZoneScript = preload("res://scripts/battle/field_zone.gd")
## 16号合一：原 preload 与 spirit_ai_manager 反向引用构成循环预载（spirit_ai 权威引用本文件锚点），
## 改运行时 load——实例化语义不变
var _spirit_ai_manager_script: GDScript = null

func _get_spirit_ai_manager_script() -> GDScript:
	if _spirit_ai_manager_script == null:
		_spirit_ai_manager_script = load("res://scripts/battle/spirit_ai_manager.gd")
	return _spirit_ai_manager_script

var battle_manager: Node2D
var input_manager: Node
var ball_node: Area2D
var match_stats: Node = null
var spirit_ai_mgr: Node = null

## 31号工单：分层智能体内核独立开关（默认关；关闭时不创建/不调用 runtime，旧 AI 原样）
const AI31Contracts = preload("res://scripts/battle/ai_core/ai_contracts.gd")
var _ai31_runtime = null
var _ai31_switches: Dictionary = {"enabled": false, "shadow_only": true}
var _ai31_switch_check_frame: int = -999999

func _refresh_ai31_runtime(force: bool = false) -> void:
	var frame: int = Engine.get_physics_frames()
	if not force and absi(frame - _ai31_switch_check_frame) < 30:
		return
	_ai31_switch_check_frame = frame
	var sw: Dictionary = AI31Contracts.load_switches()
	_ai31_switches = sw
	if bool(sw.get("enabled", false)) and _ai31_runtime == null:
		_ai31_runtime = load("res://scripts/battle/ai_core/agent_runtime.gd").new()
		_ai31_runtime.initialize(self)

func is_ai_v2_active() -> bool:
	return _ai31_runtime != null and _ai31_runtime.is_active()

func is_ai_v2_shadow() -> bool:
	return _ai31_runtime != null and _ai31_runtime.is_shadow()

func get_ai31_runtime():
	return _ai31_runtime

enum State {
	IDLE,
	CHASE_BALL,
	GOTO_BALL,
	DRIBBLE,
	ATTACK,
	PASS,
	DEFEND,
	SUPPORT,
	PENALTY_MOVE,
	READY_CATCH
}

var ai_players: Array[Dictionary] = []

## 36号S3：靶子控制 gate（技能测试平台专用热切开关）——pid -> {ai:bool, move:bool, shoot:bool}；
## 缺省无记录=全开（既有行为零影响）。shoot gate 拦两处 launch 调用（传球/投球）。
var target_gates: Dictionary = {}

func set_target_gates(pid: int, gates: Dictionary) -> void:
	target_gates[pid] = gates.duplicate()

func _gate_shoot_ok(p: CharacterBody2D) -> bool:
	var g = target_gates.get(p.get_instance_id())
	var gd: Dictionary = g if g is Dictionary else {}
	return bool(gd.get("shoot", true))


# 场地边界(内场)-- 不属于AI参数,保留常量
const FIELD_X_MIN: float = -380.0
const FIELD_X_MAX: float = 380.0
const FIELD_Y_MIN: float = -260.0
const FIELD_Y_MAX: float = 260.0

# 外场边界(左外场 - 队B) — 与 field_zone.gd LEFT_OUTER 对齐
const LEFT_OUTER_X_MIN: float = -510.0
const LEFT_OUTER_X_MAX: float = -250.0
const LEFT_OUTER_Y_MIN: float = -325.0
const LEFT_OUTER_Y_MAX: float = 325.0

# 外场边界(右外场 - 队A) — 与 field_zone.gd RIGHT_OUTER 对齐
const RIGHT_OUTER_X_MIN: float = 250.0
const RIGHT_OUTER_X_MAX: float = 510.0
const RIGHT_OUTER_Y_MIN: float = -325.0
const RIGHT_OUTER_Y_MAX: float = 325.0

# 凹字形缺口边界(上下臂之间的内场区域)
const GAP_Y_MIN: float = -260.0
const GAP_Y_MAX: float = 260.0
# 右外场臂范围(缺口x区间)
const RIGHT_ARM_X_MIN: float = 250.0
const RIGHT_ARM_X_MAX: float = 380.0
# 左外场臂范围(缺口x区间)
const LEFT_ARM_X_MIN: float = -380.0
const LEFT_ARM_X_MAX: float = -250.0

# ⚠ 场地方位领域知识（主人裁定 2026-09-27 永久注释，历史上多次搞混——防再混）：
# 决竞球没有球门（得分=击中球员）。SIDE_ANCHOR_A/SIDE_ANCHOR_B 实为「外场方向锚点」，交叉布局：
#   SIDE_ANCHOR_A=(300,0)=a 队外场锚——a 队内场在左(x≤0)，但 a 队流放外场在右侧（对方内场背后，
#   环带布局；见 field_zone.start_field_transition：流放区 a=右外场、b=左外场）；
#   SIDE_ANCHOR_B=(-300,0)=b 队外场锚，镜像对称。
# 消费语义：防守提醒/保护站位/放置朝向中的 SIDE_ANCHOR_X =「X 队自己的后方（外场）方向」，设计如此。
# 勿按"球门/方向反了"修（2026-09-27 曾误判方向反了，主人纠正；此前也有搞混史）。
const SIDE_ANCHOR_A: Vector2 = Vector2(300.0, 0.0)
const SIDE_ANCHOR_B: Vector2 = Vector2(-300.0, 0.0)

# 转身速度(弧度/秒)
const TURN_SPEED: float = 5.0


func _ready() -> void:
	set_physics_process(true)


func initialize(battle_mgr: Node2D, input_mgr: Node) -> void:
	battle_manager = battle_mgr
	input_manager = input_mgr
	
	spirit_ai_mgr = _get_spirit_ai_manager_script().new()
	spirit_ai_mgr.name = "SpiritAIManager"
	add_child(spirit_ai_mgr)
	
	call_deferred("_deferred_init_spirit_ai")
	_refresh_ai31_runtime(true)
	
	print("[AI] 初始化完成")

func _deferred_init_spirit_ai() -> void:
	if battle_manager and battle_manager.spirit_system:
		spirit_ai_mgr.initialize(battle_manager, battle_manager.spirit_system, self)
		spirit_ai_mgr.refresh_all_skills_analysis()

func refresh_spirit_ai_skills() -> void:
	if spirit_ai_mgr:
		spirit_ai_mgr.refresh_all_skills_analysis()


func _physics_process(delta: float) -> void:
	if not battle_manager:
		return
	# 31号工单：独立总开关。仅 active 时接管（旧循环本次直接返回）；
	# shadow 只读计算后继续旧路；off 时 runtime 为空，不触碰任何随机流/状态。
	_refresh_ai31_runtime()
	if _ai31_runtime != null and bool(_ai31_switches.get("enabled", false)):
		_ai31_runtime.set_switches(_ai31_switches)
		if _ai31_runtime.is_active():
			_ai31_runtime.step(delta)
			return
		elif _ai31_runtime.is_shadow():
			_ai31_runtime.shadow_step(delta)
	if not battle_manager.match_started:
		return

	if not ball_node:
		ball_node = battle_manager.ball_node
	if not ball_node:
		return

	if spirit_ai_mgr:
		spirit_ai_mgr._physics_process(delta)

	for ap in ai_players:
		if not _is_valid(ap):
			continue

		# 36号S3：靶子控制 gate（技能测试平台热切；缺省无记录=既有行为零影响）
		var _tp = ap.get("player")
		if _tp != null and is_instance_valid(_tp):
			var _tg = target_gates.get(_tp.get_instance_id())
			var _tg_d: Dictionary = _tg if _tg is Dictionary else {}
			if not bool(_tg_d.get("ai", true)):
				_tp.velocity = Vector2.ZERO
				continue  # AI 总开关关=完全站桩（不感知/不决策/不移动）

		# 感知更新(每帧调用,内部有计时控制)
		_update_awareness(ap, delta)

		# M5 跳跃反应(每帧时机检查,不进决策状态机——躲敌球)
		_update_jump_reaction(ap)

		# 每个AI有自己独立的决策间隔
		var profile: AIProfile = ap.profile
		ap.think_timer += delta
		var do_think: bool = ap.think_timer >= profile.think_interval
		if do_think:
			ap.think_timer = 0.0
			var _prev_state: int = ap.state  # P1方案A：采集决策驱动的状态切换（抖动指标）
			_decide(ap)
			if match_stats and ap.state != _prev_state:
				match_stats.record_state_change(ap.team)

		# 朝向更新
		_update_facing(ap, delta)

		# 移动执行
		_move(ap, delta)

		# 36号S3：移动开关关（AI 总开时）→决策跑但移动输出清零（原地站）
		if _tp != null and is_instance_valid(_tp):
			var _tg2 = target_gates.get(_tp.get_instance_id())
			var _tg2_d: Dictionary = _tg2 if _tg2 is Dictionary else {}
			if not bool(_tg2_d.get("move", true)):
				_tp.velocity = Vector2.ZERO


# ==============================
# ===== M5 跳跃反应 ============
# ==============================

## 起跳安全窗口（由 player.gd JUMP_INITIAL_VZ=380 / GRAVITY=900 解析：
## z(t)>62px 的时段 = 起跳后 [0.22, 0.62]s，顶点≈0.42s 处）
const AI_JUMP_WINDOW_EARLY: float = 0.22
const AI_JUMP_WINDOW_LATE: float = 0.62
const AI_JUMP_DIST_MAX: float = 260.0     # 球距超过此值不预跳（球可能被拦/转向）
const AI_JUMP_DIR_DOT_MIN: float = 0.85   # 球方向与"指向我"夹角余弦下限（追踪球豁免）

## M5 躲敌球：敌方来球朝我飞、当前高度会命中站立的我、
## 球到达时刻落在我起跳安全窗内 → 立即起跳（顶点区间罩住球到达瞬间）
## 待接球姿态不躲（选择接球就承担风险，归既有接球 utility 决策）
## 平衡轮：性格概率门 P_dodge = base×(1+fear×(1-血量比))，确定性骰子（不用 randf，
## 同一(球,人)对结果恒定，sim 可复现）
## 24号 S3：防御平替开关（switches.json defense_replace_jump，默认 false=现行行为逐位）
## 性能：静态缓存+2秒节流重读（M5 每帧调用，禁每帧读盘解析）
static var _drj_cache: bool = false
static var _drj_next_read_ms: int = 0
func _defense_replace_jump_enabled() -> bool:
	var now: int = Time.get_ticks_msec()
	if now >= _drj_next_read_ms:
		_drj_next_read_ms = now + 2000
		var txt: String = FileAccess.get_file_as_string("res://data/systems/spirit_ai/switches.json")
		var parsed = JSON.parse_string(txt) if not txt.is_empty() else null
		_drj_cache = parsed is Dictionary and parsed.get("defense_replace_jump", false) == true
	return _drj_cache


func _update_jump_reaction(ap: Dictionary) -> void:
	var p = ap.player
	if p == null or not is_instance_valid(p):
		return
	if not p.has_method("try_jump") or not p.can_jump():
		return
	if p.is_ready_to_catch:
		return  # 接球姿态不躲（接住=拿球权）
	var ball = ball_node
	if ball == null or not is_instance_valid(ball) or not ball.is_active:
		return
	if ball.attacker_player == p:
		return  # 自己发的球
	if ball.attacker_player and is_instance_valid(ball.attacker_player) \
			and ball.attacker_player.team == ap.team:
		return  # 队友来球=接球机会，不躲

	var to_me: Vector2 = p.global_position - ball.global_position
	# 波4 #7 球隐身：看不见的球不躲（判定层接口；球对自己队伍仍可见）
	if ball.has_method("is_ball_visible_to") and not ball.is_ball_visible_to(p):
		return
	var dist: float = to_me.length()
	if dist > AI_JUMP_DIST_MAX or dist < 1.0:
		return

	# 球是否会经过我这里：沿球方向的最近距离（追踪球必朝我，豁免朝向检查）
	var speed: float = maxf(ball.ball_speed, 1.0)
	var is_tracking: bool = ball.tag_effect_handler != null and ball.tag_effect_handler.is_ball_tracking()
	var t_arrive: float
	if is_tracking:
		t_arrive = dist / speed
	else:
		var dir: Vector2 = ball.ball_direction.normalized()
		var t_closest: float = to_me.dot(dir)
		if t_closest <= 0.0:
			return  # 球在远离
		var miss: float = (to_me - dir * t_closest).length()
		if miss > 42.0:
			return  # 弹道不经过我（球半径+球员半径）
		t_arrive = t_closest / speed

	# 当前高度打不到站立的我 → 不用躲（高飞球/贴地滚过脚边）
	var hit_range: Vector2 = p.get_hit_z_range()
	if (ball.ball_z - ball.BALL_HIT_HALF) >= hit_range.y or (ball.ball_z + ball.BALL_HIT_HALF) <= hit_range.x:
		return

	# 时机：球到达时刻落入起跳安全窗 [0.22, 0.62] 才跳
	# 太晚（<0.22）跳了还在上升段被击中；太早（>0.62）跳完落回原地挨打，等下一帧
	if t_arrive < AI_JUMP_WINDOW_EARLY or t_arrive > AI_JUMP_WINDOW_LATE:
		return

	# 性格概率门（平衡轮）：残血修正的效用近似 + 确定性骰子
	var profile = ap.get("profile")
	var base: float = profile.jump_dodge_base if profile != null else 0.65
	var fear: float = profile.jump_dodge_fear if profile != null else 0.5
	var stamina_ratio: float = clampf(p.stamina / maxf(p.max_stamina, 1.0), 0.0, 1.0)
	var p_dodge: float = clampf(base * (1.0 + fear * (1.0 - stamina_ratio)), 0.0, 0.95)
	# 稳定威胁标识：char_id 哈希（数据固定）+ 发球序号（比赛流程确定则序列确定）
	# 不用 instance_id——跨运行会变，会破坏 sim 可复现性
	var threat_key: int = hash(str(p.character_id))
	if _dodge_roll(threat_key, ball.flight_seq) >= p_dodge:
		return  # 性格/运气：这次不躲（每帧重算结果一致，不会闪烁）

	# 24号 防御综合评分（开关默认关=现行行为逐位）：徒手接球 vs 技能防御 vs 跳跃 三候选同池打分
	if spirit_ai_mgr and _defense_replace_jump_enabled():
		# 迟滞：防御决策后 1.5s（90物理帧）内保持防御态，不重评估不跳（防跳/盾横跳）
		if Engine.get_physics_frames() < int(p.get_meta("defense_latch_until", 0)):
			return
		var incoming_dmg: float = float(ball.ball_damage) if ball else 0.0
		var sad: Dictionary = spirit_ai_mgr.get_ap_defense_sad(p)
		if sad.is_empty():
			p.try_jump()
			return
		# 到达估时（M5 弹道预测既有口）：距离/球速（外层已有弹道 t_arrive，此处改名 defense_eta）
		var defense_eta: float = -1.0
		var def_dist: float = float(p.global_position.distance_to(ball.global_position))
		var spd_v = ball.get("ball_speed")
		var spd: float = absf(float(spd_v)) if spd_v != null else 0.0
		if spd > 1.0:
			defense_eta = def_dist / spd
		# 24号 综合评分（1001 主人令：徒手接球 vs 技能防御 vs 跳跃 三候选同池，get_defense_scores 统一出口）
		var verdict: Dictionary = spirit_ai_mgr.get_defense_scores(sad, incoming_dmg, defense_eta)
		var kind: String = str(verdict.get("best_kind", "jump"))
		if kind == "jump":
			p.try_jump()
			return
		p.set_meta("defense_latch_until", Engine.get_physics_frames() + 90)
		if kind == "skill":
			spirit_ai_mgr.defense_use_skill(sad, verdict.get("best_skill", {}))
		elif kind == "catch" and p.has_method("enter_catch_state"):
			p.enter_catch_state()
		return  # 综合评分胜出动作生效，不跳
	p.try_jump()


## 确定性躲避骰子 ∈ [0,1)：Knuth 乘法散列。
## 输入先素数取模防 64 位溢出（1e6×2.65e9 ≈ 2.7e15 ≪ 9.2e18）。
## 不消耗全局随机流 → 同一威胁恒同一结果
static func _dodge_roll(key_a: int, key_b: int) -> float:
	var h: int = (key_a % 1000003) * 2654435761 + (key_b % 100007) * 40503
	h = h % 4294967296
	if h < 0:
		h += 4294967296
	return float(h) / 4294967296.0


# ==============================
# ===== 注册 ===================
# ==============================

func register_player(player: CharacterBody2D, team_name: String, index: int, profile: AIProfile) -> void:
	var initial_facing: Vector2 = Vector2(1, 0) if team_name == "a" else Vector2(-1, 0)
	player.facing_direction = initial_facing

	# 36号S3：新进球员若平台已预置 gate（重置重建场景），保留原开关状态
	if target_gates.has(player.get_instance_id()):
		pass  # gate 随 target_gates 常驻，重注册无需处理

	var base_speed: float = player.speed
	profile.speed_chase = base_speed * profile.speed_chase_mult
	profile.speed_dribble = base_speed * profile.speed_dribble_mult
	profile.speed_move = base_speed * profile.speed_move_mult

	ai_players.append({
		"player": player,
		"team": team_name,
		"index": index,
		"state": State.IDLE,
		"target_pos": player.global_position,
		"home_pos": player.global_position,
		"profile": profile,
		"hold_timer": 0.0,
		"hold_duration": randf_range(profile.hold_duration_min, profile.hold_duration_max),
		"dribble_target": Vector2.ZERO,
		"total_carry_time": 0.0,
		"last_pos": player.global_position,
		"last_state": State.IDLE,
		"stuck_timer": 0.0,
		"think_timer": randf() * profile.think_interval,
		"known_positions": {},
		"awareness_timer": 0.0,
		"last_shoot_target": null,
	})
	
	if spirit_ai_mgr:
		spirit_ai_mgr.register_player(player, profile)
	
	print("[AI] 注册 队%s 位置%d 角色=%s 弱点=%s base_speed=%.0f chase=%.0f" % [team_name, index, profile.role, profile.weakness, base_speed, profile.speed_chase])


func _is_valid(ap: Dictionary) -> bool:
	var p: CharacterBody2D = ap.player
	if not p or not is_instance_valid(p):
		return false
	if input_manager and input_manager.controlled_player == p:
		return false
	# 工单01 S5：联机远端人类位不由 AI 驱动（战斗桥按其上行指令驱动；指令缺席=托管接管语义由桥侧保持末速）
	if p.has_meta("net_human_peer"):
		return false
	return true


func _is_penalized(ap: Dictionary) -> bool:
	var p: CharacterBody2D = ap.player
	if not p:
		return false
	var penalized_val = p.get("is_penalized")
	return penalized_val != null and penalized_val


# ==============================
# ===== 视野感知系统 ===========
# ==============================

func _is_in_field_of_view(ap: Dictionary, target_pos: Vector2) -> bool:
	"""判断目标位置是否在球员的视野锥内"""
	var my_pos: Vector2 = ap.player.global_position
	var to_target: Vector2 = (target_pos - my_pos).normalized()
	var facing: Vector2 = ap.player.facing_direction
	# 朝向未初始化时视为能看到（避免开局感知失败）
	if facing == Vector2.ZERO:
		return true
	facing = facing.normalized()
	var dot: float = facing.dot(to_target)
	var half_angle_rad: float = deg_to_rad(ap.profile.field_of_view / 2.0)
	return dot >= cos(half_angle_rad)


func _update_awareness(ap: Dictionary, delta: float) -> void:
	"""刷新AI对场上其他球员的感知（视野感知 + 常识感知）"""
	var profile: AIProfile = ap.profile
	ap.awareness_timer += delta

	if ap.awareness_timer < profile.awareness_update_interval:
		_decay_memory(ap, delta)
		return
	ap.awareness_timer = 0.0

	var my_pos: Vector2 = ap.player.global_position
	# 波6 #9 视野迷雾：观察者站雾内 → 感知半径 ×perception_scale（判定层感知削弱）
	var vision_range: float = profile.vision_range
	var _zm = battle_manager.field_zone_manager if battle_manager != null else null
	if _zm != null and _zm.has_method("get_perception_scale_at"):
		vision_range *= float(_zm.get_perception_scale_at(my_pos, ap.team))

	# 遍历场上所有其他球员
	for other_ap in ai_players:
		if not _is_valid(other_ap):
			continue
		if other_ap.player == ap.player:
			continue
		var other: CharacterBody2D = other_ap.player
		var other_pos: Vector2 = other.global_position
		var dist: float = my_pos.distance_to(other_pos)
		var id: int = other.get_instance_id()
		var is_teammate: bool = other.team == ap.team

		# === 视野感知（高精度）===
		if _is_in_field_of_view(ap, other_pos) and dist <= vision_range:
			var noise_scale: float = (1.0 - profile.awareness_accuracy) * 40.0
			var known_pos: Vector2 = other_pos + Vector2(
				randf_range(-noise_scale, noise_scale),
				randf_range(-noise_scale, noise_scale)
			)
			ap.known_positions[id] = {
				"pos": known_pos,
				"timer": 0.0,
				"team": other.team,
				"ref": other,
				"source": "vision",  # 来源：视野（高精度）
			}
			continue

		# === 常识感知：队友始终知道存在（低精度，不依赖视野）===
		if is_teammate and profile.teammate_awareness_always:
			# 如果已有视野数据，不覆盖（视野精度更高）
			if ap.known_positions.has(id) and ap.known_positions[id].get("source", "") == "vision":
				if ap.known_positions[id]["timer"] < profile.memory_duration:
					continue
			# 常识感知：队友位置有更大偏差
			var common_noise: float = (1.0 - profile.teammate_pos_accuracy) * 80.0
			var common_pos: Vector2 = other_pos + Vector2(
				randf_range(-common_noise, common_noise),
				randf_range(-common_noise, common_noise)
			)
			ap.known_positions[id] = {
				"pos": common_pos,
				"timer": 0.0,
				"team": other.team,
				"ref": other,
				"source": "common",  # 来源：常识（低精度，不衰减）
			}
			continue

		# === 近距离必感知（敌人贴脸了还不知道就太假了）===
		if not is_teammate and dist <= profile.enemy_awareness_close:
			var close_noise: float = (1.0 - profile.awareness_accuracy) * 30.0
			var close_pos: Vector2 = other_pos + Vector2(
				randf_range(-close_noise, close_noise),
				randf_range(-close_noise, close_noise)
			)
			ap.known_positions[id] = {
				"pos": close_pos,
				"timer": 0.0,
				"team": other.team,
				"ref": other,
				"source": "close",
			}
			continue

	# 衰减记忆（常识感知不衰减，视野感知正常衰减）
	_decay_memory(ap, 0.0)


func _decay_memory(ap: Dictionary, delta: float) -> void:
	"""衰减不在视野内的已知信息（常识感知不衰减）"""
	var profile: AIProfile = ap.profile
	var expired_ids: Array = []
	for id in ap.known_positions:
		var info: Dictionary = ap.known_positions[id]
		# 常识感知不衰减（队友一直知道存在）
		if info.get("source", "") == "common":
			continue
		info["timer"] += delta
		if info["timer"] > profile.memory_duration:
			expired_ids.append(id)
	for id in expired_ids:
		ap.known_positions.erase(id)


func _get_known_enemies(ap: Dictionary) -> Array[Dictionary]:
	"""返回当前感知到的敌方球员列表 [{ref: CharacterBody2D, pos: Vector2}]"""
	var result: Array[Dictionary] = []
	var enemy_team: String = "b" if ap.team == "a" else "a"
	for id in ap.known_positions:
		var info: Dictionary = ap.known_positions[id]
		if info.get("team") == enemy_team and info.has("ref"):
			var ref = info["ref"]
			if is_instance_valid(ref) and not ref.is_defeated:
				result.append({"ref": ref, "pos": info["pos"]})
	return result


func _get_known_teammates(ap: Dictionary) -> Array[Dictionary]:
	"""返回当前感知到的己方AI队友列表"""
	var result: Array[Dictionary] = []
	for id in ap.known_positions:
		var info: Dictionary = ap.known_positions[id]
		if info.get("team") == ap.team and info.has("ref"):
			var ref = info["ref"]
			if is_instance_valid(ref) and ref != ap.player:
				result.append({"ref": ref, "pos": info["pos"]})
	return result


func _find_nearest_visible_enemy(ap: Dictionary) -> CharacterBody2D:
	"""找视野内最近的可见敌人(用于朝向和紧急判断)"""
	var enemies: Array[Dictionary] = _get_known_enemies(ap)
	var nearest: CharacterBody2D = null
	var nearest_dist: float = INF
	var my_pos: Vector2 = ap.player.global_position
	for e in enemies:
		var dist: float = my_pos.distance_to(e["pos"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = e["ref"]
	return nearest


## 技能AI视野闸门查询（02前置地基工单B，2026-09-25）：
## 返回该球员的感知 ap（视野锥判定 _is_in_field_of_view 的数据源）；
## 未注册返回空字典，调用方按"视野外"处理（fail-closed）
func get_ap_for_player(player: Node2D) -> Dictionary:
	for ap in ai_players:
		if ap.player == player:
			return ap
	return {}


# ==============================
# ===== 朝向系统 ===============
# ==============================

func _update_facing(ap: Dictionary, delta: float) -> void:
	"""根据当前状态和profile的朝向策略更新球员朝向"""
	# 如果还没有朝向（刚创建），先初始化
	if ap.player.facing_direction == Vector2.ZERO:
		ap.player.facing_direction = Vector2(1, 0) if ap.team == "a" else Vector2(-1, 0)

	var facing_mode: String = "move"
	match ap.state:
		State.CHASE_BALL, State.GOTO_BALL:
			facing_mode = ap.profile.facing_mode_chase
		State.DRIBBLE:
			facing_mode = ap.profile.facing_mode_dribble
		State.SUPPORT:
			facing_mode = ap.profile.facing_mode_support
		State.DEFEND, State.READY_CATCH:
			facing_mode = ap.profile.facing_mode_defend
		_:
			facing_mode = "move"

	var facing_target: Vector2 = _get_facing_target(ap, facing_mode)
	if facing_target == Vector2.ZERO:
		return

	# 平滑旋转(模拟转身速度)
	var current: Vector2 = ap.player.facing_direction.normalized()
	var angle_diff: float = current.angle_to(facing_target)
	var max_turn: float = TURN_SPEED * delta

	if abs(angle_diff) < max_turn:
		ap.player.facing_direction = facing_target.normalized()
	else:
		ap.player.facing_direction = current.rotated(sign(angle_diff) * max_turn).normalized()


func _get_facing_target(ap: Dictionary, mode: String) -> Vector2:
	"""根据模式计算目标朝向"""
	match mode:
		"ball":
			if ball_node:
				return (ball_node.global_position - ap.player.global_position).normalized()
			return ap.player.facing_direction
		"move":
			var vel: Vector2 = ap.player.velocity
			if vel.length() > 1.0:
				return vel.normalized()
			return ap.player.facing_direction
		"enemy":
			var nearest: CharacterBody2D = _find_nearest_visible_enemy(ap)
			if nearest and is_instance_valid(nearest):
				return (nearest.global_position - ap.player.global_position).normalized()
			if ball_node:
				return (ball_node.global_position - ap.player.global_position).normalized()
			return ap.player.facing_direction
		"goal":
			var goal: Vector2 = SIDE_ANCHOR_A if ap.team == "a" else SIDE_ANCHOR_B
			return (goal - ap.player.global_position).normalized()
		_:
			return ap.player.facing_direction


# ==============================
# ===== 决策(核心逻辑)========
# ==============================

func _decide(ap: Dictionary) -> void:
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile

	# 被惩罚的球员：在外场内执行战术移动
	if _is_penalized(ap):
		_decide_penalty_move(ap)
		return

	# 持球：进入持球决策
	if p.is_carrying_ball:
		_decide_carrying(ap)
		return

	# 更新持球观察计时（未持球时重置）
	ap.hold_timer = 0.0

	var ball_pos: Vector2 = ball_node.global_position
	var ball_active: bool = ball_node.is_active
	var my_pos: Vector2 = p.global_position
	var dist_to_ball: float = my_pos.distance_to(ball_pos)
	var aggro: float = profile.aggro_range

	# === 防御接球判定 ===
	if ball_active:
		var ball_dir: Vector2 = ball_node.ball_direction
		if _should_enter_catch_state(ap, ball_pos, ball_dir):
			ap.state = State.READY_CATCH
			ap.target_pos = p.global_position
			if p.has_method("enter_catch_state"):
				p.enter_catch_state()
			return
	
	# === 通信系统：响应玩家指令 ===
	if battle_manager and battle_manager.comm_system:
		# 防守警报：对手持球时全员准备接球
		if battle_manager.comm_system.has_defend_alert(team):
			if not ball_node.owner_player or ball_node.owner_player.team != team:
				ap.state = State.READY_CATCH
				ap.target_pos = p.global_position
				if p.has_method("enter_catch_state"):
					p.enter_catch_state()
				return
		
		# 传球给我：持球的AI队友优先传球给发指令者
		if battle_manager.comm_system.has_pass_to_me(team) and p.is_carrying_ball:
			var pass_target: CharacterBody2D = battle_manager.comm_system.get_pass_to_me_sender(team)
			if pass_target and is_instance_valid(pass_target):
				ap.state = State.PASS
				ap.target_pos = pass_target.global_position
				ap.hold_timer = 0.0
				print("[AI] %s 响应'传我'指令" % _pname(p))
				return

		# 17号v2 SKILL_READY 接应走位：队友大招就绪邀约期内，非持球者向邀约人前压接应（protocol_v2 关=不触发）
		if battle_manager.comm_system.protocol_v2_enabled \
				and battle_manager.comm_system.is_type_active(team, battle_manager.comm_system.MsgType.SKILL_READY) \
				and not p.is_carrying_ball:
			var ready_msg: Dictionary = battle_manager.comm_system.get_latest_message(team, battle_manager.comm_system.MsgType.SKILL_READY)
			var ready_sender_id: int = int(ready_msg.get("sender_id", 0))
			if ready_sender_id != 0 and ready_sender_id != p.get_instance_id():
				var ready_pos: Vector2 = ready_msg.get("position", p.global_position)
				var enemy_goal_v2: Vector2 = SIDE_ANCHOR_A if team == "a" else SIDE_ANCHOR_B
				var push_dir: Vector2 = (enemy_goal_v2 - ready_pos).normalized()
				# 只挪目标位不改状态（枚举无通用 MOVE 态；下一状态机周期按既有逻辑读取 target_pos）
				ap.target_pos = _clamp_to_field(ready_pos + push_dir * 60.0)

	# === 状态防抖：如果在当前位置附近已到达目标，不要重复切换 ===
	var at_target: bool = my_pos.distance_to(ap.target_pos) < profile.arrive_threshold * 2.0
	var current_state: int = ap.state

	# 球在飞行中
	if ball_active:
		# 2026-06-17：球在对方半场时不主动追（避免被中线 clamp 卡死）
		# 对方半场的飞球由 _should_enter_catch_state 接球状态处理，或球进己方半场后再追
		var ball_reachable: bool = _ball_in_reachable_half(ball_pos, team)
		if ball_reachable and _am_i_closest_to_ball(ap, team) and dist_to_ball < aggro:
			# over_chase 弱点：允许过半场追球
			var chase_pos: Vector2
			if profile.weakness_overextend:
				chase_pos = ball_pos  # 不限制半场
			else:
				chase_pos = _clamp_to_half_field(ball_pos, team)
			var new_state: int = State.CHASE_BALL
			if new_state != current_state or not at_target:
				ap.state = new_state
				ap.target_pos = chase_pos
		else:
				# 非追球球员：按角色分化
				_decide_off_ball_role(ap, ball_pos)
				if p.has_method("exit_catch_state"):
					p.exit_catch_state()
		return

	# 球落地没人拿
	if not ball_node.owner_player:
		if dist_to_ball < aggro:
			# over_chase 弱点：不管半场都追
			var should_chase: bool
			if profile.weakness_overextend:
				should_chase = true
			else:
				should_chase = (team == "a" and ball_pos.x <= 0) or (team == "b" and ball_pos.x >= 0)
			if should_chase:
				ap.state = State.GOTO_BALL
				ap.target_pos = _clamp_to_half_field(ball_pos, team)
			else:
				_decide_off_ball_role(ap, ball_pos)
		else:
			_decide_off_ball_role(ap, ball_pos)
			if p.has_method("exit_catch_state"):
				p.exit_catch_state()
		return

	# 球有人拿着：区分队友还是对手
	if ball_node.owner_player.team == team:
		# 球在队友手里：按角色分化跑位
		_decide_teammate_has_ball(ap)
	else:
		# 球在对手手里：防守站位+冲刺保护倾向
		_decide_enemy_has_ball(ap)
	if p.has_method("exit_catch_state"):
		p.exit_catch_state()


# ==============================
# ===== 角色分化行为 ===========
# ==============================

func _decide_off_ball_role(ap: Dictionary, ball_pos: Vector2) -> void:
	"""无球且不需要追球时，按角色选择行为，球不飞时用微动待机"""
	var profile: AIProfile = ap.profile
	var p: CharacterBody2D = ap.player
	var hold_range: float = _get_current_hold_range(ap)

	# 球不在飞行时 → 微动待机（不追着球跑，防抽搐）
	if not ball_node.is_active:
		ap.state = State.DEFEND
		ap.target_pos = _get_idle_drift_pos(ap)
		return

	match profile.role:
		"defender":
			if _should_intercept_for_team(ap, ball_pos):
				ap.state = State.READY_CATCH
				ap.target_pos = p.global_position
				if p.has_method("enter_catch_state"):
					p.enter_catch_state()
				return
			ap.state = State.DEFEND
			var protect_pos: Vector2 = _get_protect_pos(ap)
			ap.target_pos = _clamp_to_hold_range(ap, protect_pos, hold_range)
		"supporter":
			if _should_intercept_for_team(ap, ball_pos):
				ap.state = State.READY_CATCH
				ap.target_pos = p.global_position
				if p.has_method("enter_catch_state"):
					p.enter_catch_state()
				return
			ap.state = State.SUPPORT
			var assist_pos: Vector2 = _get_assist_pos(ap)
			ap.target_pos = _clamp_to_hold_range(ap, assist_pos, hold_range)
		_:
			ap.state = State.SUPPORT
			var attack_pos: Vector2 = _get_attack_wait_pos(ap)
			ap.target_pos = _clamp_to_hold_range(ap, attack_pos, hold_range)


func _decide_teammate_has_ball(ap: Dictionary) -> void:
	"""球在队友手里：按角色分化跑位+微动待机"""
	var profile: AIProfile = ap.profile
	var hold_range: float = _get_current_hold_range(ap)

	match profile.role:
		"defender":
			# 防御手：微动待机（不需要跟着持球队友跑）
			ap.state = State.DEFEND
			ap.target_pos = _get_idle_drift_pos(ap)
		"supporter":
			# 辅助手：在持球者侧方接应（受活动范围限制）
			ap.state = State.SUPPORT
			var assist_pos: Vector2 = _get_assist_pos(ap)
			ap.target_pos = _clamp_to_hold_range(ap, assist_pos, hold_range)
		_:
			# 主攻手：前方等传球（受活动范围限制）
			ap.state = State.SUPPORT
			var attack_pos: Vector2 = _get_attack_wait_pos(ap)
			ap.target_pos = _clamp_to_hold_range(ap, attack_pos, hold_range)


func _decide_enemy_has_ball(ap: Dictionary) -> void:
	"""对手持球时：全员微动待机，防御手近距离才上前，非防御手不追玩家"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var my_pos: Vector2 = p.global_position
	var ball_pos: Vector2 = ball_node.global_position
	var enemy_carrier: CharacterBody2D = ball_node.owner_player
	var dist_to_ball: float = my_pos.distance_to(ball_pos)
	var hold_range: float = _get_current_hold_range(ap)

	# === 防御手：对手在己方半场近距离时上前防守 ===
	if profile.role == "defender":
		var enemy_in_my_half: bool = false
		if team == "a" and enemy_carrier.global_position.x < 0:
			enemy_in_my_half = true
		elif team == "b" and enemy_carrier.global_position.x > 0:
			enemy_in_my_half = true
		if enemy_in_my_half and dist_to_ball < profile.aggro_range * 0.6:
			var dir_to_enemy: Vector2 = (enemy_carrier.global_position - my_pos).normalized()
			var press_pos: Vector2 = enemy_carrier.global_position - dir_to_enemy * 60.0
			ap.state = State.DEFEND
			ap.target_pos = _clamp_to_hold_range(ap, press_pos, hold_range)
			return

	# === 非防御手：微动待机，不追玩家（防抽搐）===
	ap.state = State.DEFEND
	ap.target_pos = _get_idle_drift_pos(ap)


# ============================================================================
# 【P2 影响力地图（简化版）2026-06-17】
# 借鉴 tactical-intuition（Unity）影响力地图思路：无球站位时避开敌人密集区
# 决竞球适配：不建全场网格（小场不需要），用反平方排斥叠加到阵型基准位
# 参考 _calc_separation 的反平方公式，但针对敌人（站位移开而非物理避让）
# ============================================================================

## 无球站位时，在基准位置上叠加「远离附近敌人」的偏移
## base_pos: 阵型基准位 / avoid_radius: 多远内的敌人要躲 / push: 最大偏移距离
## 注意：排斥力要保守，过强会把球员推到墙角卡住或反复抖动（2026-06-17 调试）
func _avoid_enemies(ap: Dictionary, base_pos: Vector2, avoid_radius: float = 80.0, push: float = 30.0) -> Vector2:
	var p: CharacterBody2D = ap.player
	var offset := Vector2.ZERO
	var radius_sq: float = avoid_radius * avoid_radius
	for other in ai_players:
		if other.team == ap.team or other.player == p or not _is_valid(other):
			continue  # 只躲敌人
		if other.player.is_defeated:
			continue
		var to_base: Vector2 = base_pos - other.player.global_position
		var d_sq: float = to_base.length_squared()
		if d_sq >= radius_sq or d_sq < 1.0:
			continue
		# 反平方衰减：敌人越近，基准位被推开越远（系数保守）
		var strength: float = 300.0 / d_sq
		offset += to_base.normalized() * strength
	return base_pos + offset.limit_length(push)


func _get_protect_pos(ap: Dictionary) -> Vector2:
	"""防御手：站在持球者身后（朝己方球门方向），不挡发球路线"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var my_pos: Vector2 = p.global_position
	var carrier: CharacterBody2D = _get_ball_carrier(team)

	if not carrier:
		return _get_smart_support_pos(ap)

	var carrier_pos: Vector2 = carrier.global_position
	var forward: Vector2 = Vector2(1, 0) if team == "a" else Vector2(-1, 0)

	# 基准位置：持球者身后60px（朝己方球门方向）
	var protect_pos: Vector2 = carrier_pos - forward * 60.0

	# 侧向偏移：偏向最近敌人所在的一侧，方便拦截侧方来球
	var nearest_enemy: CharacterBody2D = _find_nearest_enemy_to_target(ap, carrier_pos)
	if nearest_enemy:
		var to_enemy: Vector2 = nearest_enemy.global_position - carrier_pos
		# 只取横向分量（垂直于forward方向）
		var lateral: Vector2 = to_enemy - forward * forward.dot(to_enemy)
		if lateral.length() > 10.0:
			protect_pos += lateral.normalized() * 40.0

	return _clamp_to_half_field(protect_pos, team)


func _get_assist_pos(ap: Dictionary) -> Vector2:
	"""辅助手：持球者侧方偏后，保持传球距离和宽度"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var carrier: CharacterBody2D = _get_ball_carrier(team)

	if not carrier:
		return _get_smart_support_pos(ap)

	var carrier_pos: Vector2 = carrier.global_position
	var forward: Vector2 = Vector2(1, 0) if team == "a" else Vector2(-1, 0)
	var side_sign: float = 1.0 if (ap.index % 2 == 0) else -1.0
	var lateral: Vector2 = Vector2(forward.y, -forward.x) * side_sign

	# 辅助手在持球者侧方偏后：横向100px + 稍微后退20px
	var assist_pos: Vector2 = carrier_pos + lateral * 100.0 - forward * 20.0

	return _clamp_to_half_field(assist_pos, team)


func _get_attack_wait_pos(ap: Dictionary) -> Vector2:
	"""主攻手：前方等球位，不贴中线，保持纵深"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var forward: Vector2 = Vector2(1, 0) if team == "a" else Vector2(-1, 0)
	var my_pos: Vector2 = p.global_position
	var ball_pos: Vector2 = ball_node.global_position
	var side_sign: float = 1.0 if (ap.index % 2 == 0) else -1.0
	var lateral: Vector2 = Vector2(forward.y, -forward.x) * side_sign

	# 中线边界
	var midline_x: float = -10.0 if team == "a" else 10.0
	# 持球者到中线的距离
	var carrier_to_mid: float = abs(ball_pos.x - midline_x)

	var ahead_pos: Vector2
	if carrier_to_mid > 120.0:
		# 持球者离中线远：主攻手到前方+侧方
		ahead_pos = ball_pos + forward * 80.0 + lateral * 60.0
		return _clamp_forward_to_boundary(ahead_pos, team, forward)
	else:
		# 持球者已接近中线：主攻手不继续前压，拉开横向宽度等球
		var safe_x: float = midline_x - forward.x * 80.0  # 离中线80px纵深
		ahead_pos = Vector2(safe_x, ball_pos.y + lateral.y * 80.0)
		return _clamp_to_half_field(ahead_pos, team)


func _should_intercept_for_team(ap: Dictionary, ball_pos: Vector2) -> bool:
	"""判断是否应该为队友拦截飞来的球（防御手/辅助手用）"""
	if not ball_node.is_active:
		return false
	var ball_dir: Vector2 = ball_node.ball_direction
	if ball_dir == Vector2.ZERO:
		return false
	# 球来自对方
	if not ball_node.attacker_player or ball_node.attacker_player.team == ap.team:
		return false
	var my_pos: Vector2 = ap.player.global_position
	var dist_to_ball: float = my_pos.distance_to(ball_pos)
	if dist_to_ball > ap.profile.vision_range:
		return false
	# 球的轨迹是否经过我附近
	var ball_to_me: Vector2 = my_pos - ball_pos
	var ball_to_me_dir: Vector2 = ball_to_me.normalized()
	var dot: float = ball_dir.dot(ball_to_me_dir)
	if dot > 0.4 and dist_to_ball < 250.0:
		return true
	return false


func _get_ball_carrier(team: String) -> CharacterBody2D:
	"""获取指定队伍的持球者"""
	if not ball_node or not ball_node.owner_player:
		return null
	if ball_node.owner_player.team == team:
		return ball_node.owner_player
	return null


func _find_nearest_enemy_to_target(ap: Dictionary, target_pos: Vector2) -> CharacterBody2D:
	"""找离指定位置最近的可见敌人（用于保护站位）"""
	var known_enemies: Array[Dictionary] = _get_known_enemies(ap)
	var nearest: CharacterBody2D = null
	var nearest_dist: float = INF
	for e in known_enemies:
		var dist: float = target_pos.distance_to(e["pos"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = e["ref"]
	return nearest


func _decide_carrying(ap: Dictionary) -> void:
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var my_pos: Vector2 = p.global_position
	var goal: Vector2 = SIDE_ANCHOR_A if team == "a" else SIDE_ANCHOR_B
	var forward: Vector2 = Vector2(1, 0) if team == "a" else Vector2(-1, 0)

	# === 持球总时间检查 ===
	ap.total_carry_time += profile.think_interval
	if ap.total_carry_time >= profile.max_carry_time:
		var pass_result: Dictionary = _eval_best_pass(ap)
		var pass_target: CharacterBody2D = pass_result.get("target") as CharacterBody2D if pass_result.has("target") else null
		var shoot_target: CharacterBody2D = _find_nearest_enemy(ap)

		if pass_target and randf() < 0.7:
			ap.state = State.PASS
			ap.target_pos = pass_target.global_position
			print("[AI] %s 持球超时,强制传球" % _pname(p))
		elif shoot_target:
			ap.state = State.ATTACK
			ap.target_pos = shoot_target.global_position
			print("[AI] %s 持球超时,强制投球" % _pname(p))
		else:
			ap.state = State.ATTACK
			ap.target_pos = my_pos + forward * 200.0
			print("[AI] %s 持球超时,强制向前投球" % _pname(p))
		return

	# === 持球观察期：小幅向侧方移动保持活跃 ===
	ap.hold_timer += profile.think_interval
	if ap.hold_timer < ap.hold_duration:
		ap.state = State.DRIBBLE
		# 观察期不原地踏步，慢速侧移
		var side_step: Vector2 = Vector2(forward.y, -forward.x) * (30.0 if (ap.index % 2 == 0) else -30.0)
		ap.target_pos = _clamp_forward_to_boundary(my_pos + forward * 40.0 + side_step, team, forward)
		return

	# === 观察结束,做决策 ===
	var dist_to_goal: float = my_pos.distance_to(goal)
	var enemy_near: bool = _has_visible_enemy_nearby(ap, 120.0)
	var enemy_very_close: bool = _has_visible_enemy_nearby(ap, 60.0)

	# 检查是否贴中线（无法继续前进）
	var midline_x: float = -10.0 if team == "a" else 10.0
	var at_boundary: bool = abs(my_pos.x - midline_x) < 20.0

	# 评分
	var pass_result: Dictionary = _eval_best_pass(ap)
	var pass_target: CharacterBody2D = pass_result.get("target") as CharacterBody2D if pass_result.has("target") else null
	var pass_score: float = pass_result.get("score", -INF) if pass_result.has("score") else -INF

	var shoot_target: CharacterBody2D = _find_nearest_enemy(ap)
	var shoot_score: float = _eval_shoot(ap, shoot_target, dist_to_goal)

	var dribble_score: float = _eval_dribble(ap, dist_to_goal, enemy_near)

	# === 贴中线且看不到任何目标：朝敌方半场盲投 ===
	if at_boundary and shoot_target == null and pass_target == null:
		ap.state = State.ATTACK
		var blind_target: Vector2 = my_pos + forward * 300.0 + Vector2(0, randf() * 100.0 - 50.0)
		ap.target_pos = _clamp_to_field(blind_target)
		ap.hold_timer = 0.0
		ap.hold_duration = randf_range(profile.hold_duration_min, profile.hold_duration_max)
		print("[AI] %s 贴中线无目标，盲投" % _pname(p))
		return

	# === 贴中线且只有传球目标（太近）: 强制投球或远传 ===
	if at_boundary and shoot_target == null and pass_target:
		var pass_dist: float = my_pos.distance_to(pass_target.global_position)
		if pass_dist < 80.0:
			# 队友就在旁边，朝敌人方向盲投
			ap.state = State.ATTACK
			var blind_target2: Vector2 = my_pos + forward * 300.0 + Vector2(0, randf() * 100.0 - 50.0)
			ap.target_pos = _clamp_to_field(blind_target2)
			ap.hold_timer = 0.0
			print("[AI] %s 贴中线队友太近，盲投" % _pname(p))
			return

	# === 看不到任何敌人且不在边界：前压侦查（不盲投） ===
	if shoot_target == null and not at_boundary:
		# 还没看到敌人，继续向前推进获取视野
		dribble_score += 40.0  # 大幅提高推进优先级

	# 角色加权(已包含团队策略叠加)
	pass_score += profile.weight_pass
	shoot_score += profile.weight_shoot
	dribble_score += profile.weight_dribble

	# ===== 17号v2 收端补全（protocol_v2 关=不触发，行为与旧版一致）=====
	if battle_manager and battle_manager.comm_system and battle_manager.comm_system.protocol_v2_enabled:
		var comm_v2 = battle_manager.comm_system
		# SKILL_READY 消费：队友大招就绪邀约期内持球者更敢投（04§2.3「进攻分↑」）
		if comm_v2.is_type_active(team, comm_v2.MsgType.SKILL_READY):
			shoot_score += 15.0
		# T5.4 补全：收到 BUFF_ON_YOU 的球员AI 更敢进攻（04§2.3 审计确诊未实施项）
		if comm_v2.has_buff_on_you(p):
			shoot_score += 20.0

	# 被逼抢时紧急处理（ball_focused 弱点不会急）
	if enemy_very_close and not profile.weakness_ignore_flank:
		if pass_target:
			pass_score += 35.0
		shoot_score += 20.0
	elif enemy_very_close and profile.weakness_ignore_flank:
		# ball_focused: 被侧面近身也不知道躲
		pass_score -= 10.0
		shoot_score += 10.0  # 反而更想投球

	# 随机因子
	var rng: float = randf() * profile.random_factor * 2.0 - profile.random_factor
	pass_score += rng
	shoot_score += rng * 0.5
	dribble_score += rng * 0.3

	# === 带球目标根据角色差异 ===
	var dribble_target: Vector2
	match profile.role:
		"attacker":
			# 主攻手：直接向前推进，加随机偏移
			dribble_target = _clamp_forward_to_boundary(my_pos + forward * 120.0 + Vector2(0, randf() * 80.0 - 40.0), team, forward)
		"defender":
			# 防御者：横向/回传球位，不冒进
			dribble_target = _clamp_to_half_field(my_pos - forward * 30.0 + Vector2(0, randf() * 60.0 - 30.0), team)
		_:
			# 支援者：斜前方
			dribble_target = _clamp_forward_to_boundary(my_pos + forward * 70.0 + Vector2(0, randf() * 100.0 - 50.0), team, forward)

	# === P0 Hysteresis 防抖：当前状态对应的行为需达到 margin 才被顶替 ===
	# 决竞球场景：pass/shoot 分数接近时反复切换会造成出手节奏乱，按角色给容差
	var hysteresis: float = profile.decision_hysteresis
	if ap.state == State.ATTACK:
		shoot_score += hysteresis  # 当前投球，射击需高出 margin 才会被抢走优先
	elif ap.state == State.PASS:
		pass_score += hysteresis
	elif ap.state == State.DRIBBLE:
		dribble_score += hysteresis

	if pass_score >= shoot_score and pass_score >= dribble_score and pass_target:
		ap.state = State.PASS
		ap.target_pos = pass_target.global_position
	elif shoot_score >= dribble_score and shoot_target:
		ap.state = State.ATTACK
		ap.target_pos = shoot_target.global_position
	else:
		ap.state = State.DRIBBLE
		ap.target_pos = dribble_target

	# 投球/传球后重置观察计时
	if ap.state == State.ATTACK or ap.state == State.PASS:
		ap.hold_timer = 0.0
		ap.hold_duration = randf_range(profile.hold_duration_min, profile.hold_duration_max)


# ============================================================================
# 【外场AI重写 2026-06-15】效用驱动版
# 背景：原逻辑"内场思维残留"（靠距离抢球、追球到隔离墙卡线、跑位基准固定）
# 设计原则（主人定）：
#   1. 团队策略权重>个人策略，但极端情况允许个人反超（无固定上下限）
#   2. 接不接球=全局评估（体力撑比赛+球权价值+球威胁），不是看距离
#   3. 外场互转概率顺应场上变化（非固定减分），极端情况反而+概率
#   4. 主动技能就绪度影响决策（自己+队友的 active 技能）
# 数据依赖：ball.active_skill_data/ball_damage、player.stamina/skill_cooldowns
# 日后优化点：
#   - 局势因子可加入"分差"（落后方进攻权重提升）
#   - 效用公式系数可按难度 profile 化（当前写在函数内）
# ============================================================================

## 外场AI主决策（替代内场思维，基于态势效用计算）
func _decide_penalty_move(ap: Dictionary) -> void:
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var my_pos: Vector2 = p.global_position

	# 每决策周期计算一次态势因子（省性能，够用）
	var situation: Dictionary = _evaluate_situation(ap)

	# === ① 持球：效用计算选 PASS 还是 ATTACK ===
	if p.is_carrying_ball:
		ap.total_carry_time += profile.think_interval
		# 观察期未满：在外场内游走寻找机会
		ap.hold_timer += profile.think_interval
		if ap.hold_timer < ap.hold_duration and ap.total_carry_time < profile.max_carry_time:
			# 确定性骰子（02纪律补漏 2026-09-28）：外场游走方向改 _dodge_roll 范式——
			# 原 randf_range 消耗全局随机流（顺序耦合：任一处增删 randf 都改他人结果）；
			# 骰子输入=character_id 哈希+游走档位（hold_timer 量化），同场面恒同方向
			var wander_step: int = int(ap.hold_timer / maxf(profile.think_interval, 0.01))
			var wander_angle: float = _dodge_roll(hash(str(p.character_id) + "_wander"), wander_step) * TAU
			var wander_dir: Vector2 = Vector2.from_angle(wander_angle)
			ap.state = State.PENALTY_MOVE
			ap.target_pos = _clamp_to_outer_field(my_pos + wander_dir * 50.0, team)
			return

		# 效用计算：pass_utility vs shoot_utility
		var carry_util: Dictionary = _utility_carrying(ap, situation)
		if carry_util.pass_score >= carry_util.shoot_score:
			# PASS：传内场队友（外场互转概率低，_eval_best_pass 内部已修正）
			var pass_result: Dictionary = _eval_best_pass(ap)
			var pass_target: CharacterBody2D = pass_result.get("target") as CharacterBody2D if pass_result.has("target") else null
			if pass_target:
				ap.state = State.PASS
				ap.target_pos = pass_target.global_position
			else:
				# 无可传目标：退化为 ATTACK 朝内场对方
				ap.state = State.ATTACK
				ap.target_pos = _nearest_inner_enemy_pos(ap)
		else:
			# ATTACK：投内场对方（球员自己留外场，目标点=敌人位置）
			ap.state = State.ATTACK
			ap.target_pos = _nearest_inner_enemy_pos(ap)
		return

	# === 无球 ===
	var ball_pos: Vector2 = ball_node.global_position
	var ball_active: bool = ball_node.is_active

	# === ①.5 队友传球优先识别（2026-06-17：修复外场接不到队友传球）===
	# 决竞球场景：内场队友主动传球给外场队友是合法战术（守转攻/二次进攻）
	# 原bug：传球方向偏垂直时 ball_dir.x<0.3 不触发"飞向外场"判定，
	#        或 catch_util≤0 误判危险球拒接→飞到脸上也躲开
	# 修复：只要 attacker_player 是同队队友 + 球朝我附近飞→直接 READY_CATCH
	#       （物理层 _on_body_entered 同队碰球即接住，只需 AI 摆出接球姿态）
	if ball_active and ball_node.attacker_player:
		var passer: CharacterBody2D = ball_node.attacker_player
		if passer.team == team and passer != p:
			# 球朝我方向飞（球→我 的向量与球飞行方向同向）或球已在我附近
			var to_me: Vector2 = p.global_position - ball_pos
			var ball_dir_vec: Vector2 = ball_node.ball_direction
			var approaching: bool = false
			if ball_dir_vec != Vector2.ZERO and to_me != Vector2.ZERO:
				approaching = ball_dir_vec.dot(to_me.normalized()) > 0.3
			var ball_near_me: bool = to_me.length() < 200.0
			if approaching or ball_near_me:
				ap.state = State.READY_CATCH
				ap.target_pos = p.global_position  # 原地接球，不预测落点（防跑过头）
				if p.has_method("enter_catch_state"):
					p.enter_catch_state()
				return

	# === ② 球激活飞向外场→先评估球威胁，再判定接不接 ===
	if ball_active:
		var threat: float = _eval_ball_threat(ap)
		var catch_util: float = _utility_catch(ap, situation, threat, ball_pos)
		# 球的方向是否指向我方外场（预判会进来）
		var ball_to_outer: bool = _is_ball_heading_to_outer(team)
		if ball_to_outer and catch_util > 0.0:
			# 安全球 + 飞向外场→预判落点待接
			var intercept_pos: Vector2 = _predict_outer_intercept_pos(ap)
			ap.state = State.READY_CATCH
			ap.target_pos = intercept_pos
			if p.has_method("enter_catch_state"):
				p.enter_catch_state()
			return
		elif ball_to_outer and catch_util <= 0.0:
			# 危险球→拒绝接，转跑位让位（不浪费体力/不被击倒）
			_move_to_outer_hold(ap, situation)
			return
		# 球不飞向外场→继续往下走

	# === ③ 球在外场（落地/持球者在外场）→评估接不接 ===
	var ball_in_outer: bool = _is_pos_in_outer(ball_pos, team)
	if ball_in_outer and not ball_node.owner_player:
		var threat2: float = _eval_ball_threat(ap)
		var catch_util2: float = _utility_catch(ap, situation, threat2, ball_pos)
		if catch_util2 > 0.0 and _am_i_closest_in_outer(ap, ball_pos):
			# 安全球 + 我是外场最近者→追球（仅在外场内）
			ap.state = State.PENALTY_MOVE
			ap.target_pos = _clamp_to_outer_field(ball_pos, team)
		else:
			_move_to_outer_hold(ap, situation)
		return

	# === ④ 无球跑位（球不在外场）→按球权+团队策略 ===
	_move_to_outer_hold(ap, situation)


## 外场无球跑位（按球权归属 + 团队策略动态站边，不再用固定 outer_base）
func _move_to_outer_hold(ap: Dictionary, situation: Dictionary) -> void:
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var ball_owner_team: String = _get_ball_owner_team()
	var base_x_inner: float = 400.0   # 靠近内场边（接应用）
	var base_x_deep: float = 460.0    # 退守外场深处
	var base_x_mid: float = 430.0     # 待机位
	if team == "b":
		base_x_inner = -400.0
		base_x_deep = -460.0
		base_x_mid = -430.0

	# 主球权状态决定站位区域
	var hold_x: float = base_x_mid
	if ball_owner_team == team:
		# 我方持球→靠近内场边接应（准备接回传）
		hold_x = base_x_inner
	elif ball_owner_team != "" and ball_owner_team != team:
		# 对方持球→按团队策略：defensive 退守，其他观察
		if profile.team_strategy_name == "defensive":
			hold_x = base_x_deep
		else:
			hold_x = base_x_mid

	# y 偏移按角色（防御/辅助保持宽度，主攻中）
	var hold_y: float = 0.0
	match profile.role:
		"defender":
			hold_y = 0.0
		"supporter":
			hold_y = 100.0 if (ap.index % 2 == 0) else -100.0
		_:
			hold_y = 0.0

	var smart_pos: Vector2 = Vector2(hold_x, hold_y)
	var random_offset: Vector2 = Vector2(randf_range(-30.0, 30.0), randf_range(-40.0, 40.0))

	# 避让玩家控制球员（外场空间小不挡路）
	var p: CharacterBody2D = ap.player
	if input_manager and input_manager.controlled_player:
		var ctrl_p: CharacterBody2D = input_manager.controlled_player
		if ctrl_p.team == team and ctrl_p != p:
			var to_ctrl: Vector2 = ctrl_p.global_position - smart_pos
			if to_ctrl.length() < 80.0 and to_ctrl.length() > 0.0:
				smart_pos -= to_ctrl.normalized() * (80.0 - to_ctrl.length()) * 0.8

	ap.state = State.PENALTY_MOVE
	ap.target_pos = _clamp_to_outer_field(smart_pos + random_offset, team)


# ============================================================================
# 【态势感知系统】返回全局动态因子字典（内外场可共用）
# ============================================================================

func _evaluate_situation(ap: Dictionary) -> Dictionary:
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var s: Dictionary = {}

	# 因子1：比赛进度 0~1（上半场0~0.5，下半场0.5~1）
	var total_time: float = 600.0  # FIRST_HALF+SECOND_HALF（P1方案A：读真实时长避免 sim 缩短后失真）
	if GameManager:
		total_time = GameManager.get_first_half_duration() + GameManager.get_second_half_duration()
	var elapsed: float = 0.0
	if GameManager:
		elapsed = (GameManager.FIRST_HALF_DURATION + GameManager.SECOND_HALF_DURATION) - maxf(GameManager.match_time, 0.0)
		if GameManager.match_phase == GameManager.MatchPhase.FIRST_HALF:
			elapsed = GameManager.FIRST_HALF_DURATION - maxf(GameManager.match_time, 0.0)
	s["match_progress"] = clampf(elapsed / total_time, 0.0, 1.0)

	# 因子2：自身体力健康度（按比赛进度预留）
	var my_stam_ratio: float = p.stamina / p.max_stamina if p.max_stamina > 0.0 else 0.0
	var reserve: float = (1.0 - s.match_progress) * 0.3  # 后半段预留30%
	s["my_stamina_health"] = clampf(my_stam_ratio - reserve, -0.5, 1.0)

	# 因子3：球权价值 0~1
	s["possession_value"] = _eval_possession_value(ap)

	# 因子4：队友状态（仅算内场存活）
	s["team_state"] = _eval_team_state(team)

	# 因子5：对手状态
	s["enemy_state"] = _eval_team_state("b" if team == "a" else "a")

	# 因子6：主动技能就绪度（自己+内场队友的 active 技能）
	s["active_skill_ready"] = _eval_active_skill_ready(ap)

	return s


## 球权价值：己方控球多→接球意愿低，对方控球→急需夺回
func _eval_possession_value(ap: Dictionary) -> float:
	var team: String = ap.team
	if not ball_node:
		return 0.5
	# 球有人持
	if ball_node.owner_player:
		if ball_node.owner_player.team != team:
			return 0.9  # 对方持球→急需夺回
		else:
			return 0.3  # 己方持球→不缺球权
	# 球飞行中：按攻击者归属
	if ball_node.attacker_player:
		if ball_node.attacker_player.team != team:
			return 0.8
		else:
			return 0.5
	# 球完全无人持→看半场人数优势
	var my_count: int = _count_alive_in_inner(team)
	var enemy_count: int = _count_alive_in_inner("b" if team == "a" else "a")
	if my_count > enemy_count:
		return 0.9
	elif my_count < enemy_count:
		return 0.5
	return 0.7


## 队伍状态：内场存活球员平均体力比 × (1 - 被击败人数*0.2)
func _eval_team_state(team: String) -> float:
	var players: Array = ai_players
	var total_stam: float = 0.0
	var alive_inner: int = 0
	var defeated: int = 0
	for ap in players:
		if ap.team != team:
			continue
		if not _is_valid(ap):
			continue
		if ap.player.is_defeated or ap.player.is_penalized:
			defeated += 1
			continue
		total_stam += ap.player.stamina / ap.player.max_stamina if ap.player.max_stamina > 0.0 else 0.0
		alive_inner += 1
	if alive_inner == 0:
		return 0.1
	var avg: float = total_stam / float(alive_inner)
	return clampf(avg * (1.0 - defeated * 0.2), 0.0, 1.0)


## 主动技能就绪度：自己+内场队友的 active 技能冷却全0的比例
func _eval_active_skill_ready(ap: Dictionary) -> float:
	var team: String = ap.team
	var total_active: int = 0
	var ready_active: int = 0
	for entry in ai_players:
		if entry.team != team:
			continue
		if not _is_valid(entry):
			continue
		if entry.player.is_defeated or entry.player.is_penalized:
			continue
		for sid in entry.player.equipped_skills:
			var sk: Dictionary = DataManager.get_skill_by_id(str(sid))
			if str(sk.get("type", "active")) != "active":
				continue
			total_active += 1
			var cd: float = entry.player.skill_cooldowns.get(str(sid), 0.0)
			if cd <= 0.0:
				ready_active += 1
	if total_active == 0:
		return 0.5
	return float(ready_active) / float(total_active)


# ============================================================================
# 【效用计算函数】
# ============================================================================

## Response Curve：把 0~1 的因子过曲线，让决策更拟人（P1，参考 Dave Mark Utility AI）
## 决竞球场景：线性加权会让对手残血 50%→60% 和 90%→100% 反应一样，不像真人
## 过曲线后，特定阈值才有明显变化（如对手残血到 70% 才开始猛攻）
## linear=线性 / logistic=S形（中段急升，适合有阈值的因子）/
## exp=凸（越高越极端，无饱和，适合“越好越极端”）/ inv_log=反S（高忽略低急升）
func _curve(x: float, type: String, k: float = 1.0) -> float:
	x = clampf(x, 0.0, 1.0)
	match type:
		"logistic":
			# S形：x=0.5时y=0.5，k越大越陡；低值压低、高值拉高、中段急转
			return 1.0 / (1.0 + exp(-k * (x - 0.5) * 8.0))
		"exp":
			# 凸：y=x²，高值变化快、低值平缓（无上端饱和）
			return x * x
		"inv_log":
			# 反S：高值压低、低值拉高（用于“领先松懈”等反向场景）
			return 1.0 - 1.0 / (1.0 + exp(-k * (x - 0.5) * 8.0))
		_:  # linear 默认
			return x


## 持球效用：返回 {pass_score, shoot_score}，极端情况允许个人反超团队
## P1：situation 因子过 Response Curve + 系数从 profile 读（原魔法数字 50/60/30/40/20）
func _utility_carrying(ap: Dictionary, situation: Dictionary) -> Dictionary:
	var profile: AIProfile = ap.profile
	var boost: float = profile.outer_personal_boost  # 外场增益
	var k: float = profile.curve_k

	# 因子过曲线（enemy_state 用 logistic：对手残血到阈值才影响决策）
	var team_factor: float = situation.get("team_state", 0.5)  # 队友状态保持线性
	var enemy_factor: float = _curve(situation.get("enemy_state", 0.5), profile.curve_enemy_state, k)
	var skill_factor: float = situation.get("active_skill_ready", 0.5)  # 技能就绪保持线性

	var pass_score: float = float(profile.weight_pass)
	pass_score += team_factor * profile.util_pass_team_w      # 队友强→多传
	pass_score += enemy_factor * profile.util_pass_enemy_w    # 对手弱→少传直接打
	pass_score += skill_factor * profile.util_pass_skill_w    # 技能好→配合

	var shoot_score: float = float(profile.weight_shoot)
	shoot_score += enemy_factor * profile.util_shoot_enemy_w  # 对手弱→猛打
	shoot_score += team_factor * profile.util_shoot_team_w    # 队友强→传给他们

	# 个人策略加权（外场增益放大，允许反超）
	match profile.player_strategy_name:
		"breakthrough":
			shoot_score += 30.0 * boost
		"passing":
			pass_score += 30.0 * boost
		"defense":
			pass_score += 20.0 * boost  # 防守反击偏稳传

	return {"pass_score": pass_score, "shoot_score": shoot_score}


## 接球效用：< 0 拒绝接球（体力撑不住/球威胁大/球权本在己方）
## P1：因子过曲线 + 系数从 profile 读
func _utility_catch(ap: Dictionary, situation: Dictionary, ball_threat: float, _ball_pos: Vector2) -> float:
	var profile: AIProfile = ap.profile
	var k: float = profile.curve_k
	var util: float = 0.0

	# 因子过曲线
	var possession_factor: float = situation.get("possession_value", 0.5)  # 球权价值保持线性
	var stamina_factor: float = _curve(situation.get("my_stamina_health", 0.5), profile.curve_stamina, k)
	var threat_factor: float = _curve(ball_threat, profile.curve_threat, k)

	util += possession_factor * profile.util_catch_possession_w  # 球权价值（急需夺回→积极接）
	util += stamina_factor * profile.util_catch_stamina_w        # 体力撑得住
	util += threat_factor * profile.util_catch_threat_w          # 球威胁（技能/伤害，负值）
	# 角色加分：防御/辅助主动接，主攻看个人策略
	match profile.role:
		"defender", "supporter":
			util += 30.0
		"attacker":
			if profile.player_strategy_name == "breakthrough":
				util += 10.0
	return util


## 球的威胁评估：伤害占体力比 + 主动技能加成 + 投球者归属
func _eval_ball_threat(ap: Dictionary) -> float:
	if not ball_node:
		return 0.2
	var p: CharacterBody2D = ap.player
	var dmg_ratio: float = 0.0
	if p.max_stamina > 0.0:
		dmg_ratio = ball_node.ball_damage / p.max_stamina
	var threat: float = clampf(dmg_ratio, 0.0, 1.0)
	# 球带主动技能→更危险
	if ball_node.active_skill_data.size() > 0:
		threat += 0.3
	# 投球者是对方→更危险
	if ball_node.attacker_player and ball_node.attacker_player.team != ap.team:
		threat += 0.2
	return clampf(threat, 0.0, 1.0)


# ============================================================================
# 【外场辅助判定函数】
# ============================================================================

## 球的方向是否指向我方外场（不再用距离判据）
func _is_ball_heading_to_outer(team: String) -> bool:
	if not ball_node or not ball_node.is_active:
		return false
	var ball_dir: Vector2 = ball_node.ball_direction
	if ball_dir == Vector2.ZERO:
		return false
	# 队A外场在右(x>0)，球向右飞→指向队A外场；队B同理
	if team == "a":
		return ball_dir.x > 0.3
	else:
		return ball_dir.x < -0.3


## 预判球进入外场的接球点（沿球方向投到外场边界内侧）
func _predict_outer_intercept_pos(ap: Dictionary) -> Vector2:
	var team: String = ap.team
	var my_pos: Vector2 = ap.player.global_position
	if not ball_node or not ball_node.is_active:
		return my_pos
	var ball_pos: Vector2 = ball_node.global_position
	var ball_dir: Vector2 = ball_node.ball_direction
	if ball_dir == Vector2.ZERO:
		return my_pos
	# 沿球方向推进，找第一个落在外场内的点
	for i in range(20):
		var pred: Vector2 = ball_pos + ball_dir * (i * 30.0)
		if _is_pos_in_outer(pred, team):
			return _clamp_to_outer_field(pred, team)
		if abs(pred.x) > 600.0 or abs(pred.y) > 400.0:
			break
	return my_pos


## 坐标是否在我方外场矩形内
func _is_pos_in_outer(pos: Vector2, team: String) -> bool:
	# 13号走位消费（第二真相合一，2026-09-28）：原简化包围盒（x∈[250,510]全高325）把凹口带
	# （x∈[250,380],|y|<260=内场）误判为外场——流放球员被凹口内场球诱离外场（外场绕远/卡驻，
	# 诊断套件 D1~D3 实证）。改权威单源：knowledge_zone_of 凹字形语义（main+上下臂）。
	return FieldZoneScript.knowledge_zone_of(pos, team).begins_with("outer")


## 我是外场内距球最近者（只在同队外场球员中比）
func _am_i_closest_in_outer(ap: Dictionary, ball_pos: Vector2) -> bool:
	var my_dist: float = ap.player.global_position.distance_to(ball_pos)
	for other in ai_players:
		if other.team != ap.team or other.player == ap.player:
			continue
		if not _is_valid(other):
			continue
		if not other.player.is_penalized:
			continue  # 只和同样在外场的队友比
		if other.player.global_position.distance_to(ball_pos) < my_dist:
			return false
	return true


## 球权归属队伍（""=无人持）
func _get_ball_owner_team() -> String:
	if not ball_node:
		return ""
	if ball_node.owner_player:
		return ball_node.owner_player.team
	if ball_node.attacker_player:
		return ball_node.attacker_player.team
	return ""


## 内场存活球员数（外场/被击败不算）
func _count_alive_in_inner(team: String) -> int:
	var n: int = 0
	for ap in ai_players:
		if ap.team != team:
			continue
		if not _is_valid(ap):
			continue
		if not ap.player.is_defeated and not ap.player.is_penalized:
			n += 1
	return n


## 内场最近敌方位置（外场投球目标，找不到则朝内场中心）
func _nearest_inner_enemy_pos(ap: Dictionary) -> Vector2:
	var nearest: CharacterBody2D = _find_nearest_enemy(ap)
	if nearest and is_instance_valid(nearest):
		return nearest.global_position
	# 无目标→朝内场中心（确保球回内场，不是撞外场墙）
	return Vector2(-190.0, 0.0) if ap.team == "a" else Vector2(190.0, 0.0)


# ==============================
# ===== 行动评分 ================
# ==============================

func _eval_best_pass(ap: Dictionary) -> Dictionary:
	"""评估最佳传球目标,返回 {target, score}"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var goal: Vector2 = SIDE_ANCHOR_A if team == "a" else SIDE_ANCHOR_B
	var forward: Vector2 = Vector2(1, 0) if team == "a" else Vector2(-1, 0)
	var best: CharacterBody2D = null
	var best_score: float = -INF

	# 获取感知到的队友
	var known_teammates: Array[Dictionary] = _get_known_teammates(ap)

	for tm_info in known_teammates:
		var tm: CharacterBody2D = tm_info["ref"]
		var tm_pos: Vector2 = tm_info["pos"]  # 可能带偏差的已知位置
		var dist: float = p.global_position.distance_to(tm_pos)

		if dist < 40.0 or dist > profile.pass_range:
			continue

		var score: float = 0.0

		# 1) 目标离对方球门越近越好
		var tm_goal_dist: float = tm_pos.distance_to(goal)
		score += (300.0 - tm_goal_dist) * 0.1

		# 2) 目标附近有无敌人(用感知数据)
		var tm_has_enemy: bool = false
		var known_enemies: Array[Dictionary] = _get_known_enemies(ap)
		for e_info in known_enemies:
			if tm_pos.distance_to(e_info["pos"]) < 80.0:
				tm_has_enemy = true
				break
		if not tm_has_enemy:
			score += 30.0
		else:
			score -= 20.0

		# 3) 传球方向偏好
		var to_tm: Vector2 = (tm_pos - p.global_position).normalized()
		if profile.prefer_forward_pass:
			score += forward.dot(to_tm) * 20.0
		else:
			score += abs(forward.dot(to_tm)) * 5.0

		# 4) 距离适中
		if dist > profile.prefer_distance_min and dist < profile.prefer_distance_max:
			score += 15.0
		elif dist < 80.0:
			score -= 10.0

		# 5) 不要传给刚传过来的人
		if ball_node and ball_node.attacker_player == tm:
			score -= 25.0

		# 6) 通信消息影响:传球给我 / 别传球
		if battle_manager and battle_manager.comm_system:
			score += battle_manager.comm_system.get_pass_to_me_bonus(tm)
			if battle_manager.comm_system.is_dont_pass_active(tm):
				score -= 30.0  # 有人喊了"别传"

		# 7) 【外场互转 2026-06-15】目标也在外场→动态减分（顺应场上变化）
		# 默认低概率：-60；但内场全被击败/内场全超出传球范围时回补（必须外场互转）
		if tm.is_penalized:
			var inner_alive: int = _count_alive_in_inner(team)
			var inner_reachable: bool = false
			for other_info in known_teammates:
				var other_tm: CharacterBody2D = other_info["ref"]
				if other_tm == tm or other_tm.is_penalized:
					continue
				if p.global_position.distance_to(other_info["pos"]) <= profile.pass_range:
					inner_reachable = true
					break
			if inner_alive == 0:
				score += 100.0   # 内场全灭→必须外场互转
			elif not inner_reachable:
				score += 50.0    # 内场传不到→退而求其次
			else:
				score -= 60.0    # 默认低概率（有内场选项时优先内场）

		if score > best_score:
			best_score = score
			best = tm

	if best:
		return {"target": best, "score": best_score}
	return {}


func _eval_shoot(ap: Dictionary, target: CharacterBody2D, dist_to_goal: float) -> float:
	"""评估投球攻击评分"""
	if not target:
		return -INF

	var p: CharacterBody2D = ap.player
	var dist: float = p.global_position.distance_to(target.global_position)
	var score: float = 0.0

	# 距离评分（鼓励AI主动投球，远距离也有价值）
	if dist < 150.0:
		score += 45.0  # 近距离高价值
	elif dist < 250.0:
		score += 30.0
	elif dist < 350.0:
		score += 20.0
	else:
		score += 10.0  # 远距离也能打

	# 目标状态评分
	if not target.is_ready_to_catch:
		score += 25.0  # 目标没防备，更好打
	else:
		score -= 10.0  # 目标在待接球，有韧性减伤风险

	# 接近中线时投球更有价值（不能再带球了）
	if dist_to_goal < 200.0:
		score += 15.0

	# 角色修正：主攻手投球加分
	match ap.profile.role:
		"attacker":
			score += 10.0  # 主攻手更敢投
		"defender":
			score -= 5.0   # 防御手不太投

	return score


func _eval_dribble(ap: Dictionary, dist_to_goal: float, enemy_near: bool) -> float:
	"""评估带球推进评分"""
	var score: float = 10.0

	if dist_to_goal > 200.0:
		score += 15.0

	if not enemy_near:
		score += 20.0
	else:
		score -= 15.0

	return score


# ============================================================================
# 【P0 Steering 避障工具函数 2026-06-17】
# 借鉴 GDQuest godot-steering-ai-framework（GSAISeparation/GSAIAvoidCollisions），
# 结合决竞球规则改造：
#   - 内/外场分离力不同（外场狭小，需更强排斥防卡死）
#   - 仅对队友施分离力（敌人是攻击目标，不能排斥开）
#   - 带球状态额外做碰撞预测绕行（避开截球敌人）
# ============================================================================

## 计算分离力（排斥向量）：内场弱、外场强，仅施于队友
## 参考 GSAISeparation._report_neighbor：strength = decay_coeff / distance²（反平方）
func _calc_separation(ap: Dictionary) -> Vector2:
	var p: CharacterBody2D = ap.player
	var profile: AIProfile = ap.profile
	var penalized: bool = _is_penalized(ap)
	# 内场弱、外场强（外场狭小需强力排斥）
	var coeff: float = profile.separation_outer if penalized else profile.separation_inner
	var radius: float = profile.separation_radius
	var radius_sq: float = radius * radius
	var sep := Vector2.ZERO
	for other in ai_players:
		if other.player == p or not _is_valid(other):
			continue
		# 仅对同队队友施分离力（敌人是攻击目标，不能排斥）
		if other.team != ap.team:
			continue
		var to_me: Vector2 = p.global_position - other.player.global_position
		var d_sq: float = to_me.length_squared()
		if d_sq >= radius_sq or d_sq < 1.0:
			continue  # 超出感知半径 / 重叠异常跳过
		# 反平方衰减：越近排斥越强
		var strength: float = coeff / d_sq
		sep += to_me.normalized() * strength
	# 封顶：避免极端情况加速度炸裂
	return sep.limit_length(profile.speed_move * 1.5)


## Q14-A（0928-11 批，主人令）：AI 墙体滑行绕行——探到前方 AI 墙 → 保留推进+朝最近墙端
## 侧向偏置（发球/走位自动寻新路径）。数据源=obstacle_manager.obstacles 权威清单；
## 判定纯几何（确定无随机）；无墙/无管理器 fail-open=原速度
func _calc_wall_slide(ap: Dictionary, base_vel: Vector2) -> Vector2:
	var p: CharacterBody2D = ap.player
	if base_vel.length_squared() < 1.0:
		return base_vel
	var tree_ref := p.get_tree()
	if tree_ref == null:
		return base_vel
	var manager = tree_ref.get_first_node_in_group("obstacle_managers")
	if manager == null:
		return base_vel
	var walls = manager.get("obstacles")
	if walls == null or (walls as Array).is_empty():
		return base_vel
	var probe: Vector2 = p.global_position + base_vel.normalized() * 120.0
	for w in walls:
		if w == null or not is_instance_valid(w):
			continue
		var w_pos: Vector2 = w.global_position
		var w_size: Vector2 = _wall_size_of(w)
		if w_size == Vector2.ZERO:
			continue
		var hw: float = w_size.x * 0.5 + 8.0
		var hh: float = w_size.y * 0.5 + 8.0
		if absf(probe.x - w_pos.x) < hw and absf(probe.y - w_pos.y) < hh:
			# 朝短轴（墙端）绕行：保留原推进分量 + 0.8 倍侧向分量
			var my: Vector2 = p.global_position
			# 绕行端=墙长轴两端（横墙走左右端=轴向x；纵墙走上下端=轴向y）
			if w_size.x >= w_size.y:
				var end_x: float = w_pos.x + (w_size.x * 0.5 + 14.0) * (1.0 if my.x >= w_pos.x else -1.0)
				return Vector2(signf(end_x - my.x) * absf(base_vel.length()) * 0.8, base_vel.y).limit_length(base_vel.length())
			else:
				var end_y: float = w_pos.y + (w_size.y * 0.5 + 14.0) * (1.0 if my.y >= w_pos.y else -1.0)
				return Vector2(base_vel.x, signf(end_y - my.y) * absf(base_vel.length()) * 0.8).limit_length(base_vel.length())
	return base_vel


## 墙体尺寸读取：CollisionShape2D.shape.size 优先，缓存字段兜底（fail=ZERO 跳过）
func _wall_size_of(w: Node) -> Vector2:
	for child in w.get_children():
		if child is CollisionShape2D and child.shape is RectangleShape2D:
			return (child.shape as RectangleShape2D).size
	var cw = w.get("_cached_width")
	var ch = w.get("_cached_height")
	if cw != null and ch != null:
		return Vector2(float(cw), float(ch))
	return Vector2.ZERO


## 带球碰撞预测绕行：预测前方 avoid_lookahead 秒会撞到的敌人，提前偏转
## 参考 GSAIAvoidCollisions：计算 time_to_collision，加侧向避让力
func _calc_avoid_velocity(ap: Dictionary, base_vel: Vector2) -> Vector2:
	var p: CharacterBody2D = ap.player
	var profile: AIProfile = ap.profile
	var lookahead: float = profile.avoid_lookahead
	var my_speed: float = base_vel.length()
	if my_speed < 1.0:
		return base_vel
	# 预测前方位置
	var future_pos: Vector2 = p.global_position + base_vel * lookahead
	var avoid := Vector2.ZERO
	for other in ai_players:
		if other.player == p or not _is_valid(other):
			continue
		var enemy: CharacterBody2D = other.player
		# 敌人提前预测（包括对手）
		var enemy_future: Vector2 = enemy.global_position
		if other.team != ap.team and enemy.velocity:
			enemy_future = enemy.global_position + enemy.velocity * lookahead
		var to_enemy: Vector2 = enemy_future - future_pos
		var d_sq: float = to_enemy.length_squared()
		# 预测点距敌人 < 50 像素 → 需避让
		if d_sq < 50.0 * 50.0 and d_sq > 1.0:
			# 侧向避让：取 base_vel 的垂直方向（哪侧更远走哪侧）
			var perp: Vector2 = Vector2(-base_vel.y, base_vel.x).normalized()
			var side_dot: float = perp.dot(to_enemy)
			if side_dot > 0.0:
				perp = -perp  # 选远离敌人的一侧
			avoid += perp * my_speed * 0.6
	return (base_vel + avoid).limit_length(my_speed)


## 应用分离力到速度（通用：所有 _move 移动分支可调用）
## 仅在非击退/非僵直/非接球状态下叠加
func _apply_steering(ap: Dictionary, base_velocity: Vector2, use_avoid: bool = false) -> Vector2:
	# 应用速度buff（buff系统对AI也生效：最终速度 = 基础 × buff倍率 + buff固定值）
	var p: CharacterBody2D = ap.player
	var base_speed: float = base_velocity.length()
	var buffed_speed: float = p._get_effective_value("speed", base_speed)
	var buffed_velocity: Vector2 = base_velocity
	if base_speed > 1.0:
		buffed_velocity = base_velocity.normalized() * buffed_speed
	
	var sep := _calc_separation(ap)
	var vel := buffed_velocity + sep
	# 带球时额外做碰撞预测绕行
	if use_avoid and ap.player.is_carrying_ball:
		vel = _calc_avoid_velocity(ap, vel)
	# Q14-A（0928-11 批）：墙体滑行绕行——探到前方 AI 墙→朝最近墙端偏置（发球/走位寻新路径）
	vel = _calc_wall_slide(ap, vel)
	# 保持原速度上限（不超速）
	var max_speed: float = buffed_velocity.length()
	if max_speed > 1.0:
		vel = vel.limit_length(max_speed)
	return vel

# ==============================
# ===== 移动执行 ================
# ==============================

func _move(ap: Dictionary, delta: float) -> void:
	var p: CharacterBody2D = ap.player

	# 击退中：不覆盖velocity，只执行move_and_slide
	if p._knockback_timer > 0.0:
		p.move_and_slide()
		return

	# 记录 last_state 供 Hysteresis 防抖用（P0）
	var _prev_state: int = ap.state

	# 僵直中：无法移动
	if p._stagger_timer > 0.0:
		p.velocity = Vector2.ZERO
		p.move_and_slide()
		return

	var profile: AIProfile = ap.profile
	# 目标位置先限制到合法范围
	var raw_target: Vector2 = ap.target_pos
	var target: Vector2
	if _is_penalized(ap):
		target = _clamp_to_outer_field(raw_target, ap.team)
	else:
		target = _clamp_to_half_field(raw_target, ap.team)
	ap.target_pos = target  # 回写合法化的目标
	var dist: float = p.global_position.distance_to(target)
	var arrive: float = profile.arrive_threshold

	match ap.state:
		State.IDLE:
			p.velocity = Vector2.ZERO

		State.CHASE_BALL, State.GOTO_BALL:
			if dist < arrive:
				_try_pickup_ball(ap)
				# 2026-06-20：追到目标但球被敌人拿着（clamp后够不到对方半场的敌人）
				# → 立即放弃追球转防守回阵型位，不再磁铁吸中线
				# 修复菲菲压发球线：追→pickup失败空转→重决策又追→死循环
				if ball_node.owner_player and ball_node.owner_player != p:
					ap.state = State.DEFEND
					ap.target_pos = _get_formation_hold_pos(ap)
				p.velocity = Vector2.ZERO
			else:
				p.velocity = _apply_steering(ap, (target - p.global_position).normalized() * profile.speed_chase)
				p.move_and_slide()

		State.DRIBBLE:
			if not p.is_carrying_ball:
				ap.state = State.IDLE
				ap.total_carry_time = 0.0
				return

			# 卡住检测
			var current_pos: Vector2 = p.global_position
			var moved_distance: float = current_pos.distance_to(ap.get("last_pos", Vector2.ZERO))
			ap.last_pos = current_pos

			if moved_distance < 2.0 and dist > arrive:
				ap.stuck_timer = ap.get("stuck_timer", 0.0) + delta
			else:
				ap.stuck_timer = 0.0

			if ap.get("stuck_timer", 0.0) > 1.0:
				_report_stuck(ap, p, "带球")  # P4 口径修正：单次被堵=正常避障不计，反复才计
				print("[AI] %s 卡住,改变策略" % _pname(p))
				var fwd: Vector2 = Vector2(1, 0) if ap.team == "a" else Vector2(-1, 0)
				var midline_x: float = -10.0 if ap.team == "a" else 10.0
				var at_boundary: bool = abs(current_pos.x - midline_x) < 30.0

				if at_boundary:
					# 贴中线卡死 → 强制投球（不再尝试移动）
					var shoot_target: CharacterBody2D = _find_nearest_enemy(ap)
					if shoot_target:
						ap.state = State.ATTACK
						ap.target_pos = shoot_target.global_position
					else:
						ap.state = State.ATTACK
						ap.target_pos = current_pos + fwd * 300.0
						print("[AI] %s 贴中线卡死，强制投球" % _pname(p))
					ap.stuck_timer = 0.0
				else:
					# 非中线卡死 → 尝试传球或换方向
					var pass_result: Dictionary = _eval_best_pass(ap)
					var pass_target: CharacterBody2D = pass_result.get("target") as CharacterBody2D if pass_result.has("target") else null
					if pass_target:
						ap.state = State.PASS
						ap.target_pos = pass_target.global_position
					else:
						var new_target: Vector2 = _clamp_forward_to_boundary(current_pos + fwd * 100.0 + Vector2(randf_range(-50.0, 50.0), randf_range(-80.0, 80.0)), ap.team, fwd)
						# P0 Hysteresis：新目标距当前位置太近→跳过，避免抽搂（用 profile 字段）
						if new_target.distance_to(current_pos) < profile.stuck_redecide_margin:
							var shoot_target2: CharacterBody2D = _find_nearest_enemy(ap)
							if shoot_target2:
								ap.state = State.ATTACK
								ap.target_pos = shoot_target2.global_position
							else:
								ap.state = State.ATTACK
								ap.target_pos = current_pos + fwd * 300.0
						else:
							ap.target_pos = new_target
					ap.stuck_timer = 0.0

			if dist < arrive:
				ap.hold_timer = 0.0
				ap.hold_duration = randf_range(profile.hold_duration_min, profile.hold_duration_max)
				p.velocity = Vector2.ZERO
				_force_redecide_if_at_boundary(ap)
			else:
				# P0：带球时启用碰撞预测绕行 + 队友分离力，避免被堵卡死
				p.velocity = _apply_steering(ap, (target - p.global_position).normalized() * profile.speed_dribble, true)
				p.move_and_slide()

		State.ATTACK:
			if p.is_carrying_ball:
				_do_shoot(ap)
				ap.total_carry_time = 0.0
			else:
				ap.state = State.IDLE

		State.PASS:
			if p.is_carrying_ball:
				_do_pass(ap)
				ap.total_carry_time = 0.0
			else:
				ap.state = State.IDLE

		State.DEFEND:
			if dist < maxf(arrive, profile.idle_arrive_snap):
				p.velocity = Vector2.ZERO
				# 到达后不再强制重决策（微动待机有自己的换位节奏）
			else:
				p.velocity = _apply_steering(ap, (target - p.global_position).normalized() * profile.speed_move)
				p.move_and_slide()

		State.SUPPORT:
			if dist < maxf(arrive, profile.idle_arrive_snap):
				p.velocity = Vector2.ZERO
			else:
				p.velocity = _apply_steering(ap, (target - p.global_position).normalized() * profile.speed_move)
				p.move_and_slide()

		State.PENALTY_MOVE:
			# 【卡死检测 2026-06-15】外场空间小易被隔离墙/队友挡，卡住则换镜像位
			var pm_current_pos: Vector2 = p.global_position
			var pm_moved: float = pm_current_pos.distance_to(ap.get("last_pos", Vector2.ZERO))
			ap.last_pos = pm_current_pos
			if pm_moved < 2.0 and dist > arrive:
				ap.stuck_timer = ap.get("stuck_timer", 0.0) + delta
			else:
				ap.stuck_timer = 0.0
			if ap.get("stuck_timer", 0.0) > 1.0:
				_report_stuck(ap, p, "外场")  # P4 口径修正：单次被堵=正常避障不计，反复才计
				# 外场卡住→切换到 y 镜像待机位（避开当前阻挡物）
				var hold_x: float = 430.0 if ap.team == "a" else -430.0
				var mirror_y: float = -pm_current_pos.y
				var candidate: Vector2 = _clamp_to_outer_field(Vector2(hold_x, mirror_y + randf_range(-60.0, 60.0)), ap.team)
				# P0 Hysteresis：新位置距当前位置必须 > margin，否则保持原状（避免镜像抽搂）
				if candidate.distance_to(pm_current_pos) > profile.stuck_redecide_margin:
					ap.target_pos = candidate
					print("[AI] %s 外场卡住,切镜像位" % _pname(p))
				ap.stuck_timer = 0.0
			if dist < arrive:
				p.velocity = Vector2.ZERO
				if randf() < 0.05:
					var base_pos: Vector2 = Vector2(450.0, 0.0) if ap.team == "a" else Vector2(-450.0, 0.0)
					var random_offset: Vector2 = Vector2(randf_range(-80.0, 80.0), randf_range(-120.0, 120.0))
					ap.target_pos = _clamp_to_outer_field(base_pos + random_offset, ap.team)
			else:
				var move_dir: Vector2 = (target - p.global_position).normalized()
				# 外场AI避让玩家控制球员
				if input_manager and input_manager.controlled_player:
					var ctrl_p: CharacterBody2D = input_manager.controlled_player
					if ctrl_p.team == ap.team and ctrl_p != p:
						var to_ctrl: Vector2 = ctrl_p.global_position - p.global_position
						var ctrl_dist: float = to_ctrl.length()
						if ctrl_dist < 70.0 and ctrl_dist > 0.0:
							# 玩家太近：添加避让力（反向推开）
							var avoid_dir: Vector2 = -to_ctrl.normalized()
							var avoid_strength: float = (70.0 - ctrl_dist) / 70.0  # 越近越强
							move_dir = (move_dir + avoid_dir * avoid_strength * 2.0).normalized()
				p.velocity = _apply_steering(ap, move_dir * profile.speed_move)
				p.move_and_slide()

		State.READY_CATCH:
			p.velocity = Vector2.ZERO
			if not ball_node.is_active or ball_node.owner_player:
				ap.state = State.IDLE
				if p.has_method("exit_catch_state"):
					p.exit_catch_state()

	_clamp_player_position(p)


## P4 存量卡死口径修正（docs/待修问题提示词.md P4·假设C，2026-09-24 主人授权"验证并保证通过"）：
## 取证 51 场：卡死触发 100% 为"外场被堵 1s 切镜像位/带球被堵换策略"的单次正常避障（全部正常打完）。
## 新口径：同一球员 10s 内【首次】被堵=正常避障只打印；【10s 内反复触发】=僵持倾向才计入卡死硬指标
## （真僵死会 1s+ 间隔连续触发→第 2 次即被计入，硬规则仍能抓住）。
func _report_stuck(ap: Dictionary, p: CharacterBody2D, kind: String) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	var last: float = float(ap.get("last_stuck_report_time", -1.0e9))
	var last_pos: Vector2 = ap.get("last_stuck_report_pos", Vector2.INF)
	var pos: Vector2 = p.global_position
	var repeat := is_repeat_stuck(last, now, last_pos, pos)
	ap["last_stuck_report_time"] = now
	ap["last_stuck_report_pos"] = pos
	if repeat and match_stats:
		match_stats.record_stuck(ap.team)
		print("[AI] %s %s卡住(10s内同位反复,僵持倾向)→计入卡死指标" % [_pname(p), kind])


## 纯函数（可单测）：真僵死判定=10s 内反复触发（真僵死≈每 1.0~1.2s 重复，10s 窗口 10 倍裕量）
## 且卡在原地点附近（<40px——换了位置的被堵=流动性对抗，极端团灭乱战实证：seed2 39s/256 击中局
## 与 seed2/seed7 高干扰局均为跨位置再堵，非原地楔死）
static func is_repeat_stuck(last_time: float, now: float, last_pos: Vector2, pos: Vector2) -> bool:
	if last_time <= -1.0e8 or (now - last_time) > 10.0:
		return false
	if last_pos == Vector2.INF:
		return false
	return last_pos.distance_to(pos) < 40.0


# ==============================
# ===== 传球和投球 ==============
# ==============================

func _do_pass(ap: Dictionary) -> void:
	var p: CharacterBody2D = ap.player
	if not p.is_carrying_ball or not ball_node:
		return

	var target_pos: Vector2 = ap.target_pos
	var direction: Vector2 = (target_pos - p.global_position).normalized()

	# 传球方向偏差
	var error: float = ap.profile.pass_angle_error
	if error > 0:
		direction = direction.rotated(deg_to_rad(randf_range(-error, error)))

	var distance: float = p.global_position.distance_to(target_pos)

	p.set_carrying_ball(false)
	if not _gate_shoot_ok(p):
		# 36号S3：发球开关关——拦截本次传球（持球在手，不下发 launch）
		print("[AI] %s 发球开关关：持球不出手" % _pname(p))
		return
	ball_node.launch(p.global_position, direction, p._get_effective_value("attack", p.attack_power) * 0.5, distance + 80.0, p, [] as Array[Dictionary])

	ap.state = State.DEFEND
	ap.target_pos = ap.home_pos
	print("[AI] %s 传球!" % _pname(p))


func _do_shoot(ap: Dictionary) -> void:
	var p: CharacterBody2D = ap.player
	if not p.is_carrying_ball or not ball_node:
		return

	var my_pos: Vector2 = p.global_position
	var shoot_dir: Vector2
	var shoot_dist: float = 500.0  # 默认飞行距离
	var target_pos: Vector2

	# E9 瞄准修复：优先瞄准最近存活敌人（旧逻辑瞄"阵型位"=朝无人区投球）
	var nearest_enemy: CharacterBody2D = null
	var nearest_d := INF
	var enemy_team := "b" if p.team == "a" else "a"
	for e in ball_node._get_all_players_array():
		if e == null or not is_instance_valid(e) or not (e is CharacterBody2D):
			continue
		if e.team != enemy_team or e.is_defeated:
			continue
		var d: float = my_pos.distance_to(e.global_position)
		if d < nearest_d:
			nearest_d = d
			nearest_enemy = e

	if nearest_enemy != null:
		# 瞄准最近敌人（带目标移动预判：按球速/距离提前一个身位）
		var aim_pos: Vector2 = nearest_enemy.global_position
		if ball_node and ball_node.has_method("get_base_ball_speed"):
			var fly_t: float = nearest_d / maxf(nearest_enemy.get_base_ball_speed(), 100.0)
			aim_pos += nearest_enemy.velocity * fly_t * 0.6  # 60%预判系数
		target_pos = aim_pos
	else:
		# 无敌人存活：朝对方核心区投
		target_pos = Vector2(-190.0, 0.0) if p.team == "a" else Vector2(190.0, 0.0)

	var to_target: Vector2 = target_pos - my_pos
	shoot_dir = to_target.normalized()
	shoot_dist = clampf(to_target.length() + 80.0, 200.0, 600.0)

	# 投球方向偏差
	var error: float = ap.profile.shoot_angle_error
	if error > 0:
		shoot_dir = shoot_dir.rotated(deg_to_rad(randf_range(-error, error)))

	p.set_carrying_ball(false)
	if not _gate_shoot_ok(p):
		# 36号S3：发球开关关——拦截本次投球（持球在手，不下发 launch）
		print("[AI] %s 发球开关关：持球不出手" % _pname(p))
		return
	ball_node.launch(p.global_position, shoot_dir, p._get_effective_value("attack", p.attack_power), shoot_dist, p, [] as Array[Dictionary])

	ap.state = State.DEFEND
	ap.target_pos = ap.home_pos
	print("[AI] %s 投球! 目标距离=%.0f 飞行距离=%.0f" % [_pname(p), my_pos.distance_to(target_pos), shoot_dist])


func _try_pickup_ball(ap: Dictionary) -> void:
	if not ball_node:
		return
	if ball_node.is_active:
		return
	if ball_node.owner_player:
		return
	ball_node.return_to_player(ap.player)
	ap.hold_timer = 0.0
	ap.hold_duration = randf_range(ap.profile.hold_duration_min, ap.profile.hold_duration_max)
	ap.total_carry_time = 0.0
	ap.stuck_timer = 0.0
	ap.last_pos = ap.player.global_position


func _get_formation_hold_pos(ap: Dictionary) -> Vector2:
	"""获取阵型站位（防守时保持站位用）"""
	var team: String = ap.team
	var profile: AIProfile = ap.profile

	# 获取阵型偏移
	var formation: Dictionary = AIProfile.get_formation_positions(profile.team_strategy_name)
	var role_name: String = profile.role
	var formation_pos: Vector2 = formation.get(role_name, Vector2.ZERO)
	if team == "b":
		formation_pos.x = -formation_pos.x

	# 己方半场中心 + 阵型偏移
	var half_center: Vector2 = Vector2(-190.0, 0.0) if team == "a" else Vector2(190.0, 0.0)
	var base_pos: Vector2 = half_center + formation_pos

	# 球位置微弱吸引（防守时只微微偏向球的方向，受formation_priority抑制）
	var ball_pos: Vector2 = ball_node.global_position
	var ball_in_my_half: bool = (team == "a" and ball_pos.x < 0) or (team == "b" and ball_pos.x > 0)
	if ball_in_my_half:
		var pull_strength: float = 20.0 * profile.ball_attract_weight * (1.0 - profile.formation_priority)
		var ball_pull: Vector2 = (ball_pos - base_pos).normalized() * pull_strength
		base_pos += ball_pull

	return _clamp_to_half_field(base_pos, team)


func _clamp_to_hold_range(ap: Dictionary, target_pos: Vector2, range_radius: float) -> Vector2:
	"""将目标位置限制在以阵型基准位为中心的活动范围内（解决乱跑/卡中线）"""
	var formation_base: Vector2 = _get_formation_hold_pos(ap)
	var to_target: Vector2 = target_pos - formation_base
	var dist: float = to_target.length()
	if dist > range_radius and dist > 0.0:
		return formation_base + to_target.normalized() * range_radius
	return target_pos


func _get_current_hold_range(ap: Dictionary) -> float:
	"""根据当前场上局势获取活动半径"""
	var profile: AIProfile = ap.profile
	if not ball_node:
		return profile.hold_range
	if ball_node.owner_player:
		if ball_node.owner_player.team == ap.team:
			return profile.hold_range_teammate_ball
		else:
			return profile.hold_range_enemy_ball
	return profile.hold_range


## 微动待机：球不在飞行时，无球球员在阵型基准位附近做小幅偏移
## 解决"每帧重算目标导致往复抽搐"问题：偏移点有持久性，到达后静止等待
func _get_idle_drift_pos(ap: Dictionary) -> Vector2:
	"""获取微动待机位置（阵型基准位 + 持久随机偏移）"""
	var profile: AIProfile = ap.profile
	var formation_base: Vector2 = _get_formation_hold_pos(ap)

	# 如果半径为0，完全静止
	if profile.idle_drift_radius <= 0.0:
		return formation_base

	# 检查是否需要换新偏移点
	var need_new_drift: bool = false
	if not ap.has("idle_drift_pos"):
		need_new_drift = true
	else:
		ap["idle_drift_timer"] = ap.get("idle_drift_timer", 0.0) + profile.think_interval
		if ap["idle_drift_timer"] >= profile.idle_drift_interval:
			need_new_drift = true

	if need_new_drift:
		# 在阵型位附近生成新的随机偏移点
		var angle: float = randf() * TAU
		var r: float = randf() * profile.idle_drift_radius
		ap["idle_drift_pos"] = formation_base + Vector2(cos(angle), sin(angle)) * r
		ap["idle_drift_timer"] = 0.0

	return ap["idle_drift_pos"]


func _am_i_closest_to_pos(ap: Dictionary, team: String, target_pos: Vector2) -> bool:
	"""判断自己是否是己方离目标位置最近的AI球员"""
	var my_pos: Vector2 = ap.player.global_position
	var my_dist: float = my_pos.distance_to(target_pos)
	for other in ai_players:
		if other.team != team:
			continue
		if other.player == ap.player:
			continue
		if not _is_valid(other):
			continue
		var other_dist: float = other.player.global_position.distance_to(target_pos)
		if other_dist < my_dist:
			return false
	return true


# ==============================
# ===== 阵型跑位系统 ============
# ==============================

func _get_smart_support_pos(ap: Dictionary) -> Vector2:
	"""基于阵型模板的智能跑位"""
	var p: CharacterBody2D = ap.player
	var team: String = ap.team
	var profile: AIProfile = ap.profile
	var my_pos: Vector2 = p.global_position
	var ball_pos: Vector2 = ball_node.global_position

	# 获取阵型位置（相对偏移）
	var formation: Dictionary = AIProfile.get_formation_positions(profile.team_strategy_name)
	var role_name: String = profile.role
	var formation_pos: Vector2 = formation.get(role_name, Vector2.ZERO)

	# 队B的阵型x坐标取反
	if team == "b":
		formation_pos.x = -formation_pos.x

	# 己方半场中心
	var half_center: Vector2 = Vector2(-190.0, 0.0) if team == "a" else Vector2(190.0, 0.0)
	var base_pos: Vector2 = half_center + formation_pos

	# 球位置吸引（球在己方半场时被吸引，球在对方半场时微微靠近中线）
	var ball_in_my_half: bool = (team == "a" and ball_pos.x < 0) or (team == "b" and ball_pos.x > 0)
	if ball_in_my_half:
		var ball_pull: Vector2 = (ball_pos - base_pos).normalized() * 40.0 * profile.ball_attract_weight
		base_pos += ball_pull
	else:
		# 球在对方半场时，微微向中线靠近（准备接应）
		var midline_pull: Vector2 = Vector2(20.0, 0.0) if team == "a" else Vector2(-20.0, 0.0)
		base_pos += midline_pull

	# 队友散开力
	var spread_offset: Vector2 = Vector2.ZERO
	for other in ai_players:
		if other.team != team:
			continue
		if other.player == p:
			continue
		if not _is_valid(other):
			continue
		var other_pos: Vector2 = other.player.global_position
		var d: float = my_pos.distance_to(other_pos)
		if d < 120.0 and d > 0.0:
			spread_offset += (my_pos - other_pos).normalized() * (120.0 - d) * 0.6 * profile.spread_force

	base_pos += spread_offset

	# clamp到半场内
	return _clamp_to_half_field(base_pos, team)


# ==============================
# ===== 辅助函数 ================
# ==============================

func _should_enter_catch_state(ap: Dictionary, ball_pos: Vector2, ball_dir: Vector2) -> bool:
	"""判断是否应该进入待接球防御状态"""
	var p: CharacterBody2D = ap.player
	var my_pos: Vector2 = p.global_position
	var dist_to_ball: float = my_pos.distance_to(ball_pos)

	if dist_to_ball > ap.profile.vision_range * 0.6:
		return false

	if not ball_node.is_active:
		return false

	# 球来自敌队才需要防御
	var ball_from_enemy: bool = false
	if ball_node.attacker_player:
		ball_from_enemy = ball_node.attacker_player.team != ap.team
	if not ball_from_enemy:
		return false

	# 检查球是否在视野内
	if not _is_in_field_of_view(ap, ball_pos):
		# 球不在视野内,但如果很近也能感知(本能反应)
		if dist_to_ball > 80.0:
			return false

	var ball_to_me: Vector2 = my_pos - ball_pos
	var ball_to_me_dir: Vector2 = ball_to_me.normalized()
	var dot_product: float = ball_dir.dot(ball_to_me_dir)

	if dot_product > 0.5:
		return true

	return false


# ============================================================================
# 【中线抢球分工优化 2026-06-15】
# 背景：球落在中线(x≈0)时，两队最近球员判定都该追→挤到同一点→物理碰撞
#       推搡→抢到球又被碰掉→死循环抽搐。
# 设计原则（6大原则之行为/战术原则）：
#   1. 职责分工：防御手守转攻第一点 > 辅助手 > 主攻手（保留前压威胁）
#   2. 让位原则：球飞向对方或对手更近→放弃前压，保持防守站位
#   3. 球权确定：让位后由调用方_decide自动走_decide_off_ball_role防守站位
# 日后优化点：
#   - 可加入球飞行方向(ball_direction)精确预判"飞向对方"
#   - ENEMY_ADVANTAGE_DIST阈值可按难度/平衡性调整
# ============================================================================

## 内场中线抢球的职责优先级（数值越小越优先抢球）
const ROLE_CHASE_PRIORITY: Dictionary = {
	"defender": 0,   # 防御手最优先（最靠后，守转攻抢第一点）
	"supporter": 1,  # 辅助手次之
	"attacker": 2,   # 主攻手最后（保留前压进攻威胁，不回撤抢球）
}

## 对方距离优势阈值：对方最近者比我近超过此值→球权倾向对方→我放弃
const ENEMY_ADVANTAGE_DIST: float = 60.0


## 预测球的落点（2026-06-19：简单版，只处理直线轨迹）
## 非飞行状态或非直线轨迹 → 返回当前位置
func _predict_ball_landing_simple() -> Vector2:
	if ball_node == null:
		return Vector2.ZERO

	# 非飞行状态，直接返回当前位置
	if not ball_node.is_active:
		return ball_node.global_position

	# 只处理直线轨迹
	if ball_node.trajectory_type != "straight":
		return ball_node.global_position

	# 计算剩余飞行距离
	var remaining_distance = ball_node.max_flight_distance - ball_node.flight_distance

	# 落点 = 当前位置 + 飞行方向 * 剩余距离
	return ball_node.global_position + ball_node.ball_direction * remaining_distance


## 球是否在己方可达的半场范围内（2026-06-17：避免追到对方半场球时被中线 clamp 卡死）
## 2026-06-19：飞行中基于落点判断，落地基于当前位置判断（解决球飞行中跨半场导致的状态横跳）
## 决竞球规则：球员不能过中线，追对方半场的球→目标被clamp到中线→够不到→卡线
## 球在己方半场（含中线）才值得主动追；对方半场的球交给接球状态处理
func _ball_in_reachable_half(ball_pos: Vector2, team: String) -> bool:
	# 飞行中：用落点判断
	if ball_node.is_active:
		var landing_pos = _predict_ball_landing_simple()
		if team == "a":
			return landing_pos.x <= 0.0  # 队A可达中线及左侧己方半场
		else:
			return landing_pos.x >= 0.0  # 队B可达中线及右侧己方半场
	# 落地：用当前位置判断
	else:
		if team == "a":
			return ball_pos.x <= 0.0
		else:
			return ball_pos.x >= 0.0


## 判断我是否应该去抢球（含职责分工 + 让位原则）
func _am_i_closest_to_ball(ap: Dictionary, team: String) -> bool:
	var p: CharacterBody2D = ap.player
	var ball_pos: Vector2 = ball_node.global_position
	var my_dist: float = p.global_position.distance_to(ball_pos)
	var my_priority: int = ROLE_CHASE_PRIORITY.get(ap.profile.role, 1)

	# === 1. 同队职责优先级判定（2026-06-17 加强：按职责分工，不看抢球范围）===
	# 决竞球规则：主攻手(priority=2)不该亲自回撤抢球，球应来自防御手/辅助手传球
	# 只要更高优先级队友(数值更小)有效存活且在内场→我让位
	# 原bug：仅当队友在aggro_range内才让位→发球时队友站位靠后→主攻手自己抢球
	for other in ai_players:
		if other.team != team:
			continue
		if other.player == p:
			continue
		if not _is_valid(other):
			continue
		# 队友被击败/外场惩罚→视为不可用，不据此让位（让主攻手能补位）
		if other.player.is_defeated or other.player.is_penalized:
			continue
		var other_priority: int = ROLE_CHASE_PRIORITY.get(other.profile.role, 1)
		if other_priority < my_priority:
			return false  # 更高优先级队友在场，我让位（职责分工优先，不看距离）

	# === 2. 同职责比距离（原逻辑保留）===
	# 同优先级队友中，我必须是最近的才去抢
	for other in ai_players:
		if other.team != team:
			continue
		if other.player == p:
			continue
		if not _is_valid(other):
			continue
		var other_priority: int = ROLE_CHASE_PRIORITY.get(other.profile.role, 1)
		if other_priority == my_priority:
			if other.player.global_position.distance_to(ball_pos) < my_dist:
				return false  # 同级队友更近，我让位

	# === 3. 对方优势判定（球权倾向对方→放弃前压，转防守站位）===
	# 找对方最近者。若对方明显比我近(优势>阈值)→球权将稳定在对方
	# →我前压无意义且会造成挤兑，返回false走_decide_off_ball_role防守
	var best_enemy_dist: float = INF
	for other in ai_players:
		if other.team == team:
			continue
		if not _is_valid(other):
			continue
		var ed: float = other.player.global_position.distance_to(ball_pos)
		if ed < best_enemy_dist:
			best_enemy_dist = ed
	if best_enemy_dist < my_dist - ENEMY_ADVANTAGE_DIST:
		return false  # 球权倾向对方，我放弃抢球转防守站位

	return true


func _find_nearest_enemy(ap: Dictionary) -> CharacterBody2D:
	"""基于感知系统找最近敌人，视野外全局兜底"""
	# 弱点:predictable_target
	if ap.profile.weakness == "predictable_target":
		var last: CharacterBody2D = ap.last_shoot_target
		if last and is_instance_valid(last) and not last.is_defeated:
			if randf() < 0.7:
				return last

	# 优先：视野感知内的敌人
	var known_enemies: Array[Dictionary] = _get_known_enemies(ap)
	var nearest: CharacterBody2D = null
	var nearest_dist: float = INF
	var my_pos: Vector2 = ap.player.global_position

	for e in known_enemies:
		var dist: float = my_pos.distance_to(e["pos"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = e["ref"]

	if nearest:
		ap.last_shoot_target = nearest
		return nearest

	# 兜底：视野内没有敌人，从全局找最近的活跃敌人
	var enemy_team: String = "b" if ap.team == "a" else "a"
	for other_ap in ai_players:
		if other_ap.team != enemy_team:
			continue
		var other: CharacterBody2D = other_ap.player
		if not other or not is_instance_valid(other):
			continue
		if other.is_defeated:
			continue
		var dist: float = my_pos.distance_to(other.global_position)
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = other

	if nearest:
		ap.last_shoot_target = nearest
	return nearest


func _has_visible_enemy_nearby(ap: Dictionary, range_val: float) -> bool:
	"""基于感知系统判断是否有可见敌人在范围内（近距离兜底）"""
	var known_enemies: Array[Dictionary] = _get_known_enemies(ap)
	var my_pos: Vector2 = ap.player.global_position
	for e in known_enemies:
		if my_pos.distance_to(e["pos"]) < range_val:
			return true
	# 兜底：近距离内一定能感知到敌人（贴脸了还不知道就太假了）
	var enemy_team: String = "b" if ap.team == "a" else "a"
	for other_ap in ai_players:
		if other_ap.team != enemy_team:
			continue
		var other: CharacterBody2D = other_ap.player
		if not other or not is_instance_valid(other) or other.is_defeated or other.is_penalized:
			continue
		if my_pos.distance_to(other.global_position) < range_val:
			return true
	return false


func _clamp_to_field(pos: Vector2) -> Vector2:
	return Vector2(
		clampf(pos.x, FIELD_X_MIN, FIELD_X_MAX),
		clampf(pos.y, FIELD_Y_MIN, FIELD_Y_MAX)
	)


func _clamp_to_half_field(pos: Vector2, team: String) -> Vector2:
	"""限制在己方半场内(目标位置合法化,避免死循环)"""
	var x_min: float = FIELD_X_MIN
	var x_max: float = FIELD_X_MAX
	if team == "a":
		x_max = -10.0  # 队A不超过中线左侧10px
	elif team == "b":
		x_min = 10.0   # 队B不超过中线右侧10px
	return Vector2(
		clampf(pos.x, x_min, x_max),
		clampf(pos.y, FIELD_Y_MIN, FIELD_Y_MAX)
	)


func _clamp_forward_to_boundary(pos: Vector2, team: String, forward: Vector2, margin: float = 30.0) -> Vector2:
	"""将目标位置限制在半场内，如果目标越界则转为横向移动（不压回原地）"""
	var midline_x: float = -10.0 if team == "a" else 10.0
	var clamped: Vector2 = _clamp_to_half_field(pos, team)

	# 如果clamp后x坐标被截断（说明向前移动越过了中线）
	if abs(clamped.x - pos.x) > 5.0:
		# 不压回边界，改为横向拉开
		var lateral: Vector2 = Vector2(forward.y, -forward.x)  # 垂直于forward
		var side: float = 1.0 if (randi() % 2 == 0) else -1.0
		clamped = Vector2(
			midline_x - sign(forward.x) * margin,  # 离中线margin px纵深
			pos.y + lateral.y * side * 60.0
		)
		clamped = _clamp_to_half_field(clamped, team)

	return clamped


func _force_redecide_if_at_boundary(ap: Dictionary) -> void:
	"""到达目标位置后，如果贴中线则强制立即重新决策"""
	var p: CharacterBody2D = ap.player
	var midline_x: float = -10.0 if ap.team == "a" else 10.0
	if abs(p.global_position.x - midline_x) < 30.0:
		# 贴中线，下帧立即重新决策
		ap.think_timer = ap.profile.think_interval


func _clamp_to_outer_field(pos: Vector2, team: String) -> Vector2:
	"""将目标位置限制在凹字形外场内，避免落入臂间缺口(内场)"""
	var result := _clamp_to_outer_field_impl(pos, team)
	return result


func _clamp_to_outer_field_impl(pos: Vector2, team: String) -> Vector2:
	if team == "a":
		var cx: float = clampf(pos.x, RIGHT_OUTER_X_MIN, RIGHT_OUTER_X_MAX)
		var cy: float = clampf(pos.y, RIGHT_OUTER_Y_MIN, RIGHT_OUTER_Y_MAX)
		# 检查是否落入缺口(臂x区间 × 内场y区间)
		if cx >= RIGHT_ARM_X_MIN and cx <= RIGHT_ARM_X_MAX and cy > GAP_Y_MIN and cy < GAP_Y_MAX:
			# 推到缺口最近的边界：主体侧(x=380+) 或 臂y边界
			var dist_to_body: float = RIGHT_ARM_X_MAX - cx  # 到主体的距离
			var dist_to_top: float = cy - GAP_Y_MIN  # 到上臂的距离
			var dist_to_bot: float = GAP_Y_MAX - cy  # 到下臂的距离
			if dist_to_body <= dist_to_top and dist_to_body <= dist_to_bot:
				cx = RIGHT_ARM_X_MAX + 1.0  # 推入主体
			elif dist_to_top <= dist_to_bot:
				cy = GAP_Y_MIN  # 推入上臂
			else:
				cy = GAP_Y_MAX  # 推入下臂
		return Vector2(cx, cy)
	else:
		var cx: float = clampf(pos.x, LEFT_OUTER_X_MIN, LEFT_OUTER_X_MAX)
		var cy: float = clampf(pos.y, LEFT_OUTER_Y_MIN, LEFT_OUTER_Y_MAX)
		# 检查是否落入缺口
		if cx >= LEFT_ARM_X_MIN and cx <= LEFT_ARM_X_MAX and cy > GAP_Y_MIN and cy < GAP_Y_MAX:
			var dist_to_body: float = cx - LEFT_ARM_X_MIN  # 到主体的距离
			var dist_to_top: float = cy - GAP_Y_MIN
			var dist_to_bot: float = GAP_Y_MAX - cy
			if dist_to_body <= dist_to_top and dist_to_body <= dist_to_bot:
				cx = LEFT_ARM_X_MIN - 1.0  # 推入主体
			elif dist_to_top <= dist_to_bot:
				cy = GAP_Y_MIN  # 推入上臂
			else:
				cy = GAP_Y_MAX  # 推入下臂
		return Vector2(cx, cy)


func _clamp_player_position(p: CharacterBody2D) -> void:
	var pos: Vector2 = p.global_position
	var clamped: Vector2

	var penalized_val = p.get("is_penalized")
	var is_penalized: bool = penalized_val != null and penalized_val

	if is_penalized:
		# 使用凹字形感知的外场钳制
		clamped = _clamp_to_outer_field(pos, p.team)
	else:
		clamped = Vector2(
			clampf(pos.x, FIELD_X_MIN, FIELD_X_MAX),
			clampf(pos.y, FIELD_Y_MIN, FIELD_Y_MAX)
		)
		if p.team == "a" and pos.x > 0:
			clamped.x = 0.0
		elif p.team == "b" and pos.x < 0:
			clamped.x = 0.0

	if pos != clamped:
		p.global_position = clamped
		p.velocity = Vector2.ZERO


func _pname(p: CharacterBody2D) -> String:
	if p.char_data and p.char_data.has("name"):
		return str(p.char_data.name)
	return "Player"


# ==============================
# ===== 公开接口 ================
# ==============================

func update_player_profile(player_index: int, profile: AIProfile) -> void:
	"""更新指定球员的AI配置（含速度重算）"""
	for ap in ai_players:
		if ap.team == "a" and ap.index == player_index:
			var base_speed: float = ap.player.speed
			profile.speed_chase = base_speed * profile.speed_chase_mult
			profile.speed_dribble = base_speed * profile.speed_dribble_mult
			profile.speed_move = base_speed * profile.speed_move_mult
			ap.profile = profile
			print("[AI] 队A位置%d profile已更新 角色=%s 策略=%s chase=%.0f" % [player_index, profile.role, profile.team_strategy_name, profile.speed_chase])
			return


## 刷新所有AI球员的速度profile（player.speed变化后调用，比如换装备/吃食物后）
func refresh_all_speeds() -> void:
	for ap in ai_players:
		var base_speed: float = ap.player.speed
		var profile: AIProfile = ap.profile
		profile.speed_chase = base_speed * profile.speed_chase_mult
		profile.speed_dribble = base_speed * profile.speed_dribble_mult
		profile.speed_move = base_speed * profile.speed_move_mult
	print("[AI] 所有球员速度profile已刷新")


func get_player_profile(player_index: int) -> AIProfile:
	"""获取指定球员的AI配置"""
	for ap in ai_players:
		if ap.team == "a" and ap.index == player_index:
			return ap.profile
	return null
