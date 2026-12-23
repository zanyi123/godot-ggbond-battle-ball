extends SceneTree
## 31号工单 M1 纯逻辑回归：契约/开关/骰子、场地语义、A*、球预测、技能目录、数据纪律。
## 运行：godot --headless --path . -s res://scripts/test3d/regression/test_ai_v2_core.gd

var Contracts: GDScript
var FieldModel: GDScript
var Predictor: GDScript
var NavGrid: GDScript
var SkillCatalog: GDScript

class StubBall extends Node2D:
	var is_active: bool = true
	var ball_direction: Vector2 = Vector2(1, 0)
	var ball_speed: float = 400.0
	var ball_z: float = 55.0
	var BALL_HIT_HALF: float = 12.0
	var max_flight_distance: float = 500.0
	var flight_distance: float = 0.0
	var trajectory_type: String = "straight"
	var owner_player = null
	var attacker_player = null
	var flight_seq: int = 1
	var use_wall_bounce: bool = true
	var _manual_active: bool = false

var _pass: int = 0
var _fail: int = 0


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("  PASS ", label)
	else:
		_fail += 1
		print("  FAIL ", label)


func _run() -> void:
	await process_frame
	await process_frame
	Contracts = load("res://scripts/battle/ai_core/ai_contracts.gd")
	FieldModel = load("res://scripts/battle/ai_core/field_model.gd")
	Predictor = load("res://scripts/battle/ai_core/ball_predictor.gd")
	NavGrid = load("res://scripts/battle/ai_core/nav_grid.gd")
	SkillCatalog = load("res://scripts/battle/ai_core/skill_catalog.gd")
	print("\n=== 31号 M1 AI核心纯逻辑 ===")
	# J 开关 fail-closed
	var sw_ok: Dictionary = Contracts.load_switches("res://data/systems/spirit_ai/ai_agent_switches.json")
	_check(sw_ok.get("enabled") == false and sw_ok.get("source_ok") == true, "J1 新总开关默认关且格式合法")
	var sw_bad: Dictionary = Contracts.load_switches("user://__ai31_missing_switches.json")
	_check(sw_bad.get("enabled") == false and sw_bad.get("reason") == "missing", "J2 开关缺失 fail-closed")
	var temp_sw := "user://__ai31_test_switches.json"
	var f := FileAccess.open(temp_sw, FileAccess.WRITE)
	f.store_string("{\"schema_version\":1,\"enabled\":\"true\",\"shadow_only\":false}")
	f.close()
	_check(Contracts.load_switches(temp_sw).get("enabled") == false, "J3 非 bool enabled fail-closed")
	var f2 := FileAccess.open(temp_sw, FileAccess.WRITE)
	f2.store_string("{\"schema_version\":1,\"enabled\":true,\"shadow_only\":false}")
	f2.close()
	var sw_on: Dictionary = Contracts.load_switches(temp_sw)
	_check(sw_on.get("enabled") == true and sw_on.get("shadow_only") == false, "J4 合法显式开才开")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_sw))
	_check(Contracts.slot_of("a", 2) == "a2" and Contracts.slot_of("b", 3) == "", "J5 稳定席位ID")
	# J 骰子确定性/分散
	var vals: Dictionary = {}
	var prev := -1.0
	var diff_count := 0
	for i in range(20):
		var v: float = Contracts.rng_unit(7, i, 3, 1, 0)
		vals[v] = true
		if i == 0:
			_check(v >= 0.0 and v < 1.0, "J6 骰值域")
		if prev >= 0.0 and absf(v - prev) > 0.01:
			diff_count += 1
		prev = v
	_check(vals.size() >= 17 and diff_count >= 15, "J6 骰子分散(%d/20, diff=%d)" % [vals.size(), diff_count])
	_check(Contracts.rng_unit(7, 11, 3, 1, 0) == Contracts.rng_unit(7, 11, 3, 1, 0), "J7 骰子同输入同值")

	# F 场地语义
	_check(FieldModel.attack_dir("a") == Vector2.RIGHT and FieldModel.attack_dir("b") == Vector2.LEFT, "F1 进攻方向")
	_check(FieldModel.own_baseline("a") == Vector2(-320, 0) and FieldModel.own_baseline("b") == Vector2(320, 0), "F2 己方底线(旧叫goal)")
	_check(FieldModel.enemy_baseline("a") == Vector2(320, 0) and FieldModel.enemy_baseline("b") == Vector2(-320, 0), "F3 敌方底线")
	_check(FieldModel.legal(Vector2(-100, 0), "a", false) and not FieldModel.legal(Vector2(1, 0), "a", false), "F4 内场半场合法/越中线非法")
	_check(FieldModel.legal(Vector2(450, 0), "a", true) and not FieldModel.legal(Vector2(-450, 0), "a", true), "F5 流放只能自己外场")
	_check(not FieldModel.legal(Vector2(300, 0), "a", true), "F6 外场缺口(臂间内场)不可走")
	_check(FieldModel.legal(Vector2(300, 300), "a", true) and FieldModel.legal(Vector2(300, -300), "a", true), "F7 外场两臂可走")
	_check(FieldModel.clamp_legal(Vector2(40, 30), "a", false, 8.0).x <= -8.0, "F8 非法点投影回己方半场")

	# N 寻路
	var block := func(pos: Vector2) -> bool:
		return pos.x > -225.0 and pos.x < -125.0 and absf(pos.y) < 85.0
	var res: Dictionary = NavGrid.find_path(Vector2(-300, 0), Vector2(-60, 0), "a", false, 20.0, 1024, block)
	_check(bool(res.get("ok", false)) and (res.get("path", []) as Array).size() >= 2, "N1 内场绕墙可达")
	var bad_pt := false
	for pt in res.get("path", []):
		if bool(block.call(pt)):
			bad_pt = true
	_check(not bad_pt, "N2 路径不穿障碍")
	var res_u: Dictionary = NavGrid.find_path(Vector2(300, -295), Vector2(300, 295), "a", true, 20.0, 1024)
	var via_body := false
	var gap_bad := false
	for pt in res_u.get("path", []):
		if (pt as Vector2).x > 390.0:
			via_body = true
		if (pt as Vector2).x < 378.0 and absf((pt as Vector2).y) < 250.0:
			gap_bad = true
	_check(bool(res_u.get("ok", false)) and via_body and not gap_bad, "N3 外场凹字形须经主体绕行，不能穿缺口")
	if not (bool(res_u.get("ok", false)) and via_body and not gap_bad):
		print("  [N3 debug] ok=%s reason=%s via=%s gap=%s path=%s" % [str(res_u.get("ok", false)), str(res_u.get("reason", "")), str(via_body), str(gap_bad), str(res_u.get("path", []))])
	var res_b: Dictionary = NavGrid.find_path(Vector2(300, 0), Vector2(60, 0), "b", false, 20.0, 1024)
	_check(bool(res_b.get("ok", false)), "N4 队B内场可达")

	# P 球预测
	var b := StubBall.new()
	b.global_position = Vector2(-250, 0)
	root.add_child(b)
	var pr: Dictionary = Predictor.predict_flight(b, 60)
	_check(bool(pr.get("supported", false)) and absf(float(pr.get("samples", [])[20]["pos"].x) - (-250.0 + 400.0 * 20.0 / 30.0)) < 0.01, "P1 直线球到达时刻位置")
	b.trajectory_type = "boomerang"
	_check(not bool(Predictor.predict_flight(b, 60).get("supported", true)), "P2 未知轨迹不支持，不冒充预测")
	b.queue_free()

	# S 技能目录
	var dm = root.get_node_or_null("DataManager")
	_check(dm != null, "S0 DataManager 已加载")
	var m_ivy: Dictionary = SkillCatalog.get_model("skill_草木_3")
	_check(str(m_ivy.get("support", "")) == "full" and m_ivy.get("delivery") is Dictionary, "S1 青藤交付技能模型 full+delivery")
	var m_f3: Dictionary = SkillCatalog.get_model("fenny_3")
	_check(str(m_f3.get("support", "")) == "blocked_by_data" and str(m_f3.get("reason", "")) == "empty_tags", "S2 fenny_3空tags显式blocked_by_data")
	var m_d1: Dictionary = SkillCatalog.get_model("skill_大地_1")
	_check(str(m_d1.get("support", "")) == "full" and str(m_d1.get("operator", "")) == "OP_AUTO", "S3 缺省operator归AUTO")
	var m_bad: Dictionary = SkillCatalog.get_model("__not_exist")
	_check(str(m_bad.get("support", "")) == "blocked_by_data", "S4 未知技能不崩溃")
	_check(str(SkillCatalog.get_model("skill_雷火_8").get("support", "")) == "full", "S4a MIDFLY 标签描述模型齐全（由操控链执行，评分器不自作释放）")
	_check(str(SkillCatalog.get_model("fenny_2").get("support", "")) == "partial" and str(SkillCatalog.get_model("fenny_2").get("reason", "")) == "magic_ball_auto_command_chain", "S4b 白球补充器/专属指挥链不被当普通召唤重复投")
	_check(str(SkillCatalog.get_model("shuimu_2").get("support", "")) == "full", "S4c 鲨鱼召唤/融合有规划语义")
	var tag_used: Dictionary = {}
	for sid in ["skill_大地_1", "skill_金刚_1", "skill_雷火_1", "skill_冰雪_1", "skill_草木_1", "skill_梦幻_1", "skill_草木_2", "skill_雷火_2", "skill_雷火_3", "skill_雷火_4", "skill_草木_3"]:
		for t in SkillCatalog.get_model(sid).get("tags", []):
			tag_used[str(t)] = true
	_check(tag_used.has("player_root") and tag_used.has("ball_dmg_up_pct"), "S5 默认技能标签解析")

	print("\n=== RESULT M1 pass=%d fail=%d ===" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
