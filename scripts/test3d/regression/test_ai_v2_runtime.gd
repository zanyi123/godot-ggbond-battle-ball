extends SceneTree
## 31号工单 M1/M2 运行层回归：shadow 不改真实比赛状态、active 单一接管、人类位不碰、off 恢复。
## 运行：godot --headless --path . -s res://scripts/test3d/regression/test_ai_v2_runtime.gd

var _pass: int = 0
var _fail: int = 0
var _gm: Node
var _bm: Node


func _check(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("  PASS ", label)
	else:
		_fail += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run()


func _state_sig() -> String:
	var parts: Array = []
	for team_arr in [_bm.team_a_players, _bm.team_b_players]:
		for p in team_arr:
			parts.append("%s:%s:%s:%s:%s:%s:%s:%s" % [
				_round(p.global_position.x), _round(p.global_position.y),
				_round(p.velocity.x), _round(p.velocity.y),
				_round(p.stamina), _round(p.spirit_energy),
				str(p.is_carrying_ball), str(p.is_ready_to_catch)
			])
			parts.append(str(p.get("_status_lights").keys()))
			parts.append(str(p.get("_buffs").keys()))
			parts.append(str(p.get("_tick_effects").keys()))
			parts.append(str(p.get("skill_cooldowns")))
	var b = _bm.ball_node
	parts.append("ball:%s:%s:%s:%s:%s:%s:%s" % [
		_round(b.global_position.x), _round(b.global_position.y),
		str(b.is_active), str(b.owner_player.get_instance_id() if b.owner_player != null else 0),
		str(b.flight_seq), _round(b.ball_speed), _round(b.ball_damage)
	])
	parts.append(str(b.get("ball_mods")))
	parts.append("score:%d:%d:%s" % [int(_gm.get("score_team_a")), int(_gm.get("score_team_b")), str(_gm.get("match_time"))])
	var mgr = _bm.get("obstacle_manager")
	if mgr != null:
		parts.append("obs:%d" % int(mgr.get("obstacles").size()))
	return "|".join(parts)


func _round(v: float) -> int:
	return int(round(float(v) * 10000.0))


func _run() -> void:
	await process_frame
	await process_frame
	_gm = root.get_node("GameManager")
	_gm.set("sim_half_duration_override", 8.0)
	seed(11)
	_bm = load("res://scenes/battle/battle_arena.tscn").instantiate()
	_bm.auto_simulate = true
	_bm.sim_time_scale = 1.0
	root.add_child(_bm)
	paused = true
	var bus = get_first_node_in_group("battle_event_bus")
	if bus != null:
		bus.set("log_enabled", false)
	for i in range(6):
		await process_frame
	print("\n=== 31号 M1/M2 运行层（shadow不写 / active接管 / 人类位） ===")
	_check(bool(_bm.match_started), "R0 实际比赛已进入 match_started（暂停时钟人工步进）")
	var ai = _bm.get("ai_mgr")
	var ssm = _bm.get("skill_state_manager")
	_check(ai != null and ssm != null, "R1 AI/StateManager 均存在")
	var RT = load("res://scripts/battle/ai_core/agent_runtime.gd")
	var FieldLib = load("res://scripts/battle/ai_core/field_model.gd")
	var rt = RT.new()
	rt.initialize(ai)
	rt.set_switches({"schema_version": 1, "enabled": true, "shadow_only": true})
	# 人类控制位：priority给人类，runtime 不应纳入
	var a0 = _bm.team_a_players[0]
	var old_controlled = _bm.input_mgr.controlled_player
	_bm.input_mgr.set_controlled_player(a0)
	rt.shadow_step(1.0 / 60.0)
	_check(not rt.agents.has("a0"), "R2 受人类控制席位不被 runtime 决策")
	_check(rt.agents.size() == 5, "R3 其余5个AI席位可见")
	_bm.input_mgr.set_controlled_player(old_controlled)
	# shadow只读：连续多次计算，真实状态字符串必须不变
	rt.shadow_step(1.0 / 60.0)
	var before := _state_sig()
	for i in range(18):
		rt.shadow_step(1.0 / 60.0)
	var after := _state_sig()
	_check(before == after, "R4 shadow 18次后比赛状态零变化")
	var tele: Dictionary = rt.get_telemetry()
	_check(int(tele.get("skill_evaluations", 0)) > 0 and int(tele.get("shadow_choices", 0)) > 0 and int(tele.get("skill_submitted", 0)) == 0, "R5 shadow 产出了评分观察但不提交技能")
	_check(str(tele.get("mode", "")) == "shadow", "R6 shadow 模式标记")
	# active 接管：legacy spirit manager 停，provider 接到，有输入源登记
	rt.set_switches({"schema_version": 1, "enabled": true, "shadow_only": false})
	_check(rt.is_active(), "R7 显式active生效")
	_check(ai.get("spirit_ai_mgr") != null and not ai.spirit_ai_mgr.is_physics_processing(), "R8 旧技能AI物理进程已旁路（无双放）")
	_check(ssm.ai_ctx_provider.is_valid(), "R9 生产STEER/MIDFLY provider 已注入")
	_check(int(tele.get("skill_submitted", 0)) >= 0 and rt._registered_ids.size() == 6, "R10 6席位AI输入源已登记")
	var tick_before: int = rt.tick
	for i in range(20):
		rt.step(1.0 / 60.0)
	var tele2: Dictionary = rt.get_telemetry()
	_check(rt.tick == tick_before + 20 and int(tele2.get("task_plans", 0)) > 0, "R11 active步进20周期并产生任务计划")
	_check(not rt.actions.is_empty() and rt.actions.has("a2"), "R12 逐席位运行态可读")
	var dump: Dictionary = rt.get_agent_dump("a2")
	_check(dump.has("slots") and dump["slots"].has("a2"), "R13 只读dump含当前候选/任务")
	# ===== M3/M4 决策语义场景（暂停态只改测试夹具，不改正式数据） =====
	var pa0 = _bm.team_a_players[0]
	var pa1 = _bm.team_a_players[1]
	var pa2 = _bm.team_a_players[2]
	var pb3 = _bm.team_b_players[0]
	var pb4 = _bm.team_b_players[1]
	var pb5 = _bm.team_b_players[2]
	var allp: Array = [pa0, pa1, pa2, pb3, pb4, pb5]
	# D1 低体力才愿意投入回复/自护；满资源不为小缺口烧资源
	for q in [pa0, pa1, pa2]:
		q.set("is_defeated", true)
	for q in [pb3, pb4, pb5]:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("velocity", Vector2.ZERO)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
	pb4.set("is_carrying_ball", false)
	pb4.global_position = Vector2(-220, 160)
	pb4.facing_direction = Vector2.RIGHT
	var model_heal: Dictionary = rt._model_of("skill_草木_1")
	pb4.stamina = pb4.max_stamina
	var full_heal: float = float(rt._score_skill("b4", pb4, model_heal, {"cost": 20.0}, false).get("value", 0.0))
	pb4.stamina = pb4.max_stamina * 0.22
	var low_heal: float = float(rt._score_skill("b4", pb4, model_heal, {"cost": 20.0}, false).get("value", 0.0))
	_check(low_heal > full_heal + 0.25 and low_heal > 0.0, "D1 回复/自护低体力估值显著高于满血（低%.2f 满%.2f）" % [low_heal, full_heal])
	# D2 节点目标/前摇提前量：攻击/控制技能必须显式给出视野内目标与预测位置
	for q in allp:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.set("velocity", Vector2.ZERO)
		q.set("stamina", q.max_stamina)
		q.set("spirit_energy", q.max_spirit_energy)
	pa0.global_position = Vector2(-150, 0)
	pa0.velocity = Vector2(80, 0)
	pa0.set("is_carrying_ball", true)
	pa1.global_position = Vector2(-320, -180)
	pa2.global_position = Vector2(-320, 180)
	pb4.global_position = Vector2(-60, 0)
	pb4.facing_direction = Vector2.LEFT
	pb3.global_position = Vector2(300, 240)
	pb5.global_position = Vector2(300, -240)
	_bm.ball_node.set("is_active", false)
	_bm.ball_node.set("owner_player", pa0)
	_bm.ball_node.global_position = pa0.global_position
	var model_root: Dictionary = rt._model_of("skill_雷火_3")
	var root_sc: Dictionary = rt._score_skill("b4", pb4, model_root, {"cost": 20.0}, false)
	var td_root: Dictionary = root_sc.get("target_data", {})
	_check(int(td_root.get("target_player_id", -1)) == pa0.get_instance_id() and float(root_sc.get("value", 0.0)) > 0.0, "D2 控制技选中威胁目标并得到正净价值")
	var model_ivy: Dictionary = rt._model_of("skill_草木_3")
	var ivy_sc: Dictionary = rt._score_skill("b4", pb4, model_ivy, {"cost": 20.0}, false)
	var td_ivy: Dictionary = ivy_sc.get("target_data", {})
	_check(int(td_ivy.get("target_player_id", -1)) == pa0.get_instance_id() and td_ivy.has("target_position") and (td_ivy["target_position"] as Vector2).x > pa0.global_position.x + 40.0, "D3 青藤 delivery 选中目标并瞄准前摇后预测落点（非当前位置）")
	_check(td_root.has("target_position"), "D4 即时控制技保留目标位置契约")
	# D5 球场接应：己方持球时无球AI跑出有安全传球线路的接应点，不扎在持球人身上
	pa2.global_position = Vector2(-150, 0)
	pa2.facing_direction = Vector2.RIGHT
	pa2.set("is_carrying_ball", true)
	pa0.global_position = Vector2(-80, 85)
	pa0.set("is_carrying_ball", false)
	pa1.global_position = Vector2(-80, -85)
	pb3.global_position = Vector2(10, -20)
	pb3.set("is_ready_to_catch", true)
	pb4.global_position = Vector2(220, 220)
	pb5.global_position = Vector2(220, -220)
	_bm.ball_node.set("owner_player", pa2)
	_bm.ball_node.global_position = pa2.global_position
	rt.teams["a"]["followup"] = {}
	rt.teams["a"].erase("pass_intent")
	var plan_a: Dictionary = rt._choose_carrier_plan("a2", pa2, false)
	_check(str(plan_a.get("action", "")) == "pass" and plan_a.get("target") == pa0, "D5 持球人选更开放且向前推进的接应队友（避开密集/被动路线）")
	# D6 防御墙落点必须在我方合法半场，且只在敌方持球施压时估值
	pa0.set("is_carrying_ball", false)
	pa1.global_position = Vector2(-250, -100)
	pa1.facing_direction = Vector2.RIGHT
	pa2.global_position = Vector2(-300, 180)
	pb3.set("is_defeated", true)
	pb5.set("is_defeated", true)
	pb4.set("is_defeated", false)
	pb4.set("is_carrying_ball", true)
	pb4.global_position = Vector2(60, 0)
	_bm.ball_node.set("owner_player", pb4)
	_bm.ball_node.set("is_active", false)
	_bm.ball_node.global_position = pb4.global_position
	var model_wall: Dictionary = rt._model_of("skill_大地_1")
	var wall_sc: Dictionary = rt._score_skill("a1", pa1, model_wall, {"cost": 20.0}, false)
	var wall_td: Dictionary = wall_sc.get("target_data", {})
	var wall_pos: Variant = wall_td.get("field_position", null)
	_check(float(wall_sc.get("value", 0.0)) > 0.0 and wall_pos is Vector2 and bool(FieldLib.legal(wall_pos, "a", false, 8.0)), "D6 敌方持球时防御墙有正估值且落点合法我方半场")
	# D7 启动型强化只在己方持球且将出手时有价值
	pa2.global_position = Vector2(-240, 0)
	pa2.facing_direction = Vector2.RIGHT
	pa2.set("is_carrying_ball", true)
	pa0.set("is_defeated", false)
	pa0.global_position = Vector2(-90, 0)
	pa1.set("is_defeated", false)
	pa1.global_position = Vector2(-280, -180)
	pa0.set("is_carrying_ball", false)
	pa0.set("is_defeated", false)
	pa0.global_position = Vector2(-120, 50)
	pb4.set("is_defeated", false)
	pb4.set("is_carrying_ball", false)
	pb4.global_position = Vector2(0, 0)
	pb3.set("is_defeated", false)
	pb3.global_position = Vector2(20, -40)
	pb5.set("is_defeated", false)
	pb5.global_position = Vector2(250, 180)
	_bm.ball_node.set("owner_player", pa2)
	_bm.ball_node.global_position = pa2.global_position
	var model_fire: Dictionary = rt._model_of("skill_雷火_2")
	var buff_carry: Dictionary = rt._score_skill("a2", pa2, model_fire, {"cost": 20.0}, true)
	var buff_nocarry: Dictionary = rt._score_skill("a2", pa2, model_fire, {"cost": 20.0}, false)
	pa2.set("is_carrying_ball", false)
	var buff_other: Dictionary = rt._score_skill("a2", pa2, model_fire, {"cost": 20.0}, true)
	_check(float(buff_carry.get("value", 0.0)) > 0.0 and float(buff_nocarry.get("value", 0.0)) <= 0.0 and float(buff_other.get("value", 0.0)) <= 0.0, "D7 球强化仅己方持球启动场景估值（有球%.2f 非启动%.2f 无球%.2f）" % [float(buff_carry.get("value", 0.0)), float(buff_nocarry.get("value", 0.0)), float(buff_other.get("value", 0.0))])
	# D8 控制成功后生成队伍 FOLLOW_UP 预约并分配队友靠向目标（M4 闭环）
	_bm.ball_node.set("owner_player", pb4)
	pb4.set("is_carrying_ball", true)
	pb4.global_position = Vector2(120, 20)
	pb3.set("is_defeated", false)
	pb3.set("is_carrying_ball", false)
	pb3.global_position = Vector2(260, -80)
	pb5.set("is_defeated", false)
	pb5.set("is_carrying_ball", false)
	pb5.global_position = Vector2(260, 90)
	pb4.set("is_defeated", false)
	pa0.global_position = Vector2(-150, 0)
	pa0.set("is_defeated", false)
	rt.teams["b"]["followup"] = {}
	var fu_tick_before: int = rt.tick
	rt._register_followup("b4", pb4, model_root, {"target_player_id": pa0.get_instance_id()})
	var fu: Dictionary = rt.teams["b"].get("followup", {})
	_check(str(fu.get("target_slot", "")) == "a0" and int(fu.get("until_tick", -1)) > fu_tick_before, "D8 控制命中后登记带到期 tick 的 FOLLOW_UP 预约")
	var plan_fu: Dictionary = rt._plan_team("b", "held:b4")
	var has_follow_task := false
	for s in plan_fu["assignments"].keys():
		if str(plan_fu["assignments"][s].get("kind", "")) == "FOLLOW_UP":
			has_follow_task = true
	_check(has_follow_task, "D9 队伍规划把 FOLLOW_UP 分给未持球队友（技能窗口进入协同层）")
	# D10 敌方来球时所有可行动防守者进入待接（含被定身/僵直者；击倒者除外）
	for q in [pa0, pa1, pa2]:
		q.set("is_defeated", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
	for s in ["a0", "a1", "a2"]:
		rt.actions[s]["desired_catch"] = false
	pb4.set("is_carrying_ball", false)
	_bm.ball_node.set("owner_player", null)
	_bm.ball_node.set("attacker_player", pb4)
	_bm.ball_node.set("is_active", true)
	pa0.set("is_defeated", true)
	rt._update_motors()
	_check(pa1.is_ready_to_catch and pa2.is_ready_to_catch and not pa0.is_ready_to_catch, "D10 敌方来球防守者自动举手待接，已击倒者不进入")
	pa1.set("is_ready_to_catch", false)
	pa2.set("is_ready_to_catch", false)
	rt.actions["a1"]["desired_catch"] = false
	rt.actions["a2"]["desired_catch"] = false
	rt._arm_opponents_for_flight("b")
	_check(pa1.is_ready_to_catch and pa2.is_ready_to_catch and not pa0.is_ready_to_catch, "D11 发射瞬间同步为可行动防守AI举手（防高倍率球先到）")
	_bm.ball_node.set("is_active", false)
	# D12-D14 玩家快捷指令进入新内核：传我、别传、注意防守（真实 battle_manager 信号入口）
	var comm = _bm.get("comm_system")
	var old_ctrl2 = _bm.input_mgr.controlled_player
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	# 对称接应位下，无指令默认先到 a0；“传我”来自 a1 时应改选安全线内的 a1
	for q in allp:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.velocity = Vector2.ZERO
	pa2.global_position = Vector2(-150, 0)
	pa2.facing_direction = Vector2.RIGHT
	pa2.set("is_carrying_ball", true)
	pa0.global_position = Vector2(-80, 85)
	pa1.global_position = Vector2(-80, -85)
	pb3.global_position = Vector2(260, -130)
	pb4.global_position = Vector2(260, 130)
	pb5.global_position = Vector2(320, 0)
	for q in [pb3, pb4, pb5]:
		q.set("is_defeated", true)
	_bm.ball_node.set("owner_player", pa2)
	_bm.ball_node.set("is_active", false)
	_bm.ball_node.global_position = pa2.global_position
	rt.teams["a"]["followup"] = {}
	rt.teams["a"].erase("pass_intent")
	var before_pass_req: int = int(rt.stats.get("pass_requests_used", 0))
	_bm.input_mgr.set_controlled_player(pa1)
	_bm._on_quick_command(1)
	_bm.input_mgr.set_controlled_player(old_ctrl2)
	var req_plan: Dictionary = rt._choose_carrier_plan("a2", pa2, false)
	_check(str(req_plan.get("action", "")) == "pass" and req_plan.get("target") == pa1 and int(rt.stats.get("pass_requests_used", 0)) == before_pass_req + 1, "D12 快捷指令“传我”被持球AI消费，在安全线内优先回传请求者")
	# “别传”来自 a0 附近 → 禁止把球传向被其标记的队友
	for q in [pb3, pb4, pb5]:
		q.set("is_defeated", false)
		q.global_position = Vector2(230, 220)
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	_bm.input_mgr.set_controlled_player(pa0)
	_bm._on_quick_command(2)
	_bm.input_mgr.set_controlled_player(old_ctrl2)
	var veto_before: int = int(rt.stats.get("dont_pass_vetoes", 0))
	var veto_plan: Dictionary = rt._choose_carrier_plan("a2", pa2, false)
	_check(rt._dont_pass_to(pa0) and not rt._dont_pass_to(pa1) and int(rt.stats.get("dont_pass_vetoes", 0)) > veto_before and veto_plan.get("target") != pa0, "D13 快捷指令“别传”使该接球点被跳过，仍可选另一条安全线")
	# “注意防守”来自 a0 → 非己方控球时全队AI回防守层并待接球
	for q in [pb3, pb4, pb5]:
		q.set("is_defeated", true)
	for q in [pa0, pa1, pa2]:
		q.set("is_carrying_ball", false)
	_bm.ball_node.set("owner_player", null)
	_bm.ball_node.set("is_active", false)
	for q in [pa1, pa2]:
		q.set("is_ready_to_catch", false)
	for s in ["a1", "a2"]:
		rt.actions[s]["desired_catch"] = false
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	_bm.input_mgr.set_controlled_player(pa0)
	_bm._on_quick_command(0)
	_bm.input_mgr.set_controlled_player(old_ctrl2)
	var def_plan: Dictionary = rt._plan_team("a", "free")
	var all_regroup := true
	for s in ["a1", "a2"]:
		if str(def_plan["assignments"].get(s, {}).get("kind", "")) != "REGROUP":
			all_regroup = false
	_check(all_regroup and str(def_plan.get("summary", {}).get("order", "")) == "defend", "D14 快捷指令“注意防守”触发无球全队防守层站位（非扎堆追球）")
	rt._update_motors()
	_check(pa1.is_ready_to_catch and pa2.is_ready_to_catch, "D15 防守指令下可行动AI进入待接球姿态")
	# D16-D18 团队合击前置编排（真实 team_combos 表；仅在内存夹具装技能，不改数据文件）
	var saved_eq: Array = []
	for q in [pa0, pa1, pa2]:
		saved_eq.append((q.get("equipped_skills") as Array).duplicate())
	for q in [pa0, pa1, pa2]:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.set("spirit_energy", q.get("max_spirit_energy"))
	var eq0: Array = pa0.get("equipped_skills")
	eq0.clear()
	eq0.append("skill_雷火_5")
	var eq1: Array = pa1.get("equipped_skills")
	eq1.clear()
	eq1.append("skill_雷火_6")
	var eq2: Array = pa2.get("equipped_skills")
	eq2.clear()
	eq2.append("skill_雷火_6")
	rt.teams["a"]["combo_plan"] = {}
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	comm.v2_messages.clear()
	var notice_before: int = int(rt.stats.get("protocol_notices_sent", 0))
	rt._update_combo_plan("a")
	var cplan: Dictionary = rt.teams["a"].get("combo_plan", {})
	_check(str(cplan.get("combo_id", "")) == "kirin_trio" and (cplan.get("members", []) as Array).size() == 3, "D16 全员可放时按 team_combos 建立麒麟三味合击窗口（3名不同施法者）")
	var combo_notices: Array = comm.get_active_messages("a", comm.MsgType.COMBO_SETUP)
	_check(not combo_notices.is_empty() and int(rt.stats.get("protocol_notices_sent", 0)) == notice_before + 1 and str(combo_notices[0].get("related_skill_id", "")) in ["skill_雷火_5", "skill_雷火_6"], "D25 active建合击窗口时由主成员主动发协议v2 COMBO_SETUP（带关联技能/TTL，真实comm通道）")
	var combo_bonus: float = rt._combo_skill_bonus("a1", "skill_雷火_6")
	rt._on_spirit_skill_used("skill_雷火_5", pa0.get_instance_id(), true)
	rt._on_spirit_skill_used("skill_雷火_6", pa1.get_instance_id(), true)
	rt._on_spirit_skill_used("skill_雷火_6", pa2.get_instance_id(), true)
	rt._update_combo_plan("a")
	_check(combo_bonus > 0.0 and int(rt.stats.get("combo_plans_completed", 0)) == 1 and (rt.teams["a"].get("combo_plan", {}) as Dictionary).is_empty(), "D17 合击成员获得时机加分；三施法者实际成功回报后窗口完成销账")
	pa2.set("spirit_energy", 0.0)
	rt._update_combo_plan("a")
	_check((rt.teams["a"].get("combo_plan", {}) as Dictionary).is_empty(), "D18 任一成员资源不足不虚报可编排合击")
	for qi in range(3):
		var arr: Array = [pa0, pa1, pa2][qi].get("equipped_skills")
		arr.clear()
		for sid in saved_eq[qi]:
			arr.append(sid)
		[pa0, pa1, pa2][qi].set("spirit_energy", [pa0, pa1, pa2][qi].get("max_spirit_energy"))
	rt._models.erase("skill_雷火_5")
	rt._models.erase("skill_雷火_6")
	# D23 读取队友协议v2 SKILL_READY + BUFF_ON_YOU（仅姿态意向，不硬覆盖安全性）
	comm.v2_messages.clear()
	for q in [pa0, pa1, pa2, pb3, pb4, pb5]:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.set("spirit_energy", q.get("max_spirit_energy"))
		q.velocity = Vector2.ZERO
	pa2.global_position = Vector2(-200, 0)
	pa2.facing_direction = Vector2.RIGHT
	pa2.set("is_carrying_ball", true)
	pa1.global_position = Vector2(-190, -30)
	pa0.global_position = Vector2(-350, 0)
	pb3.global_position = Vector2(50, 0)
	pb3.set("is_ready_to_catch", false)
	pb4.global_position = Vector2(300, 120)
	pb4.set("is_defeated", true)
	pb5.global_position = Vector2(300, -120)
	pb5.set("is_defeated", true)
	_bm.ball_node.set("owner_player", pa2)
	_bm.ball_node.set("is_active", false)
	_bm.ball_node.global_position = pa2.global_position
	rt.teams["a"]["followup"] = {}
	var plan_base: Dictionary = rt._choose_carrier_plan("a2", pa2, false)
	comm.inject_message("a", comm.MsgType.SKILL_READY, {"sender_id": pa1.get_instance_id(), "ttl": 5.0})
	comm.inject_message("a", comm.MsgType.BUFF_ON_YOU, {"sender_id": pa1.get_instance_id(), "ttl": 5.0})
	var plan_after_msg: Dictionary = rt._choose_carrier_plan("a2", pa2, false)
	_check(rt._teammate_skill_ready("a", "a2") and not rt._teammate_skill_ready("a", "a1") and rt._buff_on_you_active("a", pa2) and not rt._buff_on_you_active("a", pa1), "D23a 队友SKILL_READY/BUFF_ON_YOU只被同队其他成员消费（不把发送者自己当队友）")
	_check(float(plan_after_msg.get("score", 0.0)) >= float(plan_base.get("score", 0.0)) + 0.25, "D23b 收到队友技能就绪/给我buff意向提升持球出手时机分，但仍走原安全线")
	comm.v2_messages.clear()
	# D24 敌方大招预警（v2来自敌队）切防守层；发方消息清掉后恢复
	pa2.set("is_carrying_ball", false)
	_bm.ball_node.set("owner_player", null)
	_bm.ball_node.set("is_active", false)
	comm.inject_message("b", comm.MsgType.ENEMY_ULT_WARNING, {"sender_id": pb3.get_instance_id(), "ttl": 5.0})
	var warn_plan: Dictionary = rt._plan_team("a", "free")
	var all_warn_regroup := true
	for s in ["a0", "a1", "a2"]:
		if str(warn_plan["assignments"].get(s, {}).get("kind", "")) != "REGROUP":
			all_warn_regroup = false
	_check(rt._enemy_ult_warning_active("a") and all_warn_regroup and str(warn_plan.get("summary", {}).get("order", "")) == "defend", "D24 敌方大招预警活跃时无球AI回防守层（实际消费协议v2预警，不硬顶）")
	comm.v2_messages.clear()
	# D19-D20 外场/击倒/人类混编：任务只派给合法可行动的AI，不派给内场任务的流放者
	for q in allp:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.velocity = Vector2.ZERO
	pa0.set("is_defeated", true)
	pa1.set("is_penalized", true)
	pa1.global_position = Vector2(430, 0)
	pa2.global_position = Vector2(-160, 0)
	pb3.set("is_defeated", true)
	pb5.set("is_defeated", true)
	pb4.set("is_defeated", false)
	pb4.set("is_penalized", false)
	pb4.set("is_carrying_ball", true)
	pb4.global_position = Vector2(120, 0)
	_bm.ball_node.set("owner_player", pb4)
	_bm.ball_node.set("is_active", false)
	var short_plan: Dictionary = rt._plan_team("a", "held:pb4")
	var sa: Dictionary = short_plan["assignments"]
	var a1_info: Dictionary = sa.get("a1", {})
	var a2_info: Dictionary = sa.get("a2", {})
	_check(not sa.has("a0"), "D19a 已击倒者不进入任务表（不把外场击倒者算成可用人手）")
	_check(a1_info.has("target_pos") and bool(FieldLib.legal(a1_info["target_pos"], "a", true, 6.0)) and not bool(FieldLib.legal(a1_info["target_pos"], "a", false, 6.0)), "D19b 流放AI只领取己方外场合法落点任务，不派内场任务")
	_check(a2_info.has("target_pos") and bool(FieldLib.legal(a2_info["target_pos"], "a", false, 6.0)) and str(a2_info.get("kind", "")) != "", "D19c 仅剩1名内场AI时只领1项主任务（不重复派压/保护）")
	_bm.input_mgr.set_controlled_player(pa2)
	rt._refresh_agents()
	var human_plan: Dictionary = rt._plan_team("a", "held:pb4")
	_check(not human_plan["assignments"].has("a2"), "D20 人类控制位不被新内核排任务（只读为队友）")
	_bm.input_mgr.set_controlled_player(old_ctrl2)
	rt._refresh_agents()
	# D21-D22 真实执行链闭环：AI合击编排→spirit_system.use_skill真实扣能/冷却→team_combo_tracker成立
	for q in allp:
		q.set("is_defeated", false)
		q.set("is_penalized", false)
		q.set("is_carrying_ball", false)
		q.set("is_ready_to_catch", false)
		q.set("spirit_energy", q.get("max_spirit_energy"))
		q.set("stamina", q.get("max_stamina"))
	var eq_a: Array = pa0.get("equipped_skills")
	eq_a.clear()
	eq_a.append("skill_雷火_5")
	var eq_b: Array = pa1.get("equipped_skills")
	eq_b.clear()
	eq_b.append("skill_雷火_6")
	var eq_c: Array = pa2.get("equipped_skills")
	eq_c.clear()
	eq_c.append("skill_雷火_6")
	var trig = _bm.spirit_system.get("skill_trigger")
	trig.add_player_skill(pa0.get_instance_id(), "skill_雷火_5")
	trig.add_player_skill(pa1.get_instance_id(), "skill_雷火_6")
	trig.add_player_skill(pa2.get_instance_id(), "skill_雷火_6")
	rt.teams["a"]["combo_plan"] = {}
	rt._update_combo_plan("a")
	var combo_started := str(rt.teams["a"].get("combo_plan", {}).get("combo_id", "")) == "kirin_trio"
	var completed_before2: int = int(rt.stats.get("combo_plans_completed", 0))
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	comm.v2_messages.clear()
	var real_ok1: bool = rt._submit_cast("a0", pa0, "skill_雷火_5", {}, {"value": 0.0})
	var real_ok2: bool = rt._submit_cast("a1", pa1, "skill_雷火_6", {}, {"value": 0.0})
	var real_ok3: bool = rt._submit_cast("a2", pa2, "skill_雷火_6", {}, {"value": 0.0})
	rt._update_combo_plan("a")
	_check(combo_started and real_ok1 and real_ok2 and real_ok3 and int(rt.stats.get("combo_plans_completed", 0)) == completed_before2 + 1, "D21 合击编排经真实 use_skill 成功扣能/进CD，由 success 回报完成销账（非直接信号伪造）")
	var ult_notices: Array = comm.get_active_messages("a", comm.MsgType.ENEMY_ULT_WARNING)
	_check(not ult_notices.is_empty() and str(ult_notices[0].get("related_skill_id", "")) == "skill_雷火_5", "D26 真实释放高耗能技（耗能35）后主动广播协议v2 ENEMY_ULT_WARNING，带关联技能/TTL")
	var tracker = _bm.spirit_system.get_node_or_null("TeamComboTracker")
	var formed_before2: int = int(tracker.get_formed_count("kirin_trio")) if tracker != null else 0
	if tracker != null:
		tracker._try_form_combos()
	var formed_after2: int = int(tracker.get_formed_count("kirin_trio")) if tracker != null else 0
	_check(formed_after2 == formed_before2 + 1, "D22 真实三次不同施法者释放经原 TeamComboTracker 成立麒麟合击（AI通道闭环）")
	trig.remove_player_skill(pa0.get_instance_id(), "skill_雷火_5")
	trig.remove_player_skill(pa1.get_instance_id(), "skill_雷火_6")
	trig.remove_player_skill(pa2.get_instance_id(), "skill_雷火_6")
	for qi2 in range(3):
		var restore_arr: Array = [pa0, pa1, pa2][qi2].get("equipped_skills")
		restore_arr.clear()
		for sid2 in saved_eq[qi2]:
			restore_arr.append(sid2)
		[pa0, pa1, pa2][qi2].set("spirit_energy", [pa0, pa1, pa2][qi2].get("max_spirit_energy"))
	rt._models.erase("skill_雷火_5")
	rt._models.erase("skill_雷火_6")
	rt.teams["a"]["combo_plan"] = {}
	# D27 真实低耗控制技成功后主动广播 SKILL_READY（供队友时节拍消费）
	var eq_ctrl_save: Array = pa1.get("equipped_skills").duplicate()
	pa1.set("is_defeated", false)
	pa1.set("is_carrying_ball", false)
	pa1.set("spirit_energy", pa1.get("max_spirit_energy"))
	var eq_ctrl: Array = pa1.get("equipped_skills")
	eq_ctrl.clear()
	eq_ctrl.append("skill_雷火_3")
	trig.add_player_skill(pa1.get_instance_id(), "skill_雷火_3")
	comm.player_cooldowns.clear()
	comm.team_last_msg_time.clear()
	comm.v2_messages.clear()
	var ctrl_ok: bool = rt._submit_cast("a1", pa1, "skill_雷火_3", {"target_player_id": pb3.get_instance_id(), "target_position": pb3.global_position, "target_mode": "OP_AUTO"}, {"value": 0.0})
	var ready_notices: Array = comm.get_active_messages("a", comm.MsgType.SKILL_READY)
	_check(ctrl_ok and not ready_notices.is_empty() and str(ready_notices[0].get("related_skill_id", "")) == "skill_雷火_3", "D27 真实控制技（耗能20、player_root）成功后主动广播协议v2 SKILL_READY，与高耗预警分流")
	trig.remove_player_skill(pa1.get_instance_id(), "skill_雷火_3")
	eq_ctrl.clear()
	for sid3 in eq_ctrl_save:
		eq_ctrl.append(sid3)
	pa1.set("spirit_energy", pa1.get("max_spirit_energy"))
	rt._models.erase("skill_雷火_3")
	comm.v2_messages.clear()
	# D28-D32 白球球员个体 2 秒调用冷却 / 攻击与道具共享 / AI 节流 / fenny_1 不叠补充器
	var sm_wb = _bm.get_node_or_null("SummonManager")
	_check(sm_wb != null, "D28a 真实场景存在 SummonManager（白球调用冷却账本宿主）")
	if sm_wb != null:
		sm_wb.reset_white_ball_command_cooldowns()
		sm_wb.set("_elapsed_game_time", 0.0)
		sm_wb.stop_auto_spawner(pa0.get_instance_id(), "fenny_magic_ball_att")
		sm_wb.stop_auto_spawner(pa1.get_instance_id(), "fenny_magic_ball_att")
		for q in allp:
			q.set("is_defeated", false)
			q.set("is_penalized", false)
			q.set("is_carrying_ball", false)
			q.set("spirit_energy", q.get("max_spirit_energy"))
			q.velocity = Vector2.ZERO
		var pa0_sum_before: int = (pa0.get("summons") as Array).size()
		var pa1_sum_before: int = (pa1.get("summons") as Array).size()
		var wb_a1 = sm_wb.spawn("fenny_magic_ball_att", pa0.get_instance_id(), Vector2(-240, -180), {"owner_ref": pa0})
		var wb_a2 = sm_wb.spawn("fenny_magic_ball_att", pa0.get_instance_id(), Vector2(-240, -160), {"owner_ref": pa0})
		var wb_d1 = sm_wb.spawn("fenny_magic_ball_def", pa0.get_instance_id(), Vector2(-240, -140), {"owner_ref": pa0})
		var wb_b1 = sm_wb.spawn("fenny_magic_ball_att", pa1.get_instance_id(), Vector2(-200, -180), {"owner_ref": pa1})
		var wb_b2 = sm_wb.spawn("fenny_magic_ball_att", pa1.get_instance_id(), Vector2(-200, -160), {"owner_ref": pa1})
		var wb_b3 = sm_wb.spawn("fenny_magic_ball_att", pa1.get_instance_id(), Vector2(-200, -140), {"owner_ref": pa1})
		_check(wb_a1 != null and wb_a2 != null and wb_d1 != null and wb_b1 != null and wb_b2 != null and wb_b3 != null, "D28b 测试用攻/道白球实体真实生成")
		var ok_first: bool = wb_a1.issue_order_at(Vector2(120, 0)) if wb_a1 != null else false
		var blocked_same_attack: bool = wb_a2.issue_order_at(Vector2(120, 0)) if wb_a2 != null else true
		var blocked_same_item: bool = wb_d1.issue_order_at(Vector2(-300, 0)) if wb_d1 != null else true
		var allowed_other_player: bool = wb_b1.issue_order_at(Vector2(120, 0)) if wb_b1 != null else false
		_check(ok_first and not blocked_same_attack and not blocked_same_item and allowed_other_player, "D28c 同一球员攻/道白球共享2秒调用冷却，冷却中另一颗被拒，另一球员独立可调用")
		_check(absf(sm_wb.get_white_ball_command_cooldown_left(pa0) - 2.0) < 0.01 and absf(sm_wb.get_white_ball_command_cooldown_left(pa1) - 2.0) < 0.01, "D29a 调用成功后冷却读数=2.00秒（球员个体）")
		sm_wb.advance_white_ball_clock(1.99)
		var still_blocked: bool = not wb_a2.issue_order_at(Vector2(120, 0)) if wb_a2 != null else false
		sm_wb.advance_white_ball_clock(0.01)
		var now_attack_ok: bool = wb_a2.issue_order_at(Vector2(120, 0)) if wb_a2 != null else false
		_check(still_blocked and now_attack_ok and not sm_wb.can_call_white_ball(pa0), "D29b 1.99秒仍拒、满2.00秒放行；本次调用重新起算冷却")
		sm_wb.advance_white_ball_clock(2.01)
		var now_item_ok: bool = wb_d1.issue_order_at(Vector2(-300, 0)) if wb_d1 != null else false
		_check(now_item_ok, "D29c 2秒后同一球员的道具白球也可调用（冷却为球员共享而非单球永久锁）")
		var InputSrc: GDScript = load("res://scripts/battle/spirit_ai/ai_input_source.gd")
		var ai_act1: String = InputSrc.tick_summon_commands(pa1)
		var ai_act2: String = InputSrc.tick_summon_commands(pa1)
		sm_wb.advance_white_ball_clock(2.01)
		var ai_act3: String = InputSrc.tick_summon_commands(pa1)
		_check(ai_act1 == "ai_attack_order" and ai_act2 == "white_ball_cooldown" and ai_act3 == "ai_attack_order", "D30 旧AI白球指挥链消费同一球员冷却：先出手→冷却中返回white_ball_cooldown不刷指挥→2秒后再出手")
		sm_wb.stop_auto_spawner(pa0.get_instance_id(), "fenny_magic_ball_att")
		sm_wb.register_auto_spawner(pa0.get_instance_id(), "fenny_magic_ball_att", 5.0, {"owner_ref": pa0, "summon_type": "fenny_magic_ball_att", "count": 1})
		sm_wb.register_auto_spawner(pa0.get_instance_id(), "fenny_magic_ball_att", 5.0, {"owner_ref": pa0, "summon_type": "fenny_magic_ball_att", "count": 1})
		var same_spawner_count := 0
		for sp_a in sm_wb.get("_auto_spawners"):
			if int(sp_a.get("owner_id", -1)) == pa0.get_instance_id() and str(sp_a.get("type_id", "")) == "fenny_magic_ball_att":
				same_spawner_count += 1
		_check(same_spawner_count == 1, "D31 register_auto_spawner同球员同类型幂等：重复登记不叠第二个5秒生成器")
		sm_wb.stop_auto_spawner(pa0.get_instance_id(), "fenny_magic_ball_att")
		# fenny_1 在已有白球上限强化/生成器生效时不重复投资（AI评分层闸）
		var eq_fenny_save: Array = pa0.get("equipped_skills").duplicate()
		var eq_fenny: Array = pa0.get("equipped_skills")
		eq_fenny.clear()
		eq_fenny.append("fenny_1")
		var model_f1: Dictionary = rt._model_of("fenny_1")
		var CatScript: GDScript = load("res://scripts/battle/ai_core/skill_catalog.gd")
		var castab_f1: Dictionary = CatScript.get_castability(pa0, "fenny_1", rt.spirit_system, model_f1)
		var f1_score_open: float = float(rt._score_skill("a0", pa0, model_f1, castab_f1, false).get("value", 0.0))
		var restores_before: Array = (sm_wb.get("_limit_restores") as Array).duplicate(true)
		(sm_wb.get("_limit_restores") as Array).append({"type_id": "fenny_magic_ball_att", "old_limit": 6, "frames_left": 100})
		var f1_score_while_active: float = float(rt._score_skill("a0", pa0, model_f1, castab_f1, false).get("value", 0.0))
		sm_wb.set("_limit_restores", restores_before)
		_check(bool(castab_f1.get("ok", false)) and f1_score_open > 0.0 and f1_score_while_active <= 0.0, "D32 fenny_1上限强化未生效时才估值，生效中不重复评分投资")
		eq_fenny.clear()
		for sid_f in eq_fenny_save:
			eq_fenny.append(sid_f)
		rt._models.erase("fenny_1")
		for wb_ent in [wb_a1, wb_a2, wb_d1, wb_b1, wb_b2, wb_b3]:
			if wb_ent != null and is_instance_valid(wb_ent):
				sm_wb.despawn(wb_ent, "test_cleanup")
		sm_wb.reset_white_ball_command_cooldowns()
		sm_wb.set("_elapsed_game_time", 0.0)
		# 清理测试期间生成的其余白球引用，确认不残留球员召唤登记
		for owner_p in [pa0, pa1]:
			for s in (owner_p.get("summons") as Array).duplicate():
				if s != null and is_instance_valid(s):
					sm_wb.despawn(s, "test_cleanup")
		_check((pa0.get("summons") as Array).size() == pa0_sum_before and (pa1.get("summons") as Array).size() == pa1_sum_before, "D33 测试白球清理不残留球员召唤登记")
		# D34 人类跨球员球池：当前受控球员指挥队友名下白球时，2秒冷却记在调用者身上而非球主
		sm_wb.reset_white_ball_command_cooldowns()
		_bm.input_mgr.set_controlled_player(pa0)
		var wb_team_ball = sm_wb.spawn("fenny_magic_ball_att", pa1.get_instance_id(), Vector2(-180, -160), {"owner_ref": pa1})
		var team_cmd_ok: bool = wb_team_ball.issue_order_at(Vector2(120, 0)) if wb_team_ball != null else false
		var caller_locked: bool = not sm_wb.can_call_white_ball(pa0)
		var owner_free: bool = sm_wb.can_call_white_ball(pa1)
		_check(team_cmd_ok and caller_locked and owner_free, "D34 人类受控球员A0指挥队友A1名下白球→冷却记在调用者A0，球主A1不背账")
		_bm.input_mgr.set_controlled_player(old_ctrl2)
		if wb_team_ball != null and is_instance_valid(wb_team_ball):
			sm_wb.despawn(wb_team_ball, "test_cleanup")
		sm_wb.reset_white_ball_command_cooldowns()
	# 关闭：恢复旧SIPhysics/ provider清理，runtime不再接管
	rt.set_switches({"schema_version": 1, "enabled": false, "shadow_only": true})
	_check(not rt.is_active() and not rt.is_shadow(), "R14 off后不再接管")
	_check(ai.spirit_ai_mgr.is_physics_processing(), "R15 off恢复旧技能AI物理进程")
	_check(not ssm.ai_ctx_provider.is_valid(), "R16 off清理新注入provider")
	_check(rt._registered_ids.is_empty(), "R17 off清注册源")
	# 不启动自动结束信号；直接退出
	print("\n=== RESULT RUNTIME pass=%d fail=%d ===" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
