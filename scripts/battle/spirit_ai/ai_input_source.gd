class_name SpiritAIInputSource
extends RefCounted
## 波C AI虚拟操作者（03主题③方案a定案）：AI 产生与玩家等价的操作意图（方向/确认时机），
## 经 skill_state_manager 同一套激活状态机推进——禁旁路直调技能释放入口。
## 职责边界：本文件=意图生成器+应用器（操球窗口交付）；接入技能AI决策管理器归集成窗口
## 接线工单（接线前生产路径零调用，主游戏行为=现状）。
## 纪律：禁随机流/不稳定标识/直连决策管理器感知数据（一律 ctx）；操作时机用决策周期
## 计数（02工单骰子范式），禁墙钟；缩进 Tab。

## 同键再按最小间隔（决策周期数）：0.5s/周期 × 2 = 1.0s > 300ms 双击窗，
## 防操控族高频再按误触发状态机双击自动释放语义（确定性节流，无状态）
const PRESS_COOLDOWN_CYCLES := 2

## operation_mode 合法词表（与 primitives_c.gd 的 OPERATION_MODES 保持一致，套件断言两表恒同；
## 本地副本避免跨文件 class_name 引用——新脚本类名未进全局缓存时按名引用会解析失败）
const OPERATION_MODES: Array[String] = ["none", "steer", "midfly"]

## recall 时机常量（04矩阵波C行"操作余量"判定，保守取值可调）
const RECALL_FAR_DISTANCE := 350.0   # 球离投掷者超过此距离 → 回收保球权
const RECALL_ENEMY_NEAR_RADIUS := 120.0  # 敌距球小于此半径 → 回收防截

## 生成操控族操作意图（激活期每决策周期调用；注入族/未知一律 none=AUTO 语义零操作）
## ctx = {
##   "player": CharacterBody2D,      # 施法者（AI 球员）
##   "ball_position": Vector2,       # 本方飞行球位置（操控族必需，缺省 fail-closed）
##   "ball_velocity": Vector2,       # 球速度向量（boost 朝向判定用）
##   "enemy_goal": Vector2,          # 敌方球门（steer 进攻向/boost 朝向优先源）
##   "visible_enemies": Array,       # FOV 内敌人引用列表（manager 算好，禁自算感知）
## }
## 返回 {"op": "none"|"steer"|"midfly", "aim_direction": Vector2,
##       "should_press": bool, "reason": String}
static func generate_operation_intent(descriptor: Dictionary, sad: Dictionary, ctx: Dictionary) -> Dictionary:
	var none_intent: Dictionary = {"op": "none", "aim_direction": Vector2.ZERO, "should_press": false, "reason": ""}
	if descriptor.is_empty():
		none_intent["reason"] = "empty_descriptor"
		return none_intent
	var mode := str(descriptor.get("operation_mode", "none"))
	if not OPERATION_MODES.has(mode):
		none_intent["reason"] = "unknown_mode"
		return none_intent
	match mode:
		"none":
			# 注入族：投前一次性注入，AUTO 直调语义（现状保留），激活期零操作
			none_intent["reason"] = "inject_auto"
			return none_intent
		"steer":
			# OP_STEER 激活窗：AI 转向意图=玩家鼠标等价物
			return {"op": "steer", "aim_direction": _compute_steer_aim(ctx), "should_press": false, "reason": "steer_window"}
		"midfly":
			# OP_MIDFLY 飞行中干预：同键再按（公开入口），时机策略按 op_policy 分发
			return _compute_midfly_intent(descriptor, sad, ctx, none_intent)
	none_intent["reason"] = "unreachable_mode"
	return none_intent


## 应用操作意图：把生成意图经 skill_state_manager 公开入口推进（同一激活状态机）。
## state_manager 用松类型+has_method 守卫（fail-closed：旧状态机无 AI 口时静默不操作）。
## slot：操控族技能槽位（midfly 再按需定位 RELEASING 态技能，由接线方传入；steer 不用）
## 返回是否产生了实际操作。
static func apply_operation(intent: Dictionary, state_manager: Variant, player_id: int, caster: Node, slot: int = -1) -> bool:
	if intent.is_empty() or caster == null or not is_instance_valid(caster):
		return false
	var op := str(intent.get("op", "none"))
	match op:
		"steer":
			var aim: Vector2 = intent.get("aim_direction", Vector2.ZERO)
			if aim == Vector2.ZERO:
				return false  # 零向量=不干预（球走直线，registry：AI路径退化为直线）
			# 球侧消费口与条件同 input_manager.inject_steer_to_ball（玩家等价路径）
			var ball = caster.get("ball_ref")
			if ball == null or not is_instance_valid(ball):
				return false
			if not bool(ball.get("is_active")) or not bool(ball.get("_manual_active")):
				return false
			if not ball.has_method("manual_steer"):
				return false
			if state_manager != null and state_manager.has_method("set_ai_aim"):
				state_manager.set_ai_aim(player_id, aim)
			ball.manual_steer(aim)
			return true
		"midfly":
			if not bool(intent.get("should_press", false)):
				return false
			if state_manager == null or slot < 0:
				return false
			if not state_manager.has_method("on_skill_key_pressed"):
				return false
			# RELEASING 态同键再按 → 状态机 _trigger_midfly（拉回/推进，公开入口非旁路）
			return bool(state_manager.on_skill_key_pressed(player_id, slot))
	return false


## 登记/注销 AI 输入源（接线口：集成窗口经此挂接；旧状态机无此方法时 fail-closed 返回 false）
static func attach(state_manager: Variant, player_id: int, caster: Node) -> bool:
	if state_manager == null or not state_manager.has_method("register_ai_input_source"):
		return false
	state_manager.register_ai_input_source(player_id, caster)
	return true


static func detach(state_manager: Variant, player_id: int) -> void:
	if state_manager != null and state_manager.has_method("clear_ai_input_source"):
		state_manager.clear_ai_input_source(player_id)


## ==================== 工单19任务A：激活窗 tick 接管（c 分级：STEER/MIDFLY 走操作链） ====================

## 激活窗接管（skill_state_manager._process 周期调用；provider 组装 ctx）：
## ①STEER 窗=施法者的球处于手动态（ball_mods.manual_steering 落地+begin_manual_steering 放行）
##   →生成引导意图（敌门>拦截>保持航向）→ ball.manual_steer 注入 + set_ai_aim 留档
## ②MIDFLY 窗=state machine 上下文 OP_MIDFLY（ai_activate_skill 造）+midfly_left>0
##   →时机策略（recall/boost，按激活技能 tags 判定）→公开入口同键再按
## 返回本周期动作描述（"" =无动作；观测/实证用）
static func tick_activation(state_manager: Variant, player_id: int, caster: Node, ctx: Dictionary) -> String:
	if state_manager == null or caster == null or not is_instance_valid(caster):
		return ""
	# —— STEER 激活窗：球手动态判定（球侧状态=操控窗已开的权威信号）——
	var ball = caster.get("ball_ref")
	if ball != null and is_instance_valid(ball) and bool(ball.get("is_active")) 			and bool(ball.get("_manual_active")) and ball.has_method("manual_steer"):
		var aim: Vector2 = _compute_steer_aim(ctx)
		if aim != Vector2.ZERO:
			if state_manager.has_method("set_ai_aim"):
				state_manager.set_ai_aim(player_id, aim)
			ball.manual_steer(aim)
			return "steer_inject"
		return "steer_hold"  # 零向量=保持直线（退化语义，registry：AI 路径退化直线）
	# —— MIDFLY 激活窗：state machine 上下文（ai_activate_skill 造的 OP_MIDFLY RELEASING）——
	# AI 无按键：激活上下文由本 tick 自动建立（执行层对齐——装备含 OP_MIDFLY 技+己方球在飞
	# →ai_activate_skill 造 RELEASING/midfly_left 上下文；per-ball 一次，干预完或耗尽不再重建）
	if state_manager.has_method("get_active_operation"):
		var op_ctx: Dictionary = state_manager.get_active_operation(player_id)
		if op_ctx.is_empty() and state_manager.has_method("ai_activate_skill"):
			var ball_in_flight: bool = ball != null and is_instance_valid(ball) 					and bool(ball.get("is_active")) and not bool(ball.get("_manual_active"))
			if ball_in_flight and caster.has_method("get_equipped_skills") 					and state_manager.has_method("get_operator"):
				for equipped_id in caster.get_equipped_skills():
					# 只自动激活 OP_MIDFLY 装备技（STEER 无需 state machine 上下文=球侧判定）
					if str(state_manager.get_operator(str(equipped_id))) != "OP_MIDFLY":
						continue
					if state_manager.ai_activate_skill(player_id, caster, str(equipped_id)):
						op_ctx = state_manager.get_active_operation(player_id)
						break
		if str(op_ctx.get("operator", "")) == "OP_MIDFLY":
			var left := int(op_ctx.get("midfly_left", 0))
			if left <= 0:
				return ""
			# 策略判定：激活技能 tags 带 ball_recall=recall 优先；带 ball_in_flight_boost=boost
			var policy := ""
			if state_manager.has_method("_get_skill_data"):
				var sd: Dictionary = state_manager._get_skill_data(str(op_ctx.get("skill_id", "")))
				var tags: Array = sd.get("tags", [])
				if tags.has("ball_recall"):
					policy = "recall"
				elif tags.has("ball_in_flight_boost"):
					policy = "boost"
			var intent := _midfly_intent_by_policy(policy, ctx)
			if bool(intent.get("should_press", false)):
				var slot := int(op_ctx.get("slot", 0))
				if state_manager.has_method("on_skill_key_pressed"):
					var ok: bool = bool(state_manager.on_skill_key_pressed(player_id, slot))
					return "midfly_press" if ok else "midfly_press_fail"
			return "midfly_hold"
	return ""


## ==================== 34号 S4：AI 白球指挥链（19A S5 尾款收账） ====================
## 23号二点七 AI 操控链（主人已裁，逐字）：进攻=查本队爆炸球选最优操控飞敌爆炸；
## 防守/补给=按队员需求（残血→药水/被集火→锅/无球权→烟花）；
## 场上无球=不动作等补充。走既有指令口（issue_order_at），不开新通道。
## 强化时机行：fenny_4 施放由 AI 评分通道既有覆盖（统计出手实证），指令侧无需处理。
static func tick_summon_commands(caster: Node) -> String:
	if caster == null or not is_instance_valid(caster):
		return ""
	if bool(caster.get("is_player_controlled")):
		return "hold"  # 人类施法者的球=储备听指挥（两段点击），AI 通道不碰
	var summons = caster.get("summons")
	if summons == null or not (summons is Array) or (summons as Array).is_empty():
		return "no_ball"
	var bm: Node = caster.get_parent() if caster.get_parent() != null and caster.get_parent().get("team_a_players") != null else null
	if bm == null:
		return ""
	var my_team := str(caster.get("team"))
	var enemies: Array = bm.team_b_players if my_team == "a" else bm.team_a_players
	for s in summons:
		if not is_instance_valid(s) or str(s.get("state")) != "active":
			continue
		if bool(s.get("_flying")):
			continue  # 已在执行指令（不重复下单）
		var tdef: Dictionary = s.get("_tdef") if s.get("_tdef") != null else {}
		if str(tdef.get("kind", "")) != "magic_ball":
			continue  # 鲨鱼=自主行为+触碰既有（非本链）
		# 球员个体 2 秒白球调用冷却：由召唤管理器统一记账（攻击/道具共享）；冷却内不反复试图下令/不刷拒绝日志。
		var mgr = s.get("_mgr")
		var owner_ref = s.get("owner_ref")
		if mgr != null and is_instance_valid(mgr) and is_instance_valid(owner_ref) and mgr.has_method("can_call_white_ball"):
			if not bool(mgr.can_call_white_ball(owner_ref)):
				return "white_ball_cooldown"
		var mode := str(tdef.get("on_ball", {}).get("mode", ""))
		if mode == "carry_with_ball":
			# 进攻：选最优敌（离球最近且存活）→指挥飞向其位置→飞抵触碰爆炸
			var best: Node2D = null
			var best_d: float = 1e12
			for e in enemies:
				if e == null or not is_instance_valid(e) or e.is_defeated:
					continue
				var d: float = float(e.global_position.distance_to(s.global_position))
				if d < best_d:
					best_d = d
					best = e
			if best != null:
				s.issue_order_at(best.global_position, caster)
				print("[AI] ⚪ 攻球指挥: → %s" % str(best.char_data.get("name", "?")) if best.get("char_data") != null else "[AI] ⚪ 攻球指挥: → 最近敌")
				return "ai_attack_order"
		elif mode == "grant_item":
			# 补给：最虚队友（体力比<0.65）→飞抵交付；全员健康→持有待命
			var needy: Node2D = null
			var needy_ratio: float = 0.65
			for m in (bm.team_a_players if my_team == "a" else bm.team_b_players):
				if m == null or not is_instance_valid(m) or m.is_defeated:
					continue
				var ratio: float = float(m.get("stamina")) / maxf(float(m.get("max_stamina")), 1.0)
				if ratio < needy_ratio:
					needy_ratio = ratio
					needy = m
			if needy != null:
				s.issue_order_at(needy.global_position, caster)
				print("[Summon] 🎁 AI 补球指挥: 飞向 %s 交付" % str(needy.char_data.get("name", "?")) if needy.get("char_data") != null else "[Summon] 🎁 AI 补球指挥")
				return "ai_supply_order"
	return "hold"


## midfly 时机策略（复用 12号 op_policy 判据；policy 空时两策略并测——任一满足即干预）
static func _midfly_intent_by_policy(policy: String, ctx: Dictionary) -> Dictionary:
	var none: Dictionary = {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": false, "reason": ""}
	var ball_pos: Variant = ctx.get("ball_position")
	if typeof(ball_pos) != TYPE_VECTOR2:
		none["reason"] = "no_ball_ctx"
		return none
	var player: Variant = ctx.get("player")
	if player == null or not is_instance_valid(player):
		none["reason"] = "no_player_ctx"
		return none
	var enemies := _valid_enemies(ctx)
	match policy:
		"recall":
			var ball_dist: float = (ball_pos as Vector2).distance_to(player.global_position)
			if ball_dist > RECALL_FAR_DISTANCE:
				return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "ball_far"}
			for e in enemies:
				if (e as Node2D).global_position.distance_to(ball_pos) < RECALL_ENEMY_NEAR_RADIUS:
					return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "enemy_near_ball"}
			none["reason"] = "recall_hold"
			return none
		"boost":
			var velocity: Variant = ctx.get("ball_velocity")
			if typeof(velocity) != TYPE_VECTOR2 or (velocity as Vector2).length_squared() < 1.0:
				none["reason"] = "ball_stalled"
				return none
			var enemy_goal: Variant = ctx.get("enemy_goal")
			if typeof(enemy_goal) == TYPE_VECTOR2 and (enemy_goal - ball_pos).dot(velocity) > 0.0:
				return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "toward_goal"}
			if not enemies.is_empty():
				var nearest: Node2D = _nearest_node_to(ball_pos, enemies)
				if nearest != null and (nearest.global_position - ball_pos).dot(velocity) > 0.0:
					return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "toward_enemy"}
			none["reason"] = "boost_hold"
			return none
		_:
			# 双策略并测（recall 条件或 boost 条件任一成立）
			var r: Dictionary = _midfly_intent_by_policy("recall", ctx)
			if bool(r.get("should_press", false)):
				return r
			return _midfly_intent_by_policy("boost", ctx)


## 默认感知 provider（平台实证/兜底；正式接线由 manager 单口组装换装）。
## 数据面与 input_manager 同款先例（inject_steer 读 ball_ref / _find_drag_candidate 扫名册）：
## 球位置速度=施法者 ball_ref；敌=players 组按队过滤（存活）；敌门锚=交叉布局外场锚
## （16号主人裁：a 队锚=(300,0) 在 b 半场深处，a 攻向 +x；b 队反之）
static func build_default_ctx(caster: Node) -> Dictionary:
	if caster == null or not is_instance_valid(caster):
		return {}
	var ctx: Dictionary = {"player": caster}  # 自含 player（ recall/boost 距离判定与 06§4.1 ctx 口径一致）
	var ball = caster.get("ball_ref")
	if ball != null and is_instance_valid(ball) and bool(ball.get("is_active")):
		ctx["ball_position"] = (ball as Node2D).global_position
		if ball.get("ball_direction") != null:
			var dir: Vector2 = ball.get("ball_direction")
			var speed: float = float(ball.get("speed")) if ball.get("speed") != null else 0.0
			ctx["ball_velocity"] = dir * speed
	var team := str(caster.get("team"))
	ctx["enemy_goal"] = Vector2(-300, 0) if team == "b" else Vector2(300, 0)
	var enemies: Array = []
	var tree := caster.get_tree()
	if tree != null:
		for n in tree.get_nodes_in_group("players"):
			if n != caster and is_instance_valid(n) and str(n.get("team")) != team 					and not bool(n.get("is_defeated")):
				enemies.append(n)
	ctx["visible_enemies"] = enemies
	return ctx


# ===== 私有工具（零感知直连，全部从 ctx 取；平局取遍历序首个=确定性） =====

## steer 瞄准优先级：敌门方向 > 最近敌（拦截向） > 保持当前航向 > 零向量（不干预）
static func _compute_steer_aim(ctx: Dictionary) -> Vector2:
	var ball_pos: Variant = ctx.get("ball_position")
	if typeof(ball_pos) != TYPE_VECTOR2:
		return Vector2.ZERO
	var enemy_goal: Variant = ctx.get("enemy_goal")
	if typeof(enemy_goal) == TYPE_VECTOR2:
		var to_goal: Vector2 = enemy_goal - ball_pos
		if to_goal.length_squared() > 1.0:
			return to_goal.normalized()
	var enemies: Array = _valid_enemies(ctx)
	if not enemies.is_empty():
		var nearest: Node2D = _nearest_node_to(ball_pos, enemies)
		if nearest != null:
			var to_enemy: Vector2 = nearest.global_position - ball_pos
			if to_enemy.length_squared() > 1.0:
				return to_enemy.normalized()
	var velocity: Variant = ctx.get("ball_velocity")
	if typeof(velocity) == TYPE_VECTOR2 and (velocity as Vector2).length_squared() > 1.0:
		return (velocity as Vector2).normalized()
	return Vector2.ZERO


## midfly 时机策略（Q8 ③ op_policy 分发；确定性+周期节流）
static func _compute_midfly_intent(descriptor: Dictionary, sad: Dictionary, ctx: Dictionary, none_intent: Dictionary) -> Dictionary:
	# 周期节流：exec_count 非间隔倍点不按（1.0s 间隔>双击窗，确定性无状态）
	var cycle := int(sad.get("skill_exec_count", 0))
	if cycle % PRESS_COOLDOWN_CYCLES != 0:
		none_intent["reason"] = "cadence_hold"
		return none_intent
	var policy := str(descriptor.get("op_policy", ""))
	var ball_pos: Variant = ctx.get("ball_position")
	if typeof(ball_pos) != TYPE_VECTOR2:
		none_intent["reason"] = "no_ball_ctx"
		return none_intent
	var player: Variant = ctx.get("player")
	if player == null or not is_instance_valid(player):
		none_intent["reason"] = "no_player_ctx"
		return none_intent
	var enemies: Array = _valid_enemies(ctx)
	match policy:
		"recall":
			# 回收时机=球远离投掷者 或 敌近球（防截保球权）
			var ball_dist: float = (ball_pos as Vector2).distance_to(player.global_position)
			if ball_dist > RECALL_FAR_DISTANCE:
				return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "ball_far"}
			for e in enemies:
				if (e as Node2D).global_position.distance_to(ball_pos) < RECALL_ENEMY_NEAR_RADIUS:
					return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "enemy_near_ball"}
			none_intent["reason"] = "recall_hold"
			return none_intent
		"boost":
			# 推进时机=球正朝敌门（无门信息则朝最近敌）飞行的进攻窗
			var velocity: Variant = ctx.get("ball_velocity")
			if typeof(velocity) != TYPE_VECTOR2:
				none_intent["reason"] = "no_velocity_ctx"
				return none_intent
			var vel: Vector2 = velocity
			if vel.length_squared() < 1.0:
				none_intent["reason"] = "ball_stalled"
				return none_intent
			var enemy_goal: Variant = ctx.get("enemy_goal")
			if typeof(enemy_goal) == TYPE_VECTOR2 and (enemy_goal - ball_pos).dot(vel) > 0.0:
				return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "toward_goal"}
			if not enemies.is_empty():
				var nearest: Node2D = _nearest_node_to(ball_pos, enemies)
				if nearest != null and (nearest.global_position - ball_pos).dot(vel) > 0.0:
					return {"op": "midfly", "aim_direction": Vector2.ZERO, "should_press": true, "reason": "toward_enemy"}
			none_intent["reason"] = "boost_hold"
			return none_intent
	none_intent["reason"] = "unknown_policy"
	return none_intent


static func _valid_enemies(ctx: Dictionary) -> Array:
	var enemies: Variant = ctx.get("visible_enemies", [])
	if typeof(enemies) != TYPE_ARRAY:
		return []
	var valid: Array = []
	for e in enemies as Array:
		if e != null and is_instance_valid(e) and e is Node2D:
			valid.append(e)
	return valid


static func _nearest_node_to(from: Vector2, nodes: Array) -> Node2D:
	var best: Node2D = null
	var best_d := INF
	for n in nodes:
		var d: float = from.distance_to((n as Node2D).global_position)
		if d < best_d:
			best_d = d
			best = n
	return best
