extends RefCounted
## 31号工单：确定性分层多智能体内核（L0~L4）。
## 仅由 ai_manager 在独立开关 enabled 时实例化；关闭时不创建/不消耗 RNG/不写状态。
## 本内核不直接改技能/物理/规则判定；运动写 player.velocity 由既有 Player 物理与规则执法，
## 技能只经 spirit_system.use_skill 公开入口提交。shadow 只读计算，不写游戏状态。

const Contracts = preload("res://scripts/battle/ai_core/ai_contracts.gd")
const FieldModel = preload("res://scripts/battle/ai_core/field_model.gd")
const Predictor = preload("res://scripts/battle/ai_core/ball_predictor.gd")
const NavGrid = preload("res://scripts/battle/ai_core/nav_grid.gd")
const SkillCatalog = preload("res://scripts/battle/ai_core/skill_catalog.gd")
const InputSource = preload("res://scripts/battle/spirit_ai/ai_input_source.gd")
const CommScript = preload("res://scripts/battle/ai_communication.gd")

enum Purpose { HOLD_DELAY = 1, SKILL_TIE = 2, CARRIER_LATERAL = 3, PASS_BLIND = 4 }

var ai_manager: Node = null
var bm: Node = null
var ball: Node = null
var spirit_system: Node = null
var input_manager: Node = null
var state_manager: Node = null

var config: Dictionary = {}
var switches: Dictionary = {}
var _ready_checked := false
var _active_applied := false
var _registered_ids: Array[int] = []
var _models: Dictionary = {}

var tick: int = 0
var match_seed: int = 1
var agents: Dictionary = {}          # slot -> {player, profile, index}
var _agent_slots_by_pid: Dictionary = {}
var actions: Dictionary = {}         # slot -> runtime per-agent state
var teams: Dictionary = {}           # team -> {belief, assignments, plan_tick, plan_sig, followup, last_plan}
var cast_sessions: Dictionary = {}   # slot -> session
var _pending_casts: Dictionary = {}  # slot -> session (for sync skill_used callback)
var stats: Dictionary = {}
var _signals_connected := false
var _last_failure_reason: Dictionary = {}
var _ball_signals_connected := false
var _launch_by_seq: Dictionary = {}
var _team_combo_defs: Array[Dictionary] = []


func initialize(ai_mgr: Node) -> void:
	ai_manager = ai_mgr
	config = Contracts.load_config()
	switches = Contracts.default_switches()
	for team in ["a", "b"]:
		teams[team] = _new_team_state()
	stats = {
		"mode": "off", "ticks": 0, "task_plans": 0, "task_assignments": 0,
		"skill_evaluations": 0, "skill_candidates": 0, "skill_submitted": 0,
		"skill_success": 0, "skill_failed": 0, "shadow_choices": 0,
		"launches_pass": 0, "launches_shoot": 0, "launches_blind": 0,
		"nav_paths": 0, "nav_failures": 0, "nav_expansions": 0,
		"illegal_clamps": 0, "followups_started": 0, "followups_taken": 0,
		"carrier_decisions": 0, "rejections": {}, "support": {}, "per_skill": {},
		"pass_caught_own": 0, "pass_intercepted": 0, "pass_hit_enemy": 0,
		"shoot_caught_own": 0, "shoot_caught_enemy": 0, "shoot_hit_enemy": 0,
		"shoot_damage_dealt": 0.0, "pass_requests_used": 0,
		"pass_requests_declined": 0, "dont_pass_vetoes": 0, "defend_orders": 0,
		"combo_plans_started": 0, "combo_skills_cast": 0,
		"combo_plans_completed": 0, "combo_plans_expired": 0,
		"protocol_notices_sent": 0
	}
	_load_team_combo_defs()


func _new_team_state() -> Dictionary:
	return {
		"belief": {},
		"assignments": {},
		"plan_tick": -999999,
		"plan_sig": "",
		"followup": {},
		"combo_plan": {},
		"last_plan": {}
	}


func _load_team_combo_defs() -> void:
	_team_combo_defs.clear()
	var path := "res://data/skills/team_combos.json"
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary) or not (parsed.get("combos", []) is Array):
		return
	for def_v in parsed["combos"]:
		if not (def_v is Dictionary):
			continue
		var def: Dictionary = def_v
		var trigger: Dictionary = def.get("trigger", {}) if def.get("trigger", {}) is Dictionary else {}
		if str(def.get("combo_id", "")).is_empty() or not (trigger.get("members", []) is Array):
			continue
		_team_combo_defs.append(def)


func _ensure_ready() -> bool:
	if _ready_checked:
		return bm != null and ball != null and spirit_system != null and state_manager != null
	if ai_manager == null:
		return false
	bm = ai_manager.get("battle_manager")
	if bm == null:
		return false
	spirit_system = bm.get("spirit_system")
	if spirit_system == null:
		return false
	ball = bm.get("ball_node")
	input_manager = ai_manager.get("input_manager")
	state_manager = bm.get("skill_state_manager")
	if input_manager != null and state_manager == null:
		state_manager = input_manager.get("skill_state_manager")
	if ball == null or state_manager == null:
		return false
	_ready_checked = true
	if not _signals_connected and spirit_system.has_signal("skill_used"):
		spirit_system.skill_used.connect(_on_spirit_skill_used)
		_signals_connected = true
	if not _ball_signals_connected and ball != null:
		if ball.has_signal("ball_caught"):
			ball.ball_caught.connect(_on_ball_caught_aw)
		if ball.has_signal("ball_hit_player"):
			ball.ball_hit_player.connect(_on_ball_hit_player_aw)
		_ball_signals_connected = true
	return true


func set_switches(sw: Dictionary) -> void:
	switches = sw
	if not bool(sw.get("enabled", false)):
		stats["mode"] = "off"
		_leave_active()
		return
	if not _ensure_ready():
		stats["mode"] = "pending_ready"
		return
	if bool(sw.get("shadow_only", true)):
		stats["mode"] = "shadow"
		_leave_active()
		stats["mode"] = "shadow"
		return
	_enter_active()
	stats["mode"] = "active"


func is_active() -> bool:
	return bool(switches.get("enabled", false)) and not bool(switches.get("shadow_only", true)) and _active_applied


func is_shadow() -> bool:
	return bool(switches.get("enabled", false)) and bool(switches.get("shadow_only", true))


func _enter_active() -> void:
	if _active_applied:
		return
	if not _ensure_ready():
		return
	_active_applied = true
	var sp_sm = ai_manager.get("spirit_ai_mgr")
	if sp_sm != null and sp_sm is Node:
		(sp_sm as Node).set_physics_process(false)
	if state_manager != null:
		state_manager.ai_ctx_provider = Callable(self, "operator_ctx_provider")
		_sync_ai_input_sources()
	_refresh_agents()


func _leave_active() -> void:
	if not _active_applied:
		return
	_active_applied = false
	var sp_sm = ai_manager.get("spirit_ai_mgr") if ai_manager != null else null
	if sp_sm != null and sp_sm is Node:
		(sp_sm as Node).set_physics_process(true)
	if state_manager != null:
		if state_manager.get("ai_ctx_provider") is Callable and (state_manager.get("ai_ctx_provider") as Callable).get_object() == self:
			state_manager.ai_ctx_provider = Callable()
		for pid in _registered_ids:
			if state_manager.has_method("clear_ai_input_source"):
				state_manager.clear_ai_input_source(int(pid))
	_registered_ids.clear()
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p != null and is_instance_valid(p):
			p.velocity = Vector2.ZERO


func _sync_ai_input_sources() -> void:
	if state_manager == null:
		return
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		var pid: int = p.get_instance_id()
		if not _registered_ids.has(pid):
			InputSource.attach(state_manager, pid, p)
			_registered_ids.append(pid)


func _refresh_agents() -> void:
	if ai_manager == null:
		return
	agents.clear()
	_agent_slots_by_pid.clear()
	for ap in ai_manager.get("ai_players"):
		if not (ap is Dictionary):
			continue
		var p = ap.get("player")
		if p == null or not is_instance_valid(p):
			continue
		if not ai_manager._is_valid(ap):
			continue
		var team := str(ap.get("team", p.get("team")))
		var idx: int = int(ap.get("index", -1))
		var slot: String = Contracts.slot_of(team, idx)
		if slot.is_empty():
			continue
		agents[slot] = {"player": p, "profile": ap.get("profile"), "index": idx}
		_agent_slots_by_pid[p.get_instance_id()] = slot
		if not actions.has(slot):
			actions[slot] = _new_action_state()
	_refresh_model_cache()
	if _active_applied:
		_sync_ai_input_sources()


func _new_action_state() -> Dictionary:
	return {
		"path": [], "path_target": Vector2.INF, "path_tick": -999999,
		"carry_hold": 0, "was_carrying": false, "next_skill_tick": 0,
		"last_launch_tick": -999999, "backoff": {}, "desired_catch": false,
		"last_choice": {}, "task": {}, "shadow_decided_tick": -1
	}


func _refresh_model_cache() -> void:
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		for sid_v in p.get("equipped_skills") if p.get("equipped_skills") != null else []:
			var sid := str(sid_v)
			if not _models.has(sid):
				_models[sid] = SkillCatalog.get_model(sid)
	if stats.get("support", {}).is_empty():
		for sid in _models.keys():
			var m: Dictionary = _models[sid]
			if str(m.get("type", "active")) == "active":
				stats["support"][sid] = "%s%s" % [str(m.get("support", "")), ("(" + str(m.get("reason", "")) + ")") if str(m.get("reason", "")) != "" else ""]


func _model_of(skill_id: String) -> Dictionary:
	if not _models.has(skill_id):
		_models[skill_id] = SkillCatalog.get_model(skill_id)
	return _models[skill_id]


func _match_running() -> bool:
	return bm != null and bool(bm.get("match_started")) and not bool(GameManager.is_paused)


func _team_agents(team: String) -> Array[String]:
	var out: Array[String] = []
	for s in Contracts.SLOTS:
		if s.begins_with(team) and agents.has(s):
			out.append(s)
	return out


func _other_team(team: String) -> String:
	return "b" if team == "a" else "a"


func _all_team_nodes(team: String) -> Array:
	var arr = bm.get("team_a_players") if team == "a" else bm.get("team_b_players")
	return arr if arr is Array else []


func _other_node_team_nodes(team: String) -> Array:
	return _all_team_nodes(_other_team(team))


func _player_slot(p: Node) -> String:
	if p == null or not is_instance_valid(p):
		return ""
	var id: int = p.get_instance_id()
	if _agent_slots_by_pid.has(id):
		return str(_agent_slots_by_pid[id])
	var team := str(p.get("team"))
	for i in range(3):
		var arr = _all_team_nodes(team)
		if i < arr.size() and arr[i] == p:
			return Contracts.slot_of(team, i)
	return ""


func _gate(p: Node, which: String = "ai") -> bool:
	if ai_manager == null or not (ai_manager.get("target_gates") is Dictionary):
		return true
	var tg: Dictionary = ai_manager.get("target_gates")
	var g = tg.get(p.get_instance_id())
	return bool(g.get(which, true)) if g is Dictionary else true


func _weight(k: String) -> float:
	var w: Dictionary = config.get("weights", {})
	return float(w.get(k, 0.0))


func _safe_dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


# ======================================================================
# Shadow / Active
# ======================================================================

func shadow_step(_delta: float) -> void:
	if not _ensure_ready() or not _match_running():
		return
	tick += 1
	stats["ticks"] = tick
	_refresh_agents()
	_update_beliefs()
	_maybe_coordinate()
	_shadow_skill_eval()
	_shadow_motor_eval()
	stats["mode"] = "shadow"


func step(_delta: float) -> void:
	if not is_active() or not _match_running():
		return
	if not _ensure_ready():
		return
	tick += 1
	stats["ticks"] = tick
	_refresh_agents()
	_update_beliefs()
	_maybe_coordinate()
	_update_skill_agents()
	_update_motors()
	_update_telemetry_sessions()


func _shadow_skill_eval() -> void:
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		if bool(p.get("is_carrying_ball")):
			continue
		var a: Dictionary = actions[slot]
		if tick < int(a.get("next_skill_tick", 0)):
			continue
		a["next_skill_tick"] = tick + int(config.get("skill_eval_period_ticks", 6))
		var choice := _best_skill(slot, p, false)
		a["last_choice"] = choice.duplicate(true)
		stats["shadow_choices"] = int(stats.get("shadow_choices", 0)) + 1


func _shadow_motor_eval() -> void:
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		if bool(p.get("is_carrying_ball")):
			var choice := _choose_carrier_plan(slot, p, true)
			actions[slot]["last_choice"] = choice
		else:
			var tgt := _get_task_target(slot, p)
			actions[slot]["shadow_target"] = tgt


func _update_telemetry_sessions() -> void:
	# 清理结束的本地提交会话（CD 是真实冷却权威；这里仅观测）
	for slot in cast_sessions.keys():
		var cs: Dictionary = cast_sessions[slot]
		if tick > int(cs.get("observe_until_tick", tick + 240)):
			pass


# ======================================================================
# Belief (L1)
# ======================================================================

func _facing_of(p: Node) -> Vector2:
	var f: Variant = p.get("facing_direction")
	if f is Vector2 and (f as Vector2).length_squared() > 0.0001:
		return (f as Vector2).normalized()
	return FieldModel.attack_dir(str(p.get("team")))


func _vision_range_of(slot: String) -> float:
	if agents.has(slot):
		var prof = agents[slot].get("profile")
		if prof != null:
			var vr = prof.get("vision_range")
			if vr != null:
				return float(vr)
	return 380.0


func _can_see(p: Node, other: Node, slot: String = "") -> bool:
	if p == null or other == null or not is_instance_valid(other):
		return false
	if bool(other.get("is_defeated")):
		return false
	var pos: Vector2 = (p as Node2D).global_position
	var opos: Vector2 = (other as Node2D).global_position
	var d: float = pos.distance_to(opos)
	if slot == "":
		slot = _player_slot(p)
	var vr: float = _vision_range_of(slot)
	if d > vr:
		return false
	if d <= 1.0:
		return true
	return _facing_of(p).dot((opos - pos) / d) >= Contracts.VIEW_CONE_MIN_DOT


func _visible_enemy_nodes(slot: String, p: Node) -> Array:
	var out: Array = []
	var team := str(p.get("team"))
	for e in _other_node_team_nodes(team):
		if e == null or not is_instance_valid(e) or bool(e.get("is_defeated")):
			continue
		if _can_see(p, e, slot):
			out.append(e)
	return out


func _update_beliefs() -> void:
	var max_age: int = int(config.get("max_belief_age_ticks", 90))
	for team in ["a", "b"]:
		var ts: Dictionary = teams[team]
		var belief: Dictionary = ts["belief"]
		for slot in _team_agents(team):
			var p = agents[slot].get("player")
			if p == null or not is_instance_valid(p) or bool(p.get("is_defeated")):
				continue
			for e in _visible_enemy_nodes(slot, p):
				var eslot := _player_slot(e)
				if eslot.is_empty():
					continue
				belief[eslot] = {
					"pos": (e as Node2D).global_position,
					"vel": e.get("velocity") if e.get("velocity") is Vector2 else Vector2.ZERO,
					"stamina": float(e.get("stamina")),
					"max_stamina": maxf(1.0, float(e.get("max_stamina"))),
					"seen_tick": tick,
					"seen_by": slot,
					"defeated": bool(e.get("is_defeated")),
				}
		for eslot in belief.keys().duplicate():
			var info: Dictionary = belief[eslot]
			if tick - int(info.get("seen_tick", -999999)) > max_age:
				belief.erase(eslot)


func _team_enemy_nodes_recent(team: String, max_age: int = -1) -> Array:
	var out: Array = []
	if max_age < 0:
		max_age = int(config.get("max_belief_age_ticks", 90))
	var belief: Dictionary = teams[team]["belief"]
	for eslot in belief.keys():
		var info: Dictionary = belief[eslot]
		if bool(info.get("defeated", false)) or tick - int(info.get("seen_tick", -999999)) > max_age:
			continue
		var n = _player_by_slot(str(eslot))
		if n != null and is_instance_valid(n) and not bool(n.get("is_defeated")):
			out.append(n)
	return out


func _player_by_slot(slot: String) -> Node:
	if agents.has(slot):
		return agents[slot].get("player")
	if slot.length() != 2:
		return null
	var team := slot.substr(0, 1)
	var idx := int(slot.substr(1, 1))
	var arr = _all_team_nodes(team)
	if idx >= 0 and idx < arr.size():
		return arr[idx]
	return null


func _team_has_ball(team: String) -> bool:
	if ball == null:
		return false
	var owner = ball.get("owner_player")
	return owner != null and is_instance_valid(owner) and str(owner.get("team")) == team


func _comm_system() -> Node:
	if bm == null:
		return null
	var comm = bm.get("comm_system")
	return comm if comm != null and is_instance_valid(comm) else null


func _defend_order_ready(team: String) -> bool:
	var comm := _comm_system()
	if ball != null:
		var own_owner = ball.get("owner_player")
		if own_owner != null and is_instance_valid(own_owner) and str(own_owner.get("team")) == team:
			return false
	if comm == null:
		return false
	if _enemy_ult_warning_active(team):
		return true
	return comm.has_method("has_defend_alert") and bool(comm.has_defend_alert(team))


func _defend_order_active(team: String, owner: Variant, owner_team: String) -> bool:
	if owner != null and is_instance_valid(owner) and owner_team == team:
		return false
	var comm := _comm_system()
	if comm == null:
		return false
	if _enemy_ult_warning_active(team):
		return true
	return comm.has_method("has_defend_alert") and bool(comm.has_defend_alert(team))


func _enemy_ult_warning_active(team: String) -> bool:
	var comm := _comm_system()
	return comm != null and comm.has_method("is_enemy_ult_warning_hot") and bool(comm.is_enemy_ult_warning_hot(team))


func _teammate_skill_ready(team: String, self_slot: String) -> bool:
	var comm := _comm_system()
	if comm == null or not comm.has_method("get_active_messages"):
		return false
	var msgs: Array = comm.get_active_messages(team, int(comm.MsgType.SKILL_READY))
	for mv in msgs:
		if not (mv is Dictionary):
			continue
		var m: Dictionary = mv
		var sender_id: int = int(m.get("sender_id", 0))
		var sender_slot: String = _agent_slots_by_pid.get(sender_id, "")
		if sender_slot == "" or sender_slot == self_slot or not sender_slot.begins_with(team):
			continue
		var sp = _player_by_slot(sender_slot)
		if sp != null and is_instance_valid(sp) and not bool(sp.get("is_defeated")):
			return true
	return false


func _buff_on_you_active(team: String, target: Node) -> bool:
	var comm := _comm_system()
	if comm == null or not comm.has_method("get_active_messages") or target == null or not is_instance_valid(target):
		return false
	var msgs: Array = comm.get_active_messages(team, int(comm.MsgType.BUFF_ON_YOU))
	var target_pos: Vector2 = (target as Node2D).global_position
	for mv in msgs:
		if not (mv is Dictionary):
			continue
		var m: Dictionary = mv
		var sender_id: int = int(m.get("sender_id", 0))
		if sender_id == target.get_instance_id():
			continue
		var sender_slot: String = _agent_slots_by_pid.get(sender_id, "")
		if sender_slot == "" or not sender_slot.begins_with(team):
			continue
		var sender = instance_from_id(sender_id)
		if sender != null and is_instance_valid(sender) and sender is Node2D and not bool(sender.get("is_defeated")):
			if target_pos.distance_to((sender as Node2D).global_position) <= 100.0:
				return true
	return false


func _send_protocol_notice(sender: Node, msg_type: int, payload: Dictionary) -> bool:
	# 仅active发实际协议消息（shadow禁止写通信）；走原 comm_system.post_message（带冷却/TTL/HUD气泡）。
	if not is_active() or sender == null or not is_instance_valid(sender):
		return false
	# 人类控制位同队时，通信队冷却留给玩家快捷指令优先；新内核仍走内部协约/日程，不抢玩家频道。
	if bm != null:
		var inm = bm.get("input_mgr")
		var human = inm.get("controlled_player") if inm != null else null
		if human != null and is_instance_valid(human) and str(human.get("team")) == str(sender.get("team")):
			return false
	var comm := _comm_system()
	if comm == null or not comm.has_method("post_message"):
		return false
	_ensure_protocol_loaded(comm)
	if not bool(comm.get("protocol_v2_enabled")):
		return false
	if bool(comm.post_message(sender, msg_type, payload)):
		stats["protocol_notices_sent"] = int(stats.get("protocol_notices_sent", 0)) + 1
		return true
	return false


func _ensure_protocol_loaded(comm: Node) -> void:
	if comm != null and comm.has_method("_ensure_protocol_switch"):
		comm._ensure_protocol_switch()


func _requested_pass_slot(team: String, carrier: Node) -> String:
	var comm := _comm_system()
	if comm == null or not comm.has_method("has_pass_to_me") or not bool(comm.has_pass_to_me(team)):
		return ""
	if not comm.has_method("get_pass_to_me_sender"):
		return ""
	var sender = comm.get_pass_to_me_sender(team)
	if sender == null or not is_instance_valid(sender) or sender == carrier:
		return ""
	if str(sender.get("team")) != team or bool(sender.get("is_defeated")):
		return ""
	return _player_slot(sender)


func _dont_pass_to(target: Node) -> bool:
	var comm := _comm_system()
	return comm != null and comm.has_method("is_dont_pass_active") and bool(comm.is_dont_pass_active(target))


func _ball_owner_slot() -> String:
	if ball == null:
		return ""
	var owner = ball.get("owner_player")
	if owner == null or not is_instance_valid(owner):
		return ""
	return _player_slot(owner)


func _ball_attacker_slot() -> String:
	if ball == null:
		return ""
	var att = ball.get("attacker_player")
	if att == null or not is_instance_valid(att):
		return ""
	return _player_slot(att)


# ======================================================================
# Team coordinator (L2)
# ======================================================================

func _possession_signature() -> String:
	if ball == null:
		return "none"
	if bool(ball.get("is_active")):
		return "flight:" + _ball_attacker_slot() + ":" + str(int(ball.get("flight_seq")) if ball.get("flight_seq") != null else 0)
	var owner = ball.get("owner_player")
	if owner != null and is_instance_valid(owner):
		return "held:" + _player_slot(owner)
	return "free"


func _maybe_coordinate() -> void:
	var sig := _possession_signature()
	var period: int = int(config.get("coordinator_period_ticks", 6))
	for team in ["a", "b"]:
		var ts: Dictionary = teams[team]
		var force: bool = sig != str(ts.get("plan_sig", ""))
		if not force and tick - int(ts.get("plan_tick", -999999)) < period:
			continue
		var plan := _plan_team(team, sig)
		ts["assignments"] = plan["assignments"]
		ts["plan_tick"] = tick
		ts["plan_sig"] = sig
		ts["last_plan"] = plan["summary"]
		_update_combo_plan(team)
		for slot in plan["assignments"].keys():
			var kind_task := str(plan["assignments"][slot].get("kind", ""))
			if actions.has(slot):
				if str(actions[slot].get("last_task_kind", "")) != kind_task:
					actions[slot]["last_task_kind"] = kind_task
					if ai_manager != null and ai_manager.get("match_stats") != null:
						ai_manager.match_stats.record_state_change(team)
		stats["task_plans"] = int(stats.get("task_plans", 0)) + 1


func _plan_team(team: String, sig: String) -> Dictionary:
	var active: Array[String] = []
	for slot in _team_agents(team):
		var p = agents[slot].get("player")
		if p != null and is_instance_valid(p) and not bool(p.get("is_defeated")):
			active.append(slot)
	var tasks: Array[Dictionary] = []
	var assignments: Dictionary = {}
	var summary := {"sig": sig, "tasks": [], "offers": []}
	if active.is_empty():
		return {"assignments": assignments, "summary": summary}
	var owner = ball.get("owner_player") if ball != null else null
	var active_ball: bool = ball != null and bool(ball.get("is_active"))
	var owner_team := str(owner.get("team")) if owner != null and is_instance_valid(owner) else ""
	var attacker_team := ""
	if active_ball:
		var att = ball.get("attacker_player")
		if att != null and is_instance_valid(att):
			attacker_team = str(att.get("team"))
	var our_fwd := FieldModel.attack_dir(team)
	var our_base := FieldModel.own_baseline(team)
	var defend_order := _defend_order_active(team, owner, owner_team)
	if defend_order:
		# 人类/队友“注意防守”快捷指令：非己方控球期间所有可行动AI回防守层并按序展开；
		# 不是全线追球，且仍由普通 Nav/规则约束落位；不给人类席位下指令。
		var anchor_x: float = -255.0 if team == "a" else 255.0
		var yi := 0
		for slot in active:
			var dp = agents[slot].get("player")
			var target_cover: Vector2
			if bool(dp.get("is_penalized")):
				target_cover = _offer_position(slot, dp, dp)
			else:
				var yoff_list := [-96.0, 0.0, 96.0]
				target_cover = FieldModel.clamp_legal(Vector2(anchor_x, yoff_list[mini(yi, 2)]), team, false, 24.0)
			assignments[slot] = {"kind": "REGROUP", "target_pos": target_cover, "target_slot": "", "task_id": "defend_" + slot, "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
			summary["tasks"].append({"kind": "REGROUP", "slot": slot, "target": target_cover, "order": "defend"})
			yi += 1
		summary["order"] = "defend"
		stats["defend_orders"] = int(stats.get("defend_orders", 0)) + 1
		return {"assignments": assignments, "summary": summary}
	var offer_assign: Dictionary = {}
	var follow: Dictionary = teams[team].get("followup", {})
	var follow_slot := ""
	if not follow.is_empty() and tick <= int(follow.get("until_tick", -1)):
		follow_slot = str(follow.get("target_slot", ""))
		var ft = _player_by_slot(follow_slot)
		if ft == null or not is_instance_valid(ft) or bool(ft.get("is_defeated")):
			follow_slot = ""
	
	if owner != null and is_instance_valid(owner) and owner_team == team:
		# 己方持球：无球 AI 提供传球接应；有流放者在自己的外场合法接应
		for slot in active:
			var p = agents[slot].get("player")
			if p == owner:
				continue
			var off := _offer_position(slot, p, owner)
			offer_assign[slot] = off
			assignments[slot] = {"kind": "OFFER_PASS", "target_pos": off, "target_slot": "", "task_id": "offer_" + slot, "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
		summary["offers"] = offer_assign.size()
	elif owner != null and is_instance_valid(owner) and owner_team != team:
		# 敌方持球：一人施压、一人保护、第三人贴无球/保持队形
		var cp: Vector2 = (owner as Node2D).global_position
		var contest_slot := _best_bidder(team, active, cp, "")
		if contest_slot != "":
			tasks.append({"kind": "CONTEST_CARRIER", "target_pos": cp, "target_slot": _player_slot(owner), "task_id": "contest_" + team, "cost_mult": 0.9})
		var cover_pos := FieldModel.clamp_legal(our_base.lerp(cp, 0.38), team, false, 24.0)
		var cover_slot := _best_bidder(team, active, cover_pos, contest_slot)
		if cover_slot != "":
			tasks.append({"kind": "COVER_BEHIND", "target_pos": cover_pos, "target_slot": _player_slot(owner), "task_id": "cover_" + team, "cost_mult": 1.0})
		var mark_slot := ""
		var visible_e = _team_enemy_nodes_recent(team)
		var mark_target: Node = null
		var best_m = INF
		for e in visible_e:
			if e == owner:
				continue
			var ep: Vector2 = (e as Node2D).global_position
			var d: float = our_base.distance_to(ep) + ep.distance_to(cp) * 0.5
			if d < best_m and not bool(e.get("is_defeated")):
				best_m = d
				mark_target = e
		if mark_target != null:
			var mp: Vector2 = (mark_target as Node2D).global_position
			mark_slot = _best_bidder(team, active, mp + (our_base - mp).normalized() * 28.0, contest_slot + "|" + cover_slot)
			if mark_slot != "":
				tasks.append({"kind": "MARK_RECEIVER", "target_pos": mp + (our_base - mp).normalized() * 28.0, "target_slot": _player_slot(mark_target), "task_id": "mark_" + team, "cost_mult": 1.1})
	elif active_ball:
		# 飞行球：按真实预测截接，不在旧位置后面追
		var own_pass: bool = attacker_team == team
		var pred := Predictor.predict_flight(ball, 150)
		var candidate_slots: Array[String] = []
		for slot in active:
			var p = agents[slot].get("player")
			if own_pass and p == ball.get("attacker_player"):
				continue
			candidate_slots.append(slot)
		if candidate_slots.is_empty():
			candidate_slots = active
		var chosen := ""
		var chosen_info := {}
		if own_pass:
			# 我方传球/投篮：传前意图里的接球者优先；否则最佳能接者
			var intended := _ball_intended_receiver(team)
			if intended != "" and candidate_slots.has(intended):
				chosen = intended
				chosen_info = _intercept_for_slot(slot_info(intended), team, pred)
		if chosen == "":
			var best_eta := INF
			for slot in candidate_slots:
				var info := _intercept_for_slot(slot_info(slot), team, pred)
				if bool(info.get("supported", false)) and float(info.get("eta_slack", -999.0)) > -100.0:
					var cost: float = float(info.get("reach_ticks", 9999.0)) - float(info.get("arrive_ticks", 0.0)) * 0.35
					if cost < best_eta:
						best_eta = cost
						chosen = slot
						chosen_info = info
		if chosen == "":
			chosen = candidate_slots[0]
			chosen_info = _intercept_for_slot(slot_info(chosen), team, pred)
			chosen_info["supported"] = false
		var itarget: Vector2 = chosen_info.get("pos", (ball as Node2D).global_position)
		tasks.append({"kind": "INTERCEPT_BALL", "target_pos": itarget, "target_slot": "", "task_id": "intercept_" + team, "cost_mult": 0.75, "requested_slot": chosen, "force_requested": true})
		# 其余：防守保护或第二接应
		for slot in active:
			if slot == chosen:
				continue
			var p = agents[slot].get("player")
			if own_pass:
				var off := _offer_position(slot, p, p)
				offer_assign[slot] = off
				assignments[slot] = {"kind": "OFFER_PASS", "target_pos": off, "target_slot": "", "task_id": "offer_" + slot, "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
			else:
				var cover := FieldModel.clamp_legal(our_base.lerp(itarget, 0.32), team, false, 24.0)
				tasks.append({"kind": "COVER_BEHIND", "target_pos": cover, "target_slot": "", "task_id": "cover_" + slot, "cost_mult": 1.05, "requested_slot": slot, "force_requested": true})
	else:
		# 空球/无人持球：一人取球，其余保持合法接应位
		var bp: Vector2 = (ball as Node2D).global_position if ball != null else FieldModel.own_inner_center(team)
		var pick_slot := _best_bidder(team, active, bp, "")
		if pick_slot != "":
			tasks.append({"kind": "INTERCEPT_BALL", "target_pos": FieldModel.clamp_legal(bp, team, false, 14.0), "target_slot": "", "task_id": "loose_" + team, "cost_mult": 0.8})
		for slot in active:
			if slot == pick_slot:
				continue
			var p = agents[slot].get("player")
			var off2 := _offer_position(slot, p, p)
			offer_assign[slot] = off2
			assignments[slot] = {"kind": "REGROUP", "target_pos": off2, "target_slot": "", "task_id": "regroup_" + slot, "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
	
	# 任务竞价：小规模穷举（任务数≤3，席位≤3），最小总代价；同分固定席位顺序
	var bid_tasks: Array[Dictionary] = []
	for t in tasks:
		if t.has("requested_slot") and t.has("force_requested"):
			var rs := str(t["requested_slot"])
			if active.has(rs):
				assignments[rs] = {"kind": str(t["kind"]), "target_pos": t["target_pos"], "target_slot": str(t.get("target_slot", "")), "task_id": str(t["task_id"]), "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
				summary["tasks"].append({"kind": str(t["kind"]), "slot": rs, "target": t["target_pos"]})
			continue
		bid_tasks.append(t)
	var free_slots: Array[String] = []
	for slot in active:
		if not assignments.has(slot):
			free_slots.append(slot)
	if not bid_tasks.is_empty() and not free_slots.is_empty():
		var best_cost := INF
		var best_assign: Dictionary = {}
		_search_bid(team, bid_tasks, 0, free_slots, {}, 0.0, best_cost, best_assign)
		best_cost = float(best_assign.get("_cost", INF))
		for slot in best_assign.keys():
			if slot == "_cost":
				continue
			var ai: int = int(best_assign[slot])
			var t: Dictionary = bid_tasks[ai]
			assignments[slot] = {"kind": str(t["kind"]), "target_pos": t["target_pos"], "target_slot": str(t.get("target_slot", "")), "task_id": str(t["task_id"]), "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
			summary["tasks"].append({"kind": str(t["kind"]), "slot": slot, "target": t["target_pos"]})
	# 未分配任务留给最近的接应/补位，避免空转（以及已流放球员只走合法外场）
	for slot in active:
		if assignments.has(slot):
			continue
		var p = agents[slot].get("player")
		if p == owner:
			continue
		var fallback_pos := _offer_position(slot, p, owner if owner != null and is_instance_valid(owner) else p)
		assignments[slot] = {"kind": "OFFER_PASS" if owner_team == team and owner != null else "REGROUP", "target_pos": fallback_pos, "target_slot": "", "task_id": "auto_" + slot, "expires_tick": tick + int(config.get("task_ttl_ticks", 36))}
	# FOLLOW_UP：控制/增益窗口内让未持球队友靠向目标施压（并提示持球终结）
	if follow_slot != "":
		var penalty: int = int(assignments.size())
		for slot in active:
			var p = agents[slot].get("player")
			if slot == str(follow.get("by", "")) or p == owner:
				continue
			var target_node = _player_by_slot(follow_slot)
			if target_node == null or not is_instance_valid(target_node) or bool(target_node.get("is_defeated")):
				continue
			var epos: Vector2 = (target_node as Node2D).global_position
			var ppos := epos + (our_base - epos).normalized() * 75.0
			ppos = FieldModel.clamp_legal(ppos, team, bool(p.get("is_penalized")), 16.0)
			assignments[slot] = {"kind": "FOLLOW_UP", "target_pos": ppos, "target_slot": follow_slot, "task_id": "follow_" + slot, "expires_tick": int(follow.get("until_tick", tick + 30))}
			break
	stats["task_assignments"] = int(stats.get("task_assignments", 0)) + active.size()
	return {"assignments": assignments, "summary": summary}


func slot_info(slot: String) -> String:
	return slot


func _search_bid(team: String, tasks: Array, idx: int, free_slots: Array[String], assigned: Dictionary, cost: float, best_cost_ref: float, best_assign: Dictionary) -> void:
	if idx >= tasks.size():
		if cost + 0.000001 < float(best_assign.get("_cost", INF)):
			var copy := assigned.duplicate()
			copy["_cost"] = cost
			best_assign.clear()
			for k in copy.keys():
				best_assign[k] = copy[k]
		return
	var t: Dictionary = tasks[idx]
	for slot in free_slots:
		if assigned.has(slot):
			continue
		var c := _bid_cost(team, slot, t)
		if c >= INF * 0.5:
			continue
		if cost + c >= float(best_assign.get("_cost", INF)):
			continue
		assigned[slot] = idx
		_search_bid(team, tasks, idx + 1, free_slots, assigned, cost + c, best_cost_ref, best_assign)
		assigned.erase(slot)


func _bid_cost(team: String, slot: String, task: Dictionary) -> float:
	if not agents.has(slot):
		return INF
	var p = agents[slot].get("player")
	if p == null or not is_instance_valid(p):
		return INF
	var target_pos: Vector2 = task["target_pos"]
	var penalized: bool = bool(p.get("is_penalized"))
	if not FieldModel.legal(target_pos, team, penalized, 10.0):
		return INF
	var spd: float = float(p.get("speed"))
	if p.has_method("_get_effective_value"):
		spd = float(p._get_effective_value("speed", spd))
	spd = maxf(spd, 40.0)
	var dist: float = (p as Node2D).global_position.distance_to(target_pos)
	var eta_ticks: float = dist / spd * float(Contracts.PHYSICS_HZ)
	var mult: float = float(task.get("cost_mult", 1.0))
	# 同距离偏向低体力负担/符合当前角色倾向；不禁止任何角色承接
	var bias: float = 0.0
	var prof = agents[slot].get("profile")
	if prof != null:
		var role := str(prof.get("role"))
		if str(task.get("kind", "")) == "CONTEST_CARRIER" and role == "defender":
			bias = -8.0
		elif str(task.get("kind", "")) == "OFFER_PASS" and role == "attacker":
			bias = -6.0
		elif str(task.get("kind", "")) == "MARK_RECEIVER" and role == "supporter":
			bias = -4.0
	return eta_ticks * mult + bias


func _best_bidder(team: String, active: Array[String], target: Vector2, excluded: String) -> String:
	var best := ""
	var best_c := INF
	for slot in active:
		if excluded != "" and (slot == excluded or excluded.contains(slot)):
			continue
		var c := _bid_cost(team, slot, {"target_pos": target, "kind": "", "cost_mult": 1.0})
		if c < best_c - 0.0001:
			best_c = c
			best = slot
	return best


func _intercept_for_slot(slot: String, team: String, pred: Dictionary) -> Dictionary:
	if not agents.has(slot):
		return {"supported": false, "pos": Vector2.ZERO}
	var p = agents[slot].get("player")
	var penalized: bool = bool(p.get("is_penalized"))
	var start: Vector2 = (p as Node2D).global_position
	var spd: float = float(p.get("speed"))
	if p.has_method("_get_effective_value"):
		spd = float(p._get_effective_value("speed", spd))
	spd = maxf(spd, 40.0)
	if not bool(pred.get("supported", false)) or not (pred.get("samples", []) is Array) or (pred["samples"] as Array).is_empty():
		var bp: Vector2 = (ball as Node2D).global_position if ball != null else start
		return {"supported": false, "pos": FieldModel.clamp_legal(bp, team, penalized, 14.0), "reach_ticks": start.distance_to(bp) / spd * 60.0, "arrive_ticks": 0.0, "eta_slack": -999.0}
	var samples: Array = pred["samples"]
	var best_pos: Vector2 = samples[samples.size() - 1]["pos"]
	var best_arrive: float = 0.0
	var best_reach: float = start.distance_to(best_pos) / spd * 60.0
	var found_legal := false
	var chosen_sample: Dictionary = {}
	for s in samples:
		var sp: Vector2 = s["pos"]
		if not FieldModel.legal(sp, team, penalized, 12.0):
			continue
		var t_ticks: float = float(s["t"]) * 60.0
		var reach: float = start.distance_to(sp) / spd * 60.0
		if not found_legal:
			best_pos = sp
			best_arrive = t_ticks
			best_reach = reach
			chosen_sample = s
			found_legal = true
		if reach <= t_ticks + 10.0:
			best_pos = sp
			best_arrive = t_ticks
			best_reach = reach
			chosen_sample = s
			break
		# 还追不上就继续后面的采样点（提前量）
		best_pos = sp
		best_arrive = t_ticks
		best_reach = reach
		chosen_sample = s
	if not found_legal:
		best_pos = FieldModel.clamp_legal(best_pos, team, penalized, 14.0)
		best_reach = start.distance_to(best_pos) / spd * 60.0
	return {
		"supported": bool(pred.get("supported", false)),
		"pos": best_pos,
		"arrive_ticks": best_arrive,
		"reach_ticks": best_reach,
		"eta_slack": best_arrive - best_reach,
		"sample_time": float(chosen_sample.get("t", 0.0)) if not chosen_sample.is_empty() else 0.0
	}


func _ball_intended_receiver(team: String) -> String:
	var ts: Dictionary = teams[team]
	var intent: Dictionary = ts.get("pass_intent", {})
	if intent.is_empty():
		return ""
	if tick > int(intent.get("until_tick", -1)):
		ts.erase("pass_intent")
		return ""
	var current_seq: int = int(ball.get("flight_seq")) if ball != null and ball.get("flight_seq") != null else -1
	if int(intent.get("flight_seq", -2)) != current_seq:
		ts.erase("pass_intent")
		return ""
	return str(intent.get("receiver_slot", ""))


func _offer_position(slot: String, p: Node, carrier: Node) -> Vector2:
	var team := str(p.get("team"))
	var my_pos: Vector2 = (p as Node2D).global_position
	var penalized: bool = bool(p.get("is_penalized"))
	if penalized:
		var c := Vector2(445.0, 0.0) if team == "a" else Vector2(-445.0, 0.0)
		var yoff: float = -110.0 if int(agents.get(slot, {}).get("index", 0)) == 0 else 110.0
		return FieldModel.clamp_legal(c + Vector2(0.0, yoff), team, true, 18.0)
	var cpos: Vector2 = (carrier as Node2D).global_position if carrier != null and is_instance_valid(carrier) else my_pos
	var fwd := FieldModel.attack_dir(team)
	var side := Vector2(-fwd.y, fwd.x)
	var sign_s: float = -1.0 if int(agents.get(slot, {}).get("index", 0)) % 2 == 0 else 1.0
	var raw_candidates: Array[Vector2] = [
		cpos + fwd * 65.0 + side * 132.0 * sign_s,
		cpos + fwd * 20.0 - side * 138.0 * sign_s,
		cpos - fwd * 30.0 + side * 155.0 * sign_s,
		cpos + fwd * 125.0 - side * 118.0 * sign_s,
		cpos + fwd * 178.0 + side * 72.0 * sign_s,
		cpos - fwd * 52.0 - side * 120.0 * sign_s
	]
	var enemies := _team_enemy_nodes_recent(team)
	if enemies.is_empty():
		enemies = _other_node_team_nodes(team)
	var best := FieldModel.clamp_legal(raw_candidates[0], team, false, 22.0)
	var best_score := -INF
	for rc in raw_candidates:
		var cand: Vector2 = FieldModel.clamp_legal(rc, team, false, 22.0)
		if not FieldModel.legal(cand, team, false, 18.0):
			continue
		if _segment_blocked(cpos, cand, 12.0):
			continue
		var score: float = 0.0
		var progress: float = (cand.x - FieldModel.own_baseline(team).x) * fwd.x / 380.0
		score += progress * 0.55
		var dcar: float = cpos.distance_to(cand)
		score += clampf(1.0 - absf(dcar - 150.0) / 170.0, -0.5, 1.0) * 0.45
		var open_d := 210.0
		for e in enemies:
			if e == null or not is_instance_valid(e) or bool(e.get("is_defeated")):
				continue
			var ep: Vector2 = (e as Node2D).global_position
			open_d = minf(open_d, ep.distance_to(cand))
			var lane_d: float = FieldModel.point_to_segment_distance(ep, cpos, cand)
			if lane_d < 48.0:
				score -= (48.0 - lane_d) / 48.0 * 0.9
		score += clampf(open_d / 180.0, 0.0, 1.0) * 0.6
		# 与当前站位距离成本小
		score -= my_pos.distance_to(cand) / 1400.0
		if score > best_score + 0.0001:
			best_score = score
			best = cand
	return best


func _get_task_target(slot: String, p: Node) -> Vector2:
	var team := str(p.get("team"))
	var asg: Dictionary = teams[team].get("assignments", {})
	if asg.has(slot):
		var t: Dictionary = asg[slot]
		if tick <= int(t.get("expires_tick", tick + 1)):
			var target: Vector2 = t.get("target_pos", (p as Node2D).global_position)
			var penalized: bool = bool(p.get("is_penalized"))
			if FieldModel.legal(target, team, penalized, 6.0):
				return target
	# 任务过期时，用均衡占位兜底
	if bool(p.get("is_penalized")):
		return FieldModel.clamp_legal(Vector2(445.0, 0.0) if team == "a" else Vector2(-445.0, 0.0), team, true, 20.0)
	return FieldModel.default_hold_pos(team, int(agents.get(slot, {}).get("index", 0)), "balanced")


# ======================================================================
# Obstacles & navigation (L1/L3)
# ======================================================================

func _obstacle_list() -> Array:
	if bm == null:
		return []
	var mgr = bm.get("obstacle_manager")
	if mgr == null or not is_instance_valid(mgr):
		return []
	var list = mgr.get("obstacles")
	if list is Array:
		return list
	return []


func _obstacle_halves(obs: Node) -> Vector2:
	for c in obs.get_children():
		if c is CollisionShape2D:
			var s: Vector2 = FieldModel.rect_size_of_shape(c as CollisionShape2D)
			if s.length_squared() > 1.0:
				return s * 0.5
	var cw = obs.get("_cached_width")
	var ch = obs.get("_cached_height")
	if cw != null and ch != null:
		return Vector2(float(cw), float(ch)) * 0.5
	return Vector2.ZERO


func _obstacle_blocks(obs: Node, pos: Vector2, radius: float) -> bool:
	if obs == null or not is_instance_valid(obs) or not (obs is Node2D):
		return false
	var half := _obstacle_halves(obs)
	if half.length_squared() < 0.01:
		return false
	var local: Vector2 = (obs as Node2D).to_local(pos)
	return absf(local.x) <= half.x + radius and absf(local.y) <= half.y + radius


func _is_blocked_for_nav(pos: Vector2) -> bool:
	for obs in _obstacle_list():
		if _obstacle_blocks(obs, pos, 15.0):
			return true
	return false


func _segment_blocked(a: Vector2, b: Vector2, radius: float = 16.0) -> bool:
	var d: float = a.distance_to(b)
	if d <= 0.01:
		return false
	var steps: int = maxi(2, int(ceil(d / 16.0)))
	for i in range(1, steps + 1):
		var pt := a.lerp(b, float(i) / float(steps))
		for obs in _obstacle_list():
			if _obstacle_blocks(obs, pt, radius):
				return true
	return false


func _follow_path(slot: String, p: Node, target: Vector2, delta: float, mutate: bool) -> Dictionary:
	var team := str(p.get("team"))
	var penalized: bool = bool(p.get("is_penalized"))
	var pos: Vector2 = (p as Node2D).global_position
	var tgt: Vector2 = FieldModel.clamp_legal(target, team, penalized, 8.0)
	var a: Dictionary = actions[slot]
	var need_repath: bool = true
	var path: Array = a.get("path", [])
	if not path.is_empty():
		var old_target: Vector2 = a.get("path_target", Vector2.INF)
		if old_target.distance_to(tgt) <= 26.0 and tick - int(a.get("path_tick", -99999)) < 18:
			need_repath = false
	if need_repath:
		var res := NavGrid.find_path(pos, tgt, team, penalized, float(config.get("nav_cell_size", 20.0)), int(config.get("nav_max_expansions", 1024)), Callable(self, "_is_blocked_for_nav"))
		stats["nav_paths"] = int(stats.get("nav_paths", 0)) + 1
		stats["nav_expansions"] = int(stats.get("nav_expansions", 0)) + int(res.get("expansions", 0))
		if bool(res.get("ok", false)):
			var sm := NavGrid.smooth_path(res["path"], team, penalized, Callable(self, "_is_blocked_for_nav"))
			path = sm
			a["path"] = path
			a["path_tgt"] = tgt
		else:
			stats["nav_failures"] = int(stats.get("nav_failures", 0)) + 1
			path = [tgt]
			a["path"] = path
			a["nav_fail_reason"] = str(res.get("reason", ""))
		a["path_target"] = tgt
		a["path_tick"] = tick
	# 取路径下一个点
	var wp: Vector2 = tgt
	while path.size() > 0 and pos.distance_to(path[0]) <= 11.0:
		path.pop_front()
	if path.size() > 0:
		wp = path[0]
	else:
		wp = tgt
	var to_wp: Vector2 = wp - pos
	var dist_wp: float = to_wp.length()
	var speed: float = float(p.get("speed"))
	if p.has_method("_get_effective_value"):
		speed = float(p._get_effective_value("speed", speed))
	speed = maxf(speed * 0.92, 40.0)
	var dist_final: float = pos.distance_to(tgt)
	var vel := Vector2.ZERO
	if dist_wp > 2.0 and dist_final > 5.0:
		var sp: float = speed
		if path.size() <= 1:
			sp = minf(speed, dist_final / maxf(delta, 0.0001) * 0.7)
		vel = to_wp.normalized() * sp
	return {"velocity": vel, "target": tgt, "waypoint": wp, "dist": dist_final, "path_size": path.size()}


# ======================================================================
# Skill agent (L3)
# ======================================================================

func _update_skill_agents() -> void:
	var period: int = int(config.get("skill_eval_period_ticks", 6))
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		if not _gate(p, "ai"):
			continue
		if bool(p.get("is_carrying_ball")):
			continue  # 持球侧的启动型技能在 carrier action 里和启动同帧评估
		var a: Dictionary = actions[slot]
		if tick < int(a.get("next_skill_tick", 0)):
			continue
		a["next_skill_tick"] = tick + period
		var choice := _best_skill(slot, p, false)
		a["last_choice"] = choice.duplicate(true)
		if bool(choice.get("ok", false)):
			_submit_cast(slot, p, str(choice.skill_id), choice.get("target_data", {}).duplicate(true), choice)


func _best_skill(slot: String, p: Node, allow_launch: bool) -> Dictionary:
	var best := {"ok": false, "value": 0.0, "skill_id": "", "target_data": {}, "reason": "none"}
	var a: Dictionary = actions[slot]
	var equipped: Array = p.get("equipped_skills") if p.get("equipped_skills") is Array else []
	stats["skill_evaluations"] = int(stats.get("skill_evaluations", 0)) + 1
	for sid_v in equipped:
		var sid := str(sid_v)
		var model := _model_of(sid)
		if str(model.get("support", "")) != "full":
			continue
		var op := str(model.get("operator", "OP_AUTO"))
		if op == "OP_MIDFLY" or op == "OP_TOGGLE":
			continue
		if tick < int(a.get("backoff", {}).get(sid, 0)):
			continue
		var castab := SkillCatalog.get_castability(p, sid, spirit_system, model)
		if not bool(castab.get("ok", false)):
			continue
		var score := _score_skill(slot, p, model, castab, allow_launch)
		var value: float = float(score.get("value", 0.0))
		stats["skill_candidates"] = int(stats.get("skill_candidates", 0)) + 1
		if value <= float(best.get("value", 0.0)) + float(config.get("tie_epsilon", 0.000001)):
			continue
		if value < float(config.get("min_cast_advantage", 0.02)):
			continue
		best = {
			"ok": true, "value": value, "skill_id": sid,
			"target_data": score.get("target_data", {}), "classes": score.get("classes", []),
			"reason": "net_value", "cost": float(castab.get("cost", 0.0))
		}
	return best


func _enemy_status_blocks_control(e: Node, tag: String) -> bool:
	# 根/减速已生效时不重复投资本控制（据此优先其他目标）
	if e == null or not is_instance_valid(e) or not e.has_method("is_status_active"):
		return false
	if tag == "player_root" and bool(e.is_status_active("rooted")):
		return true
	return false


func _score_skill(slot: String, p: Node, model: Dictionary, castab: Dictionary, allow_launch: bool) -> Dictionary:
	var vis := _visible_enemy_nodes(slot, p)
	var carrying: bool = bool(p.get("is_carrying_ball"))
	var team := str(p.get("team"))
	var pos: Vector2 = (p as Node2D).global_position
	var total: float = 0.0
	var classes: Array[String] = []
	var target_data: Dictionary = {}
	var target_enemy: Node = null
	var has_launch_only := true
	for eff in model.get("effects", []):
		if str(eff.get("effect_class", "")) != "ball_launch":
			has_launch_only = false
			break
	if allow_launch:
		if not carrying or not has_launch_only or vis.is_empty():
			return {"value": 0.0, "target_data": {}, "classes": []}
	else:
		if has_launch_only:
			return {"value": 0.0, "target_data": {}, "classes": []}
		# 带负面球修饰的复合控制技，不主动把自身下一球打残（除非已在持球且收益覆盖；本批保守跳过）
		if carrying:
			for eff in model.get("effects", []):
				if str(eff.get("tag_id", "")) == "ball_dmg_down_pct":
					return {"value": 0.0, "target_data": {}, "classes": []}
	var best_t := -INF
	if not vis.is_empty():
		for e in vis:
			var ep: Vector2 = (e as Node2D).global_position
			var d: float = pos.distance_to(ep)
			var val: float = 0.0
			val += 0.35 if bool(e.get("is_carrying_ball")) else 0.0
			val += clampf(1.0 - d / 420.0, 0.0, 1.0) * 0.25
			val += (1.0 - float(e.get("stamina")) / maxf(1.0, float(e.get("max_stamina")))) * 0.2
			if d > 440.0:
				val -= 0.4
			if val > best_t:
				best_t = val
				target_enemy = e
	var enemy_ctl: Array = []
	for eff in model.get("effects", []):
		var tag := str(eff.get("tag_id", ""))
		var prm: Dictionary = eff.get("params", {})
		var cls := str(eff.get("effect_class", ""))
		if not classes.has(cls):
			classes.append(cls)
		match cls:
			"ball_launch":
				if not allow_launch or carrying == false or vis.is_empty():
					continue
				match tag:
					"ball_dmg_up_pct":
						total += 0.45 + float(prm.get("value", 0.0)) / 100.0 * 0.8
					"ball_speed_up_pct":
						total += 0.25 + maxf(0.0, float(prm.get("multiplier", 1.0)) - 1.0) * 0.9
					"ball_range_up":
						total += 0.25
					"ball_dmg_down_pct":
						total -= 0.3 + float(prm.get("value", 0.0)) / 100.0 * 0.4
					"field_zone_danger":
						total += 0.35
					"player_mark_apply":
						total += 0.22
					"ball_manual_steering":
						total += 0.30
					"enhance_next":
						var has_balls: bool = (p.get("summons") is Array and not (p.get("summons") as Array).is_empty())
						total += 0.22 if has_balls else 0.0
			"enemy_control":
				if target_enemy == null or bool(_enemy_status_blocks_control(target_enemy, tag)):
					continue
				enemy_ctl.append(eff)
				var dur := float(prm.get("duration", 1.0))
				var base := 0.62 if tag == "player_root" else 0.42
				total += base + clampf(dur, 0.0, 4.0) * 0.06 + (best_t if best_t > -INF else 0.0)
			"self_buff":
				var sta: float = float(p.get("stamina")) / maxf(1.0, float(p.get("max_stamina")))
				var near := 9999.0
				for e in vis:
					near = minf(near, pos.distance_to((e as Node2D).global_position))
				var risk: float = 1.0 - clampf(near / 240.0, 0.0, 1.0)
				match tag:
					"player_hp_regen":
						var missing: float = 1.0 - sta
						if missing > 0.12:
							total += missing * (1.1 + float(prm.get("duration", 5.0)) * 0.08)
					"player_def_up_pct", "player_def_up_flat":
						if risk > 0.15 or sta < 0.7:
							total += 0.30 + risk * 0.35 + (1.0 - sta) * 0.3
					"player_atk_up_pct":
						if carrying or _team_has_ball(team):
							total += 0.50 + risk * 0.3
						else:
							total -= 0.2
					"player_spd_up_pct":
						if risk > 0.15 or (not carrying and _team_has_ball(team)):
							total += 0.26 + risk * 0.3
						else:
							total -= 0.08
					"player_stealth":
						if risk > 0.1 or sta < 0.65:
							total += 0.34 + risk * 0.3
						else:
							total -= 0.1
			"combo_setup":
				if _combo_partner_near(p, prm):
					total += 0.5
			"field_wall":
				var enemy_owner = ball.get("owner_player") if ball != null else null
				var enemy_has: bool = enemy_owner != null and is_instance_valid(enemy_owner) and str(enemy_owner.get("team")) != team
				if not enemy_has:
					total -= 0.2
					continue
				var epos: Vector2 = (enemy_owner as Node2D).global_position
				var basep := FieldModel.own_baseline(team)
				var wall_pos: Vector2 = FieldModel.clamp_legal(epos.lerp(basep, 0.34), team, false, 40.0)
				# 只在自己半场且不挡自己人脚下
				if not FieldModel.legal(wall_pos, team, false, 36.0):
					wall_pos = FieldModel.clamp_legal(wall_pos, team, false, 50.0)
				target_data["field_position"] = wall_pos
				target_data["target_position"] = wall_pos
				var dist_edge: float = maxf(0.0, wall_pos.distance_to(basep) - 80.0)
				total += 0.98 - dist_edge / 600.0 + (0.15 if vis.size() >= 2 else 0.0)
			"field_zone":
				if tag == "field_zone_energy_path":
					var enemy_owner2 = ball.get("owner_player") if ball != null else null
					var own_has: bool = (enemy_owner2 != null and is_instance_valid(enemy_owner2) and str(enemy_owner2.get("team")) == team) or (ball != null and bool(ball.get("is_active")) and ball.get("attacker_player") != null and str(ball.get("attacker_player").get("team")) == team)
					var has_sums: bool = p.get("summons") is Array and not (p.get("summons") as Array).is_empty()
					if own_has or has_sums:
						total += 0.50 if has_sums else 0.26
						var fwd := FieldModel.attack_dir(team)
						target_data["field_position"] = FieldModel.clamp_legal(pos + fwd * 120.0, team, bool(p.get("is_penalized")), 40.0)
						target_data["target_position"] = target_data["field_position"]
					else:
						return {"value": 0.0, "target_data": {}, "classes": []}
				else:
					total += 0.1
			"summon":
				var sm = bm.get_node_or_null("SummonManager") if bm != null else null
				if sm == null:
					continue
				var pid: int = p.get_instance_id()
				var owned: Array = sm.get_summons_of(pid) if sm.has_method("get_summons_of") else []
				match tag:
					"summon_spawn":
						var tid := str(prm.get("summon_type", prm.get("type_id", "")))
						if tid.begins_with("fenny_"):
							continue  # 白球由已登记补充器+专属指挥链处理，不重复召唤
						var tdefs: Dictionary = sm.get("_types") if sm.get("_types") is Dictionary else {}
						var limit: int = int((sm.get("_limits") as Dictionary).get(tid, int(_safe_dict(tdefs.get(tid, {})).get("active_limit", 6)))) if sm.get("_limits") is Dictionary else int(_safe_dict(tdefs.get(tid, {})).get("active_limit", 6))
						var have: int = 0
						for ent in owned:
							if ent != null and is_instance_valid(ent) and str(ent.get("summon_type")) == tid:
								have += 1
						if have >= limit:
							continue
						var enemy_owner3 = ball.get("owner_player") if ball != null else null
						var enemy_has3: bool = enemy_owner3 != null and is_instance_valid(enemy_owner3) and str(enemy_owner3.get("team")) != team
						var own_has3: bool = _team_has_ball(team)
						var enemy_near: bool = false
						for e in _team_enemy_nodes_recent(team):
							if pos.distance_to((e as Node2D).global_position) < 260.0:
								enemy_near = true
								break
						if tid == "shuimu_shark_def":
							if enemy_has3 or enemy_near:
								total += 0.96 + (0.12 if enemy_has3 else 0.0)
							else:
								continue
						elif tid == "shuimu_shark_att":
							if own_has3 or enemy_near or (ball != null and not bool(ball.get("is_active")) and (ball.get("owner_player") == null or not is_instance_valid(ball.get("owner_player")))):
								total += 0.86 + (0.16 if own_has3 else 0.0)
							else:
								continue
						else:
							total += 0.2
					"summon_merge":
						var result_type := str(prm.get("result_type", ""))
						var need: int = maxi(2, int(prm.get("need_count", 2)))
						var zman = bm.get("field_zone_manager") if bm != null else null
						if result_type.is_empty() or zman == null or not zman.has_method("is_in_energy_path"):
							continue
						var candidates: Array = []
						for ent in owned:
							if ent != null and is_instance_valid(ent) and str(ent.get("summon_type")) != result_type and bool(zman.is_in_energy_path((ent as Node2D).global_position)):
								candidates.append(ent)
						if candidates.size() >= need:
							total += 0.94
						else:
							continue
					"summon_limit_up":
						# 魔术无上限持续期内不重复投资（重复放会叠多个限时账本/重复登记补充器）；
						# 召唤管理器注册口也已幂等去重，这里是 AI 决策层的第一道闸。
						var limit_buff_active := false
						var limit_ledgers: Array = sm.get("_limit_restores") if sm.get("_limit_restores") is Array else []
						for lr in limit_ledgers:
							if lr is Dictionary and str((lr as Dictionary).get("type_id", "")).begins_with("fenny_magic_ball_"):
								limit_buff_active = true
								break
						if limit_buff_active:
							continue
						var balls_have: int = 0
						for ent in owned:
							if ent != null and is_instance_valid(ent) and str(ent.get("summon_type")).contains("fenny_magic_ball"):
								balls_have += 1
						if balls_have >= 2 and float(p.get("spirit_energy")) >= float(castab.get("cost", 0.0)) + 15.0:
							total += 0.72
						else:
							continue
					_:
						continue
	# 对显式目标：优先攻击类/控制，给 target_data 让执行层按原规则判
	if target_enemy != null and not enemy_ctl.is_empty():
		var lead_s: float = 0.0
		if model.get("delivery") is Dictionary:
			var deliv: Dictionary = model["delivery"]
			lead_s = float(deliv.get("windup", 0.0)) + float(deliv.get("duration", 0.0)) * 0.52
		var tvel: Vector2 = (target_enemy as Node2D).velocity if (target_enemy as Node2D).get("velocity") is Vector2 else Vector2.ZERO
		var lead_pos: Vector2 = (target_enemy as Node2D).global_position + tvel.limit_length(260.0) * minf(lead_s, 1.3) * 0.8
		lead_pos = FieldModel.clamp_legal(lead_pos, _other_team(team), bool(target_enemy.get("is_penalized")), 12.0)
		target_data["target_player_id"] = target_enemy.get_instance_id()
		target_data["target_position"] = lead_pos
		target_data["target_mode"] = str(model.get("operator", "OP_AUTO"))
	# 资源机会成本：花掉的能量/冷却的未来选择价值
	var cost := float(castab.get("cost", 0.0))
	total -= cost * _weight("resource_energy")
	total -= float(model.get("cooldown", 0.0)) * _weight("cooldown_future")
	# 目标已受控/收益低时显式风险折减
	if not enemy_ctl.is_empty() and total < 0.0:
		total = total
	# 标签/技能卡缺语义已由 catalog 排掉；此处仍要求 delivery 有合法落点
	if model.get("delivery") is Dictionary and not target_data.has("target_position"):
		return {"value": 0.0, "target_data": {}, "classes": classes}
	total += _combo_skill_bonus(slot, str(model.get("skill_id", "")))
	return {"value": total, "target_data": target_data, "classes": classes}


func _combo_partner_near(p: Node, params: Dictionary) -> bool:
	var cid := str(params.get("combo_id", ""))
	var role := str(params.get("role", ""))
	if cid.is_empty() or role.is_empty():
		return false
	var team := str(p.get("team"))
	var ppos: Vector2 = (p as Node2D).global_position
	for other in _all_team_nodes(team):
		if other == null or other == p or not is_instance_valid(other) or bool(other.get("is_defeated")):
			continue
		if ppos.distance_to((other as Node2D).global_position) > float(params.get("combo_range", 150.0)):
			continue
		for sid_v in other.get("equipped_skills") if other.get("equipped_skills") is Array else []:
			var om := _model_of(str(sid_v))
			for eff in om.get("effects", []):
				if str(eff.get("tag_id", "")) == "player_combo_ready":
					var op: Dictionary = eff.get("params", {})
					if str(op.get("combo_id", "")) == cid and str(op.get("role", "")) != role:
						return true
	return false


func _submit_cast(slot: String, p: Node, skill_id: String, target_data: Dictionary, choice: Dictionary = {}) -> bool:
	if not _gate(p, "ai"):
		return false
	var model := _model_of(skill_id)
	var castab := SkillCatalog.get_castability(p, skill_id, spirit_system, model)
	if not bool(castab.get("ok", false)):
		var reason := str(castab.get("reason", "unavailable"))
		var rej: Dictionary = stats.get("rejections", {})
		rej[reason] = int(rej.get(reason, 0)) + 1
		actions[slot]["backoff"][skill_id] = tick + int(config.get("cast_backoff_ticks", 6))
		return false
	var pid: int = p.get_instance_id()
	_ensure_signal_connection()
	var session: Dictionary = {
		"skill_id": skill_id, "cost": float(castab.get("cost", 0.0)), "operator": str(castab.get("operator", "")),
		"issued_tick": tick, "submitted_ok": false, "target_data": target_data.duplicate(true), "value": float(choice.get("value", 0.0))
	}
	_pending_casts[slot] = session
	stats["skill_submitted"] = int(stats.get("skill_submitted", 0)) + 1
	var ok: bool = bool(spirit_system.use_skill(pid, skill_id, target_data))
	if _pending_casts.has(slot):
		# 同步信号未到（例如旧链拒绝），以入口返回为准
		session["submitted_ok"] = ok
		_pending_casts.erase(slot)
	if ok:
		cast_sessions[slot] = session
		stats["skill_success"] = int(stats.get("skill_success", 0)) + 1
		actions[slot]["last_choice"] = choice.duplicate(true)
		actions[slot]["next_skill_tick"] = tick + int(config.get("skill_eval_period_ticks", 6))
		_register_followup(slot, p, model, target_data)
		_note_skill_stat(skill_id, true)
		_bridge_legacy_cast_stats(skill_id, true, model)
		return true
	else:
		stats["skill_failed"] = int(stats.get("skill_failed", 0)) + 1
		actions[slot]["backoff"][skill_id] = tick + int(config.get("cast_backoff_ticks", 6))
		_note_skill_stat(skill_id, false)
		_bridge_legacy_cast_stats(skill_id, false, model)
		return false


func _note_skill_stat(skill_id: String, ok: bool) -> void:
	var per: Dictionary = stats.get("per_skill", {})
	if not per.has(skill_id):
		per[skill_id] = {"ok": 0, "failed": 0, "last_tick": -1}
		stats["per_skill"] = per
	var row: Dictionary = per[skill_id]
	if ok:
		row["ok"] = int(row.get("ok", 0)) + 1
	else:
		row["failed"] = int(row.get("failed", 0)) + 1
	row["last_tick"] = tick


func _bridge_legacy_cast_stats(skill_id: String, ok: bool, model: Dictionary) -> void:
	# 仅为旧 run_sim 的 [SpiritAIStats] 表提供真实出手观察行（不再决定决策）；
	# v2 自己的机会/拒绝/结果统计在 telemetry，不依赖旧表。
	if ai_manager == null:
		return
	var sm = ai_manager.get("spirit_ai_mgr")
	if sm == null or not sm.has_method("_cast_stats_count"):
		return
	var tags: Array = model.get("tags", [])
	var has_field := false
	var has_ball := false
	var has_player := false
	for tv in tags:
		var tag := str(tv)
		if tag.begins_with("field_"):
			has_field = true
		if tag.begins_with("ball_"):
			has_ball = true
		if tag.begins_with("player_"):
			has_player = true
	sm._cast_stats_count({
		"skill_id": skill_id,
		"skill_data": DataManager.get_skill_by_id(skill_id),
		"has_field_tag": has_field,
		"has_ball_tag": has_ball,
		"has_player_tag": has_player,
	}, ok)


func _ensure_signal_connection() -> void:
	if _signals_connected or spirit_system == null or not spirit_system.has_signal("skill_used"):
		return
	spirit_system.skill_used.connect(_on_spirit_skill_used)
	_signals_connected = true


func _on_spirit_skill_used(skill_id: String, caster_id: int, success: bool) -> void:
	var slot: String = _agent_slots_by_pid.get(caster_id, "")
	if slot.is_empty() and agents.size() > 0:
		for s in agents.keys():
			if agents[s]["player"].get_instance_id() == caster_id:
				slot = s
				break
	if slot.is_empty():
		return
	if success:
		_mark_combo_cast(slot, skill_id)
		_notify_cast_protocol(slot, skill_id)
	if _pending_casts.has(slot):
		var session: Dictionary = _pending_casts[slot]
		if str(session.get("skill_id", "")) == skill_id:
			session["submitted_ok"] = success
			_pending_casts.erase(slot)
	elif cast_sessions.has(slot):
		var cs: Dictionary = cast_sessions[slot]
		if str(cs.get("skill_id", "")) == skill_id:
			cs["signal_success"] = success


func _notify_cast_protocol(slot: String, skill_id: String) -> void:
	if not is_active():
		return
	var caster = _player_by_slot(slot)
	if caster == null or not is_instance_valid(caster):
		return
	var sd: Dictionary = DataManager.get_skill_by_id(skill_id)
	if sd.is_empty():
		return
	var cost: float = float(sd.get("energy_cost", 0.0))
	if cost >= 30.0:
		# 与旧AI同口径：高耗能技成功释放即向队频道广播敌大招预警；对手消费ENEMY_ULT_WARNING回防守。
		_send_protocol_notice(caster, int(CommScript.MsgType.ENEMY_ULT_WARNING), {
			"related_skill_id": skill_id, "ttl": 4.0, "urgency": 0.9
		})
		return
	var model := _model_of(skill_id)
	for eff in model.get("effects", []):
		var cls := str(eff.get("effect_class", ""))
		if cls == "enemy_control" or cls == "field_wall":
			_send_protocol_notice(caster, int(CommScript.MsgType.SKILL_READY), {
				"related_skill_id": skill_id, "ttl": 5.0, "urgency": 0.8
			})
			return


## 团队合击前置编排：只在全队可行动AI能各自立即施放所需技能时登记窗口；
## 不伪造/替代 team_combo_tracker 的真实结算，只给它提供“按窗口准备出手”的上层协同。
func _update_combo_plan(team: String) -> void:
	var ts: Dictionary = teams[team]
	var plan: Dictionary = ts.get("combo_plan", {})
	if not plan.is_empty():
		if bool(plan.get("ready", false)):
			stats["combo_plans_completed"] = int(stats.get("combo_plans_completed", 0)) + 1
			ts["combo_plan"] = {}
			return
		if tick > int(plan.get("until_tick", -1)):
			stats["combo_plans_expired"] = int(stats.get("combo_plans_expired", 0)) + 1
			ts["combo_plan"] = {}
			return
		return
	for def in _team_combo_defs:
		var trigger: Dictionary = def.get("trigger", {}) if def.get("trigger", {}) is Dictionary else {}
		var req: Array = trigger.get("members", []) if trigger.get("members", []) is Array else []
		var chosen: Array[Dictionary] = []
		var used_slots: Dictionary = {}
		var ok := true
		for rm_v in req:
			if not (rm_v is Dictionary):
				continue
			var rm: Dictionary = rm_v
			var sid := str(rm.get("skill_id", ""))
			var role := str(rm.get("role", ""))
			var need: int = maxi(1, int(rm.get("required", 1)))
			for k in range(need):
				var found := ""
				for s in Contracts.SLOTS:
					if not s.begins_with(team) or not agents.has(s) or used_slots.has(s):
						continue
					var ap_player = agents[s].get("player")
					if ap_player == null or not is_instance_valid(ap_player) or bool(ap_player.get("is_defeated")):
						continue
					var equipped: Array = ap_player.get("equipped_skills") if ap_player.get("equipped_skills") is Array else []
					if not equipped.has(sid):
						continue
					var model := _model_of(sid)
					if str(model.get("support", "")) != "full":
						continue
					var castab := SkillCatalog.get_castability(ap_player, sid, spirit_system, model)
					if not bool(castab.get("ok", false)):
						continue
					found = s
					break
				if found == "":
					ok = false
					break
				used_slots[found] = true
				chosen.append({"slot": found, "skill_id": sid, "role": role})
			if not ok:
				break
		if ok and not chosen.is_empty():
			var window_s: float = float(trigger.get("window_seconds", 5.0))
			ts["combo_plan"] = {
				"combo_id": str(def.get("combo_id", "")),
				"members": chosen,
				"casts": {},
				"started_tick": tick,
				"until_tick": tick + Contracts.tick_from_seconds(window_s),
				"ready": false
			}
			stats["combo_plans_started"] = int(stats.get("combo_plans_started", 0)) + 1
			var first_sender = _player_by_slot(str(chosen[0].get("slot", "")))
			if first_sender != null and is_instance_valid(first_sender):
				_send_protocol_notice(first_sender, int(CommScript.MsgType.COMBO_SETUP), {
					"related_skill_id": str(chosen[0].get("skill_id", "")),
					"ttl": minf(6.0, window_s),
					"urgency": 0.7
				})
			return


func _mark_combo_cast(slot: String, skill_id: String) -> void:
	var team := team_of_slot_safe(slot)
	if team == "" or not teams.has(team):
		return
	var plan: Dictionary = teams[team].get("combo_plan", {})
	if plan.is_empty() or bool(plan.get("ready", false)):
		return
	for m_v in plan.get("members", []):
		if not (m_v is Dictionary):
			continue
		var m: Dictionary = m_v
		if str(m.get("slot", "")) == slot and str(m.get("skill_id", "")) == skill_id:
			var casts: Dictionary = plan.get("casts", {}) if plan.get("casts", {}) is Dictionary else {}
			if not casts.has(slot):
				casts[slot] = true
				plan["casts"] = casts
				stats["combo_skills_cast"] = int(stats.get("combo_skills_cast", 0)) + 1
			var all_done := true
			for m2_v in plan.get("members", []):
				if m2_v is Dictionary and not casts.has(str((m2_v as Dictionary).get("slot", ""))):
					all_done = false
					break
			plan["ready"] = all_done
			return


func _combo_skill_bonus(slot: String, skill_id: String) -> float:
	var team := team_of_slot_safe(slot)
	if team == "" or not teams.has(team):
		return 0.0
	var plan: Dictionary = teams[team].get("combo_plan", {})
	if plan.is_empty() or bool(plan.get("ready", false)):
		return 0.0
	var casts: Dictionary = plan.get("casts", {}) if plan.get("casts", {}) is Dictionary else {}
	for m_v in plan.get("members", []):
		if m_v is Dictionary:
			var m: Dictionary = m_v
			if str(m.get("slot", "")) == slot and str(m.get("skill_id", "")) == skill_id and not casts.has(slot):
				return 0.16
	return 0.0


func team_of_slot_safe(slot: String) -> String:
	if slot.length() != 2:
		return ""
	var t := slot.substr(0, 1)
	return t if t == "a" or t == "b" else ""


func _register_followup(slot: String, p: Node, model: Dictionary, target_data: Dictionary) -> void:
	if not target_data.has("target_player_id"):
		return
	var target_id: int = int(target_data.get("target_player_id", -1))
	for eff in model.get("effects", []):
		var tag := str(eff.get("tag_id", ""))
		var prm: Dictionary = eff.get("params", {})
		if tag == "player_root" or tag == "player_move_slow":
			var dur := maxf(float(prm.get("duration", 1.5)), 1.5)
			var team := str(p.get("team"))
			var target_slot := ""
			for s in Contracts.SLOTS:
				if s.begins_with(_other_team(team)):
					var n = _player_by_slot(s)
					if n != null and n.get_instance_id() == target_id:
						target_slot = s
						break
			if target_slot != "":
				teams[team]["followup"] = {
					"target_slot": target_slot, "by": slot,
					"until_tick": tick + Contracts.tick_from_seconds(dur),
					"started_tick": tick, "tag": tag
				}
				stats["followups_started"] = int(stats.get("followups_started", 0)) + 1
				_send_protocol_notice(p, int(CommScript.MsgType.COMBO_SETUP), {
					"related_skill_id": str(model.get("skill_id", tag)),
					"ttl": 6.0,
					"urgency": 0.75
				})
			return


# ======================================================================
# Motor agent (L3) and action arbite (L4)
# ======================================================================

func _update_motors() -> void:
	var delta: float = 1.0 / float(Contracts.PHYSICS_HZ)
	for slot in agents.keys():
		var p = agents[slot].get("player")
		if p == null or not is_instance_valid(p):
			continue
		var a: Dictionary = actions[slot]
		var team := str(p.get("team"))
		var penalized: bool = bool(p.get("is_penalized"))
		# 每 tick 先纠正任何越界漂移（沿用执行层约束的新出口，不让非法状态继续扩散）
		var pos_now: Vector2 = (p as Node2D).global_position
		# 预留 8px 安全边距：既允许物理步进内不擦线，也为违规检查/两帧交叉留缓冲
		if not FieldModel.legal(pos_now, team, penalized, 8.0):
			var safe := FieldModel.clamp_legal(pos_now, team, penalized, 12.0)
			p.set("global_position", safe)
			p.velocity = Vector2.ZERO
			stats["illegal_clamps"] = int(stats.get("illegal_clamps", 0)) + 1
		var ai_gate := _gate(p, "ai")
		if not ai_gate:
			p.velocity = Vector2.ZERO
			continue
		var carrying: bool = bool(p.get("is_carrying_ball"))
		# 待接/接球姿态是防守选项，不因定身/僵直/空中被跳过（被控也能举手接球；只有已击倒/持球不进入）
		var enemy_flight: bool = false
		if ball != null and bool(ball.get("is_active")) and not carrying and not bool(p.get("is_defeated")):
			var bp_att = ball.get("attacker_player")
			if bp_att != null and is_instance_valid(bp_att) and str(bp_att.get("team")) != team:
				enemy_flight = true
		var want_catch_state: bool = enemy_flight or (not carrying and not bool(p.get("is_defeated")) and _defend_order_ready(team))
		if want_catch_state != bool(a.get("desired_catch", false)):
			if want_catch_state and p.has_method("enter_catch_state"):
				p.enter_catch_state()
			elif not want_catch_state and p.has_method("exit_catch_state"):
				p.exit_catch_state()
			a["desired_catch"] = want_catch_state
		# 受控/被击退/僵直/空中由既有机理接管，不抢写
		var p_airborne: bool = bool(p.is_airborne()) if p.has_method("is_airborne") else bool(float(p.get("z_height") if p.get("z_height") != null else 0.0) > 0.0)
		if p_airborne:
			continue
		if float(p.get("_knockback_timer")) > 0.0 or float(p.get("_stagger_timer")) > 0.0:
			continue
		if p.has_method("is_status_active") and (bool(p.is_status_active("stunned")) or bool(p.is_status_active("rooted"))):
			p.velocity = Vector2.ZERO
			continue
		if not _gate(p, "move"):
			p.velocity = Vector2.ZERO
			continue
		if carrying:
			if not bool(a.get("was_carrying", false)):
				a["carry_hold"] = 0
				a["next_skill_tick"] = 0
			a["was_carrying"] = true
			a["carry_hold"] = int(a.get("carry_hold", 0)) + 1
			_update_carrier_action(slot, p, delta)
			continue
		else:
			a["was_carrying"] = false
			a["carry_hold"] = 0
		var target := _get_task_target(slot, p)
		var kind: String = str(a.get("task", {}).get("kind", "")) if a.has("task") else ""
		if teams[team].get("assignments", {}).has(slot):
			kind = str(teams[team]["assignments"][slot].get("kind", ""))
			a["task"] = teams[team]["assignments"][slot]
		# 被来球瞄准且不是主接应：用短侧移/跳跃降低被命中；不绕过决策层
		var evade := _evade_offset(slot, p, target)
		if evade != Vector2.INF:
			target = evade
		var follow := _follow_path(slot, p, target, delta, true)
		var vel: Vector2 = follow["velocity"]
		# 队友分离（只在移动时小量偏置，不破坏合法路径；路径点本身负责绕障）
		vel = _add_separation(slot, p, vel)
		p.velocity = vel
		# 空闲或移动时朝向：移动朝速度，原地朝最近可见敌人/球，维持自然视野锥
		if vel.length_squared() > 25.0:
			p.facing_direction = vel.normalized()
		else:
			var face := _idle_facing_target(slot, p)
			if face != Vector2.ZERO:
				p.facing_direction = face.normalized()
		# 空球落地取球由距离判定（不依赖旧 arrive 状态机）
		if kind == "INTERCEPT_BALL" and ball != null and not bool(ball.get("is_active")):
			var owner = ball.get("owner_player")
			if owner == null or not is_instance_valid(owner):
				if (p as Node2D).global_position.distance_to((ball as Node2D).global_position) <= 26.0:
					ball.return_to_player(p)


func _add_separation(slot: String, p: Node, vel: Vector2) -> Vector2:
	if vel.length_squared() < 1.0:
		return vel
	var team := str(p.get("team"))
	var ppos: Vector2 = (p as Node2D).global_position
	var push := Vector2.ZERO
	for other in _all_team_nodes(team):
		if other == p or other == null or not is_instance_valid(other) or bool(other.get("is_defeated")):
			continue
		var d: Vector2 = ppos - (other as Node2D).global_position
		var len := d.length()
		if len > 0.1 and len < 54.0:
			push += d / len * (54.0 - len) * 2.2
	var out := vel + push
	return out.limit_length(vel.length())


func _idle_facing_target(slot: String, p: Node) -> Vector2:
	var team := str(p.get("team"))
	var ppos: Vector2 = (p as Node2D).global_position
	var best: Node = null
	var bd := INF
	for e in _team_enemy_nodes_recent(team):
		var d: float = ppos.distance_to((e as Node2D).global_position)
		if d < bd:
			bd = d
			best = e
	if best != null:
		return (best as Node2D).global_position - ppos
	if ball != null and is_instance_valid(ball):
		return (ball as Node2D).global_position - ppos
	return FieldModel.attack_dir(team)


func _evade_offset(slot: String, p: Node, current_target: Vector2) -> Vector2:
	if ball == null or not bool(ball.get("is_active")):
		return Vector2.INF
	var att = ball.get("attacker_player")
	if att == null or not is_instance_valid(att) or str(att.get("team")) == str(p.get("team")):
		return Vector2.INF
	var ppos: Vector2 = (p as Node2D).global_position
	var bpos: Vector2 = (ball as Node2D).global_position
	var dir: Vector2 = ball.get("ball_direction") if ball.get("ball_direction") is Vector2 else Vector2.ZERO
	var spd: float = maxf(1.0, float(ball.get("ball_speed")))
	if dir.length_squared() < 0.001:
		return Vector2.INF
	dir = dir.normalized()
	var to_me: Vector2 = ppos - bpos
	var t_closest: float = to_me.dot(dir)
	if t_closest <= 0.0:
		return Vector2.INF
	var t_arrive: float = t_closest / spd
	if t_arrive > 0.55 or t_arrive < 0.02:
		return Vector2.INF
	var miss: float = (to_me - dir * t_closest).length()
	if miss > 42.0:
		return Vector2.INF
	var a: Dictionary = actions[slot]
	var task_kind := ""
	if teams[str(p.get("team"))].get("assignments", {}).has(slot):
		task_kind = str(teams[str(p.get("team"))]["assignments"][slot].get("kind", ""))
	if task_kind == "INTERCEPT_BALL":
		return Vector2.INF
	# 侧移避让：选择离来球路径更远一侧，沿垂直于来球方向退 46px（仍受合法区钳制）
	var perp := Vector2(-dir.y, dir.x)
	if perp.dot(to_me) < 0.0:
		perp = -perp
	var ev := FieldModel.clamp_legal(ppos + perp * 46.0 + dir * 14.0, str(p.get("team")), bool(p.get("is_penalized")), 10.0)
	# 跳：球到达时落在起跳安全窗 [0.22,0.62]；不抢“接球/控制”状态
	if t_arrive >= 0.22 and t_arrive <= 0.62 and not bool(p.get("is_ready_to_catch")):
		if p.has_method("try_jump") and p.can_jump():
			p.try_jump()
	return ev


func _choose_carrier_plan(slot: String, p: Node, pure: bool) -> Dictionary:
	var team := str(p.get("team"))
	var pos: Vector2 = (p as Node2D).global_position
	var fwd := FieldModel.attack_dir(team)
	var vis := _visible_enemy_nodes(slot, p)
	var teammates: Array = []
	for tm in _all_team_nodes(team):
		if tm == p or tm == null or not is_instance_valid(tm) or bool(tm.get("is_defeated")):
			continue
		teammates.append(tm)
	var pressure := 0.0
	for e in vis:
		var d: float = pos.distance_to((e as Node2D).global_position)
		if d < 150.0:
			pressure = maxf(pressure, 1.0 - d / 150.0)
	var best_kind := "advance"
	var best_score := 0.25 - pressure * 0.15
	var best_target: Node = null
	var best_aim := pos + fwd * 100.0
	var requested_receiver: String = _requested_pass_slot(team, p)
	var request_seen := requested_receiver != ""
	var request_honored := false
	var hold_ticks: int = int(actions[slot].get("carry_hold", 0))
	# 射门候选
	var base_spd: float = 420.0
	if p.has_method("get_base_ball_speed"):
		base_spd = maxf(160.0, float(p.get_base_ball_speed()))
	for e in vis:
		var epos: Vector2 = (e as Node2D).global_position
		var d: float = pos.distance_to(epos)
		if d > 520.0:
			continue
		var tflight: float = d / maxf(base_spd, 100.0)
		var aim: Vector2 = epos + ((e as Node2D).velocity.limit_length(220.0) if (e as Node2D).get("velocity") is Vector2 else Vector2.ZERO) * tflight * 0.6
		if _segment_blocked(pos, aim, 10.0):
			continue
		# 球判定接触半径=42px+单帧位移，不能按几何点(半径0)算挡线
		if _line_teammate_blocks(pos, aim, teammates, 50.0):
			continue
		var sta_ratio: float = float(e.get("stamina")) / maxf(1.0, float(e.get("max_stamina")))
		var sc: float = 0.56 + (1.0 - sta_ratio) * 0.72
		if not bool(e.get("is_ready_to_catch")):
			sc += 0.24
		else:
			sc -= 0.05
		sc += pressure * 0.25
		sc -= d / 1300.0
		if _teammate_skill_ready(team, slot):
			sc += 0.12
		if _buff_on_you_active(team, p):
			sc += 0.15
		var fu: Dictionary = teams[team].get("followup", {})
		if not fu.is_empty() and tick <= int(fu.get("until_tick", -1)) and str(fu.get("target_slot", "")) == _player_slot(e):
			sc += 0.35
		if sc > best_score:
			best_score = sc
			best_kind = "shoot"
			best_target = e
			best_aim = aim
	# 传球候选
	for tm in teammates:
		if _dont_pass_to(tm):
			stats["dont_pass_vetoes"] = int(stats.get("dont_pass_vetoes", 0)) + 1
			continue
		var tpos: Vector2 = (tm as Node2D).global_position
		var d: float = pos.distance_to(tpos)
		if d < 55.0 or d > 470.0:
			continue
		var tflight: float = d / maxf(base_spd, 100.0)
		var aim2: Vector2 = tpos + ((tm as Node2D).velocity.limit_length(220.0) if (tm as Node2D).get("velocity") is Vector2 else Vector2.ZERO) * tflight * 0.35
		aim2 = FieldModel.clamp_legal(aim2, team, bool(tm.get("is_penalized")), 10.0)
		if _segment_blocked(pos, aim2, 10.0):
			continue
		var risk := 0.0
		var closest_lane := 999.0
		var open_d := 200.0
		for e in vis:
			var ep: Vector2 = (e as Node2D).global_position
			var lane := FieldModel.point_to_segment_distance(ep, pos, aim2)
			closest_lane = minf(closest_lane, lane)
			if lane < 52.0:
				risk = maxf(risk, (52.0 - lane) / 52.0)
			open_d = minf(open_d, ep.distance_to(tpos))
		if closest_lane < 50.0:
			continue  # 实际球碰撞窗约42px+步进，留48~50px安全线；同队接应不能靠对手身体“漏过”
		if open_d < 34.0:
			continue  # 接球点被贴防，传球会先撞到拦挡者
		var progress: float = (aim2 - pos).dot(fwd) / maxf(d, 1.0)
		var sc2: float = 0.16 + maxf(0.0, progress) * 0.25 + clampf(open_d / 180.0, 0.0, 1.0) * 0.13
		if request_seen and _player_slot(tm) == requested_receiver:
			sc2 += 0.34  # 队友/玩家“传我”提升优先级；仍先过50px走廊/贴防/障碍安全闸
		if d < 230.0:
			sc2 += 0.07
		if progress < 0.15:
			sc2 -= 0.12  # 不给“回传刷接球”白送价值，必须确有必要
		if bool(tm.get("is_penalized")):
			sc2 -= 0.06
		if ball != null and ball.get("attacker_player") == tm:
			sc2 -= 0.12
		sc2 += pressure * 0.30
		sc2 -= risk * 0.70
		if sc2 > best_score:
			best_score = sc2
			best_kind = "pass"
			best_target = tm
			best_aim = aim2
			request_honored = request_seen and _player_slot(tm) == requested_receiver
	# 持球过久强制出手，否则会无限带球（同中路硬夹）
	if hold_ticks >= 132:
		if best_target != null and best_kind == "pass" and best_score < 0.12:
			best_score = 0.14
	if best_target == null and hold_ticks >= 168:
		best_kind = "blind_shoot"
		best_score = 0.1
		best_aim = pos + fwd * 300.0 + Vector2(0.0, (Contracts.rng_unit(match_seed, tick, int(agents.get(slot, {}).get("index", 0)), Purpose.PASS_BLIND) - 0.5) * 100.0)
	if request_seen:
		if request_honored:
			stats["pass_requests_used"] = int(stats.get("pass_requests_used", 0)) + 1
		else:
			stats["pass_requests_declined"] = int(stats.get("pass_requests_declined", 0)) + 1
	# 持球推进落点：优先向前，遇敌侧绕、靠近中线保持合法；这是运动，不是新硬规则
	var advance_aim: Vector2 = pos + fwd * 90.0
	if not vis.is_empty():
		var near_e: Node = null
		var nd := INF
		for e in vis:
			var ed: float = pos.distance_to((e as Node2D).global_position)
			if ed < nd:
				nd = ed
				near_e = e
		if near_e != null and nd < 130.0:
			var ep2: Vector2 = (near_e as Node2D).global_position
			var away := Vector2(0.0, signf(pos.y - ep2.y) if absf(pos.y - ep2.y) > 3.0 else (1.0 if int(agents.get(slot, {}).get("index", 0)) % 2 == 0 else -1.0))
			advance_aim = pos + fwd * 75.0 + away * 65.0
	advance_aim = FieldModel.clamp_legal(advance_aim, team, bool(p.get("is_penalized")), 18.0)
	return {"action": best_kind, "score": best_score, "target": best_target, "aim": best_aim, "advance": advance_aim, "pressure": pressure}


func _line_teammate_blocks(from: Vector2, to: Vector2, teammates: Array, radius: float) -> bool:
	var ab: Vector2 = to - from
	var len2: float = ab.length_squared()
	if len2 <= 0.01:
		return false
	for tm in teammates:
		if tm == null or not is_instance_valid(tm):
			continue
		var tp: Vector2 = (tm as Node2D).global_position
		var u: float = (tp - from).dot(ab) / len2
		if u <= 0.04 or u >= 0.96:
			continue
		var dist: float = FieldModel.point_to_segment_distance(tp, from, to)
		if dist < radius:
			return true
	return false


func _carrier_launch_setup(slot: String, p: Node) -> void:
	var model_choice := _choose_best_launch_skill(slot, p)
	if bool(model_choice.get("ok", false)):
		_submit_cast(slot, p, str(model_choice.skill_id), model_choice.get("target_data", {}), model_choice)


func _choose_best_launch_skill(slot: String, p: Node) -> Dictionary:
	var best := {"ok": false, "value": 0.0, "skill_id": "", "target_data": {}}
	var a: Dictionary = actions[slot]
	for sid_v in p.get("equipped_skills") if p.get("equipped_skills") is Array else []:
		var sid := str(sid_v)
		var model := _model_of(sid)
		if str(model.get("support", "")) != "full":
			continue
		if tick < int(a.get("backoff", {}).get(sid, 0)):
			continue
		var castab := SkillCatalog.get_castability(p, sid, spirit_system, model)
		if not bool(castab.get("ok", false)):
			continue
		var sc := _score_skill(slot, p, model, castab, true)
		var value: float = float(sc.get("value", 0.0))
		if value <= float(best.get("value", 0.0)) + float(config.get("tie_epsilon", 0.000001)):
			continue
		if value < float(config.get("min_cast_advantage", 0.02)):
			continue
		best = {"ok": true, "value": value, "skill_id": sid, "target_data": sc.get("target_data", {}), "cost": float(castab.get("cost", 0.0))}
	return best


func _update_carrier_action(slot: String, p: Node, delta: float) -> void:
	var a: Dictionary = actions[slot]
	var team := str(p.get("team"))
	# 持球者可以转头观察前方：先面向进攻方向，再按 180° 视野选目标（不读身后真实敌人）
	p.facing_direction = FieldModel.attack_dir(team)
	# 每次新持球略作观察（确定性递减），避免刚碰到球无脑硬投
	var delay: int = 14 + int(Contracts.rng_unit(match_seed, 0, int(agents.get(slot, {}).get("index", 0)), Purpose.HOLD_DELAY) * 12.0)
	var plan := _choose_carrier_plan(slot, p, false)
	a["last_choice"] = plan
	# 出手后恢复/回位节奏（避免命中回手0.2s又无冷却连打，真实攻防需要回合呼吸）
	var release_gap_ok: bool = tick - int(a.get("last_launch_tick", -999999)) >= 48
	var should_launch: bool = int(a.get("carry_hold", 0)) >= delay and release_gap_ok
	if should_launch:
		# 先评估非启动类自保/团队技能（仍不放过低价值技能）
		if tick >= int(a.get("next_skill_tick", 0)):
			a["next_skill_tick"] = tick + int(config.get("skill_eval_period_ticks", 6))
			var side := _best_skill(slot, p, false)
			if bool(side.get("ok", false)) and _submit_cast(slot, p, str(side.skill_id), side.get("target_data", {}), side):
				# 放完自护类技能后保持持球，下一次周期再出手
				plan["advance"] = FieldModel.clamp_legal((p as Node2D).global_position + FieldModel.attack_dir(team) * 40.0, team, bool(p.get("is_penalized")), 18.0)
				should_launch = false
		if should_launch:
			stats["carrier_decisions"] = int(stats.get("carrier_decisions", 0)) + 1
			var act := str(plan.get("action", "advance"))
			if act == "shoot" or act == "pass" or act == "blind_shoot":
				# 实际启动前先尝试启动型技能（与启动同帧，消耗修饰符）
				_carrier_launch_setup(slot, p)
				var ok := _execute_carrier_launch(slot, p, act, plan.get("target"), plan.get("aim", plan.get("advance", (p as Node2D).global_position)))
				if ok:
					var fu2: Dictionary = teams[team].get("followup", {})
					if act == "shoot" and not fu2.is_empty() and tick <= int(fu2.get("until_tick", -1)) and plan.get("target") != null and str(fu2.get("target_slot", "")) == _player_slot(plan.get("target")):
						stats["followups_taken"] = int(stats.get("followups_taken", 0)) + 1
					a["carry_hold"] = 0
					a["last_launch_tick"] = tick
					a["next_skill_tick"] = tick + 12
					if act == "pass":
						stats["launches_pass"] = int(stats.get("launches_pass", 0)) + 1
						var tm = plan.get("target")
						if tm != null and is_instance_valid(tm):
							var tslot := _player_slot(tm)
							if tslot.begins_with(team):
								teams[team]["pass_intent"] = {"receiver_slot": tslot, "until_tick": tick + 100, "flight_seq": int(ball.get("flight_seq")) if ball != null and ball.get("flight_seq") != null else -1}
					elif act == "shoot":
						stats["launches_shoot"] = int(stats.get("launches_shoot", 0)) + 1
					else:
						stats["launches_blind"] = int(stats.get("launches_blind", 0)) + 1
					return
			# 不启动则继续合法带球推进
	a["last_choice"] = plan
	var follow := _follow_path(slot, p, plan.get("advance", (p as Node2D).global_position), delta, true)
	p.velocity = _add_separation(slot, p, follow["velocity"])
	if p.velocity.length_squared() > 25.0:
		p.facing_direction = p.velocity.normalized()
	# 持球者不需要待接球姿态
	if bool(a.get("desired_catch", false)) and p.has_method("exit_catch_state"):
		p.exit_catch_state()
		a["desired_catch"] = false


func _execute_carrier_launch(slot: String, p: Node, kind: String, target: Variant, aim_point: Vector2) -> bool:
	if not _gate(p, "shoot"):
		return false
	var team := str(p.get("team"))
	var pos: Vector2 = (p as Node2D).global_position
	var dir: Vector2 = aim_point - pos
	if dir.length_squared() < 0.01:
		return false
	dir = dir.normalized()
	var atk_base: float = float(p.get("attack_power"))
	if p.has_method("_get_effective_value"):
		atk_base = float(p._get_effective_value("attack", atk_base))
	var is_pass := kind == "pass"
	var dmg: float = atk_base * 0.5 if is_pass else atk_base
	var dist: float = clampf(pos.distance_to(aim_point) + 80.0, 120.0 if is_pass else 200.0, 650.0 if is_pass else 600.0)
	if is_pass and target != null and is_instance_valid(target):
		# 使用传球落点：接球人当前/前导点；球飞向接应点
		var tp: Vector2 = (target as Node2D).global_position
		var tflight: float = maxf(pos.distance_to(tp) / 400.0, 0.05)
		# 接应队友同时会按球路调整站位：传球瞄准只给轻量提前，过大的速度外推易把球送出接球面
		var lead: Vector2 = tp + ((target as Node2D).velocity if (target as Node2D).get("velocity") is Vector2 else Vector2.ZERO) * tflight * 0.18
		lead = FieldModel.clamp_legal(lead, team, bool(target.get("is_penalized")), 10.0)
		var d2: Vector2 = lead - pos
		if d2.length_squared() >= 0.01:
			dir = d2.normalized()
		dist = clampf(pos.distance_to(lead) + 80.0, 120.0, 650.0)
	p.set_carrying_ball(false)
	_arm_opponents_for_flight(team)
	ball.launch(pos, dir, dmg, dist, p, [] as Array[Dictionary])
	var seq: int = int(ball.get("flight_seq")) if ball.get("flight_seq") != null else 0
	_launch_by_seq[seq] = {"kind": kind, "slot": slot, "team": team, "tick": tick}
	# 只保留最近一条发球明细，避免长局字典膨胀
	if _launch_by_seq.size() > 4:
		var keys: Array = _launch_by_seq.keys()
		keys.sort()
		while keys.size() > 4:
			_launch_by_seq.erase(keys[0])
			keys.pop_front()
	return true


## 球一离手即让可行动的AI防守者进入同一“举手待接”态，避免高时间倍率下球先于下一AI轮询到人。
## 只动非人类AI的合法防守姿态；不阻断移动/技能，不修改击倒者，不替人类做选择。
func _arm_opponents_for_flight(thrower_team: String) -> void:
	for other in _other_node_team_nodes(thrower_team):
		if other == null or not is_instance_valid(other) or bool(other.get("is_defeated")) or bool(other.get("is_carrying_ball")):
			continue
		var slot := _player_slot(other)
		if slot == "" or not agents.has(slot):
			continue
		var a: Dictionary = actions[slot]
		if not bool(a.get("desired_catch", false)):
			if other.has_method("enter_catch_state"):
				other.enter_catch_state()
			a["desired_catch"] = true


func _on_ball_caught_aw(catcher) -> void:
	if catcher == null or not is_instance_valid(catcher) or ball == null:
		return
	var seq: int = int(ball.get("flight_seq")) if ball.get("flight_seq") != null else -1
	if not _launch_by_seq.has(seq):
		return
	var info: Dictionary = _launch_by_seq[seq]
	if bool(info.get("counted", false)):
		return
	info["counted"] = true
	var kind := str(info.get("kind", ""))
	var own: bool = str(catcher.get("team")) == str(info.get("team", ""))
	if own:
		var key := "pass_caught_own" if kind == "pass" else "shoot_caught_own"
		stats[key] = int(stats.get(key, 0)) + 1
	else:
		var key2 := "pass_intercepted" if kind == "pass" else "shoot_caught_enemy"
		stats[key2] = int(stats.get(key2, 0)) + 1


func _on_ball_hit_player_aw(victim, damage: float) -> void:
	if victim == null or not is_instance_valid(victim) or ball == null:
		return
	var seq: int = int(ball.get("flight_seq")) if ball.get("flight_seq") != null else -1
	if not _launch_by_seq.has(seq):
		return
	var info: Dictionary = _launch_by_seq[seq]
	if bool(info.get("hit_counted", false)):
		return
	if str(victim.get("team")) == str(info.get("team", "")):
		return
	info["hit_counted"] = true
	if str(info.get("kind", "")) == "pass":
		stats["pass_hit_enemy"] = int(stats.get("pass_hit_enemy", 0)) + 1
	else:
		stats["shoot_hit_enemy"] = int(stats.get("shoot_hit_enemy", 0)) + 1
		if str(info.get("kind", "")) == "shoot":
			stats["shoot_damage_dealt"] = float(stats.get("shoot_damage_dealt", 0.0)) + float(damage)


## 生产 AI 操作窗 ctx（供既有 ai_input_source 的 STEER/MIDFLY 链读取；只给合法可见敌人）。
func operator_ctx_provider(caster: Node) -> Dictionary:
	if caster == null or not is_instance_valid(caster):
		return {}
	var ctx: Dictionary = {"player": caster}
	if ball == null or not is_instance_valid(ball):
		return ctx
	var team := str(caster.get("team"))
	ctx["enemy_goal"] = FieldModel.enemy_baseline(team)
	ctx["own_goal"] = FieldModel.own_baseline(team)
	if bool(ball.get("is_active")):
		ctx["ball_position"] = (ball as Node2D).global_position
		var dir: Vector2 = ball.get("ball_direction") if ball.get("ball_direction") is Vector2 else Vector2.ZERO
		var spd: float = float(ball.get("ball_speed")) if ball.get("ball_speed") != null else 0.0
		ctx["ball_velocity"] = dir.normalized() * spd if spd > 0.001 and dir.length_squared() > 0.0001 else Vector2.ZERO
	var slot := _player_slot(caster)
	var vis: Array = _visible_enemy_nodes(slot, caster) if slot != "" else []
	ctx["visible_enemies"] = vis
	return ctx


func get_telemetry() -> Dictionary:
	return stats.duplicate(true)


func get_agent_dump(slot: String = "") -> Dictionary:
	var out := {"tick": tick, "mode": stats.get("mode", "off"), "slots": {}}
	var slots: Array = [slot] if slot != "" else agents.keys()
	for s in slots:
		if not actions.has(str(s)):
			continue
		var a: Dictionary = actions[str(s)]
		var team := str(s).substr(0, 1)
		out["slots"][str(s)] = {
			"choice": a.get("last_choice", {}),
			"task": teams.get(team, {}).get("assignments", {}).get(str(s), {}),
			"path_len": (a.get("path", []) as Array).size(),
			"next_skill_tick": a.get("next_skill_tick", 0),
			"desired_catch": a.get("desired_catch", false),
			"backoff": a.get("backoff", {})
		}
	return out
