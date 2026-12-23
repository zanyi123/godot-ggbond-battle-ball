extends SceneTree
## 31号工单本地验收驱动：加载真实 battle_arena，自动 1 场，输出可比较轨迹摘要。
## 仅测试用，不改比赛逻辑；默认读取实际 ai_agent_switches.json，验证完恢复默认关。

const CONFIG_PATH := "res://sim_results/_ai31_runner_config.json"
var _bm: Node = null
var _sig: int = 1469598103934665603
var _frames: int = 0
var _seed: int = 1
var _half: float = 8.0
var _speed: float = 6.0
var _done := false
var _gm: Node = null
var _trace: Array[String] = []
var _trace_enabled: bool = false


func _mix(v: int) -> void:
	_sig ^= (v & 0xFFFFFFFFFFFF)
	_sig = (_sig * 1099511628211) & 0x7FFFFFFFFFFFFFFF


func _quant(f: float) -> int:
	return int(round(f * 100.0))


func _initialize() -> void:
	_run()


func _read_req() -> void:
	if FileAccess.file_exists(CONFIG_PATH):
		var p: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
		if p is Dictionary:
			_seed = int(p.get("seed", _seed))
			_half = float(p.get("half", _half))
			_speed = float(p.get("speed", _speed))
			_trace_enabled = bool(p.get("trace", false))


func _run() -> void:
	await process_frame
	await process_frame
	_gm = root.get_node("GameManager")
	_read_req()
	seed(_seed)
	_gm.set("sim_half_duration_override", _half)
	physics_frame.connect(_on_physics_frame)
	_bm = load("res://scenes/battle/battle_arena.tscn").instantiate()
	_bm.auto_simulate = true
	_bm.sim_time_scale = _speed
	root.add_child(_bm)
	_gm.connect("match_ended", _on_match_ended)
	var bus = get_first_node_in_group("battle_event_bus")
	if bus != null:
		bus.set("log_enabled", false)
	# scene _ready 会按 auto_simulate=true 配好并 deferred 开赛；结束由 driver 回调收尾
	_run_watchdog()


func _run_watchdog() -> void:
	for i in range(int(60 * 80 / maxf(_speed, 1.0))):
		await create_timer(1.0).timeout
		if _done:
			return
	print("[AI31Runner] WATCHDOG_TIMEOUT seed=%d phase=%s score=%d-%d" % [_seed, str(_gm.get("match_phase")), int(_gm.get("score_team_a")), int(_gm.get("score_team_b"))])
	quit(2)


func _on_physics_frame() -> void:
	if _done:
		return
	_frames += 1
	if _trace_enabled and _frames <= 80 and _frames % 8 == 0 and _bm != null:
		var ps: Array[String] = []
		for p in _bm.team_a_players + _bm.team_b_players:
			ps.append("%s:%.0f,%.0f%s" % [str(p.name), p.global_position.x, p.global_position.y, "P" if bool(p.get("is_penalized")) else ""])
		var own_s := "-"
		if _bm.ball_node.owner_player != null:
			own_s = str(_bm.ball_node.owner_player.name)
		_trace.append("f%d ball=%s owner=%s %s" % [_frames, str(_bm.ball_node.global_position.round()), own_s, " ".join(ps)])
	if _frames % 3 != 0:
		return
	if _bm == null:
		return
	var arr: Array = []
	for p in _bm.team_a_players + _bm.team_b_players:
		if p != null and is_instance_valid(p):
			arr.append(p.global_position)
	var b = _bm.ball_node
	if b != null and is_instance_valid(b):
		arr.append(b.global_position)
		_mix(1 if bool(b.is_active) else 0)
		_mix(b.owner_player.get_instance_id() if b.owner_player != null else 0)
	_mix(int(_gm.get("score_team_a")) * 1000 + int(_gm.get("score_team_b")))
	for v in arr:
		_mix(_quant(v.x))
		_mix(_quant(v.y))


func _on_match_ended(score_a: int, score_b: int, result: String) -> void:
	if _done:
		return
	_done = true
	var ai = _bm.get("ai_mgr") if _bm != null else null
	var rt = ai.get_ai31_runtime() if ai != null and ai.has_method("get_ai31_runtime") else null
	var sw: Dictionary = {"enabled": false}
	if rt != null:
		sw = rt.switches.duplicate(true)
	var tele: Dictionary = rt.get_telemetry() if rt != null else {}
	print("[AI31Runner] RESULT seed=%d half=%.1f speed=%.1f score=%d-%d result=%s frames=%d sig=%s" % [_seed, _half, _speed, score_a, score_b, result, _frames, str(_sig)])
	print("[AI31Runner] SWITCH enabled=%s shadow_only=%s" % [str(sw.get("enabled", false)), str(sw.get("shadow_only", true))])
	print("[AI31Runner] TELEMETRY %s" % JSON.stringify(tele))
	if not _trace.is_empty():
		print("[AI31Runner] TRACE\n%s" % "\n".join(_trace))
	var stats = _bm.get("match_stats")
	var stats_report: Dictionary = {}
	if stats != null and stats.has_method("get_report"):
		stats_report = stats.get_report()
		print("[AI31Runner] STATS %s" % JSON.stringify(stats_report))
	var out := {
		"seed": _seed, "half": _half, "speed": _speed, "frames": _frames, "sig": str(_sig),
		"score_a": score_a, "score_b": score_b, "result": result,
		"switch": sw, "telemetry": tele, "match_stats": stats_report
	}
	var f := FileAccess.open("res://sim_results/_ai31_last_result.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out, "\t"))
		f.close()
	# 留给 battle_manager 自己的结束回调打印报告；它随后 quit
