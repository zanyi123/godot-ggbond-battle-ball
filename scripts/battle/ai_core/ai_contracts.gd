class_name SpiritAIContracts
extends RefCounted
## 31号工单：分层智能体内核的冻结契约。
## 只放稳定标识、确定性骰子、开关与配置读取、日志小工具。
## 纪律：本文件不读游戏节点、不改比赛状态、不用全局 randf/randi/墙钟。

const SCHEMA_VERSION := 1
const SWITCHES_PATH := "res://data/systems/spirit_ai/ai_agent_switches.json"
const CONFIG_PATH := "res://data/systems/spirit_ai/ai_agent_config.json"
const FACING_HALF_ANGLE_DOT := 0.0  # 180° 视野锥：与旧 _is_in_field_of_view 同口径（dot>=0）
const VIEW_CONE_MIN_DOT := 0.0
const SLOTS: Array[String] = ["a0", "a1", "a2", "b0", "b1", "b2"]
const PHYSICS_HZ := 60

## 配置初值（31号工单§4.7）。JSON 缺失/字段非法时回落本表；不涉平衡承诺。
const DEFAULT_CONFIG := {
	"coordinator_period_ticks": 6,
	"skill_eval_period_ticks": 6,
	"motor_retarget_ticks": 6,
	"max_belief_age_ticks": 90,
	"task_ttl_ticks": 36,
	"cast_backoff_ticks": 6,
	"max_skill_candidates": 48,
	"max_position_samples": 12,
	"nav_cell_size": 20,
	"nav_max_expansions": 1024,
	"min_cast_advantage": 0.02,
	"switch_hysteresis": 0.08,
	"tie_epsilon": 0.000001,
	"skill_max_horizon_ticks": 180,
	"min_action_interval_ticks": 6,
	"max_skill_tags_full": 4,
	"weights": {
		"expected_score": 1.0,
		"hp_balance": 0.5,
		"field_control": 0.25,
		"tempo_control": 0.15,
		"resource_energy": 0.01,
		"cooldown_future": 0.02,
		"risk_penalty": 0.20,
		"information": 0.05
	}
}


static func default_switches() -> Dictionary:
	return {"schema_version": 1, "enabled": false, "shadow_only": true, "source_ok": false, "reason": "default_off"}


## 严格布尔/版本校验；任何异常失败关闭。source_ok 只作诊断，不参与开启判定。
static func load_switches(path: String = SWITCHES_PATH) -> Dictionary:
	var out: Dictionary = default_switches()
	if not FileAccess.file_exists(path):
		out["reason"] = "missing"
		return out
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		out["reason"] = "empty"
		return out
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		out["reason"] = "json_not_dict"
		return out
	var raw: Dictionary = parsed
	if not raw.has("schema_version") or not (raw.get("schema_version") is int or raw.get("schema_version") is float):
		out["reason"] = "bad_schema_version"
		return out
	if int(raw.get("schema_version", 0)) != SCHEMA_VERSION:
		out["reason"] = "schema_version_mismatch"
		return out
	if not (raw.get("enabled") is bool) or not (raw.get("shadow_only") is bool):
		out["reason"] = "non_bool_switch"
		return out
	out["enabled"] = bool(raw.get("enabled"))
	out["shadow_only"] = bool(raw.get("shadow_only"))
	out["source_ok"] = true
	out["reason"] = ""
	return out


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	var out: Dictionary = DEFAULT_CONFIG.duplicate(true)
	if not FileAccess.file_exists(path):
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return out
	_merge_known(out, parsed)
	# 防止被坏配置设成 0 导致除零/死循环
	out["coordinator_period_ticks"] = maxi(1, int(out.get("coordinator_period_ticks", 6)))
	out["skill_eval_period_ticks"] = maxi(1, int(out.get("skill_eval_period_ticks", 6)))
	out["motor_retarget_ticks"] = maxi(1, int(out.get("motor_retarget_ticks", 6)))
	out["max_belief_age_ticks"] = maxi(1, int(out.get("max_belief_age_ticks", 90)))
	out["task_ttl_ticks"] = maxi(1, int(out.get("task_ttl_ticks", 36)))
	out["cast_backoff_ticks"] = maxi(0, int(out.get("cast_backoff_ticks", 6)))
	out["max_skill_candidates"] = maxi(1, int(out.get("max_skill_candidates", 48)))
	out["max_position_samples"] = maxi(1, int(out.get("max_position_samples", 12)))
	out["nav_cell_size"] = maxf(8.0, float(out.get("nav_cell_size", 20)))
	out["nav_max_expansions"] = maxi(16, int(out.get("nav_max_expansions", 1024)))
	out["skill_max_horizon_ticks"] = maxi(1, int(out.get("skill_max_horizon_ticks", 180)))
	out["min_action_interval_ticks"] = maxi(1, int(out.get("min_action_interval_ticks", 6)))
	out["min_cast_advantage"] = float(out.get("min_cast_advantage", 0.02))
	out["switch_hysteresis"] = maxf(0.0, float(out.get("switch_hysteresis", 0.08)))
	out["tie_epsilon"] = maxf(0.000000001, float(out.get("tie_epsilon", 0.000001)))
	return out


static func _merge_known(dst: Dictionary, src: Dictionary) -> void:
	for k in dst.keys():
		if not src.has(k):
			continue
		if dst[k] is Dictionary:
			if src[k] is Dictionary:
				_merge_known(dst[k], src[k])
		elif dst[k] is int:
			if src[k] is int or src[k] is float:
				dst[k] = int(src[k])
		elif dst[k] is float:
			if src[k] is int or src[k] is float:
				dst[k] = float(src[k])


static func slot_of(team: String, index: int) -> String:
	if (team != "a" and team != "b") or index < 0 or index > 2:
		return ""
	return "%s%d" % [team, index]


static func team_of_slot(slot: String) -> String:
	if slot.length() < 1:
		return ""
	var t := slot.substr(0, 1)
	return t if t == "a" or t == "b" else ""


static func slot_index(slot: String) -> int:
	if slot.length() != 2:
		return -1
	var ch := slot.substr(1, 1)
	if ch < "0" or ch > "2":
		return -1
	return ch.to_int()


static func valid_slot(slot: String) -> bool:
	return SLOTS.has(slot)


static func slot_order_index(slot: String) -> int:
	return SLOTS.find(slot)


## 纯整数混合骰子 ∈ [0,1)。输入全部稳定整数；不使用任何全局随机流。
static func rng_unit(match_seed: int, tick: int, key: int, purpose: int, salt: int = 0) -> float:
	var h: int = (match_seed * 2654435761 + tick * 2246822519 + key * 3266489917 + purpose * 668265263 + salt * 374761393) & 0xFFFFFFFF
	h ^= (h >> 16)
	h = (h * 0x045D9F3B) & 0xFFFFFFFF
	h ^= (h >> 16)
	h = (h * 0x045D9F3B) & 0xFFFFFFFF
	h ^= (h >> 16)
	return float(h & 0xFFFFFFFF) / 4294967296.0


static func tick_from_seconds(sec: float) -> int:
	return int(round(maxf(sec, 0.0) * float(PHYSICS_HZ)))


static func seconds_from_ticks(ticks: int) -> float:
	return float(maxi(ticks, 0)) / float(PHYSICS_HZ)


static func clamp01(v: float) -> float:
	return clampf(v, 0.0, 1.0)


static func safe_dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func safe_array(v: Variant) -> Array:
	return v if v is Array else []
