class_name SpiritAISkillCatalog
extends RefCounted
## 31号工单：技能语义目录与真实可用性预览（只读，不代扣费、不改 CD/状态）。
## 旧原语 base_value 不参与新 AI；标签缺语义/技能 tags 为空必须显式不可投。

const ModelPath := "res://data/systems/spirit_ai/ai_skill_models.json"
const Operators := ["OP_AUTO", "OP_AIM", "OP_POINT", "OP_MARK", "OP_STEER", "OP_MIDFLY", "OP_TOGGLE", "OP_KEY_JUMP", "OP_PLACE", "OP_SUMMON", "OP_FP", "OP_COMBO", "OP_SELECT", "OP_ORIENT", "OP_TRAIL", "OP_GUIDE", "OP_TRANSFORM", "OP_HOLD"]
static var _model_cache: Dictionary = {}
static var _model_cache_ok := false


static func _load_tag_models() -> Dictionary:
	if _model_cache_ok:
		return _model_cache
	_model_cache_ok = true
	if not FileAccess.file_exists(ModelPath):
		_model_cache = {}
		return _model_cache
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ModelPath))
	if typeof(parsed) == TYPE_DICTIONARY and parsed.get("tag_models") is Dictionary:
		_model_cache = parsed["tag_models"]
	else:
		_model_cache = {}
	return _model_cache


static func reload_models() -> void:
	_model_cache_ok = false
	_model_cache = {}


static func normalize_tags(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if raw is String:
		if not (raw as String).is_empty():
			out.append(raw as String)
	elif raw is Array:
		for t in raw as Array:
			if t is String and not (t as String).is_empty():
				out.append(t as String)
	return out


static func _operator_of(sd: Dictionary) -> String:
	var op := str(sd.get("operator", "OP_AUTO")).strip_edges()
	return op if Operators.has(op) else "OP_AUTO"


static func get_model(skill_id: String) -> Dictionary:
	var sd: Dictionary = DataManager.get_skill_by_id(skill_id)
	if sd.is_empty():
		return {"skill_id": skill_id, "support": "blocked_by_data", "reason": "skill_not_found"}
	var tags := normalize_tags(sd.get("tags", []))
	var op := _operator_of(sd)
	var tag_models := _load_tag_models()
	var effects: Array[Dictionary] = []
	var missing: Array[String] = []
	var partial_reasons: Array[String] = []
	var is_full := true
	for tag in tags:
		var tm: Variant = tag_models.get(tag, null)
		if not (tm is Dictionary):
			missing.append(tag)
			is_full = false
			continue
		var td: Dictionary = tm
		var sup := str(td.get("support", "partial"))
		if sup != "full":
			is_full = false
			partial_reasons.append(tag + ":" + str(td.get("reason", sup)))
		effects.append({
			"tag_id": tag,
			"effect_class": str(td.get("effect_class", "unknown")),
			"params": _safe_dict(_safe_dict(sd.get("tag_params", {})).get(tag, {}))
		})
	var support := "full"
	var reason := ""
	if sd.get("type", "active") != "active":
		support = "not_active"
		reason = "passive_or_non_active"
	elif tags.is_empty():
		support = "blocked_by_data"
		reason = "empty_tags"
	elif not missing.is_empty():
		support = "blocked_by_tag_model"
		reason = "missing:" + ",".join(missing)
	elif not is_full:
		support = "partial"
		reason = ";".join(partial_reasons)
	# 芬尼白球是正式比赛补充器/专用指挥链（_tick_summon_commands_pass）主动生成与操控；
	# 新技能规划器只保留 READ/指挥观测，不把 fenny_2 误当普通火焰镖重复召唤。
	if skill_id == "fenny_2" and support == "full":
		support = "partial"
		reason = "magic_ball_auto_command_chain"
	return {
		"skill_id": skill_id,
		"name": str(sd.get("name", skill_id)),
		"type": str(sd.get("type", "active")),
		"operator": op,
		"tags": tags,
		"effects": effects,
		"delivery": sd.get("delivery", null) if sd.get("delivery") is Dictionary else null,
		"cooldown": float(sd.get("cooldown", 0.0)),
		"base_energy": float(sd.get("energy_cost", 0.0)),
		"support": support,
		"reason": reason,
		"content_hash": hash(str(sd))
	}


static func _safe_dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


## 与 SpiritSkillTrigger 当前扣费公式同口径的只读预览。
static func energy_cost_for(player: Node, skill_id: String) -> float:
	var sd: Dictionary = DataManager.get_skill_by_id(skill_id)
	if sd.is_empty():
		return INF
	var total: float = float(sd.get("energy_cost", 0.0))
	for tv in normalize_tags(sd.get("tags", [])):
		var td: Dictionary = DataManager.get_tag_by_id(tv)
		total += float(td.get("energy_cost", 0.0))
	if player != null and is_instance_valid(player) and player.has_method("get_skill_cost_mult"):
		total *= float(player.get_skill_cost_mult())
	return maxf(total, 0.0)


static func get_castability(player: Node, skill_id: String, spirit_system: Node, model: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "reason": "", "cost": 0.0, "cooldown_s": 0.0, "charges": -1, "operator": "OP_AUTO"}
	if player == null or not is_instance_valid(player):
		out["reason"] = "no_player"
		return out
	if spirit_system == null:
		out["reason"] = "no_spirit_system"
		return out
	if model.is_empty():
		model = get_model(skill_id)
	out["operator"] = str(model.get("operator", "OP_AUTO"))
	if str(model.get("support", "")) != "full":
		out["reason"] = "%s:%s" % [str(model.get("support", "")), str(model.get("reason", ""))]
		return out
	if player.has_method("is_status_active") and bool(player.is_status_active("silenced")):
		out["reason"] = "silenced"
		return out
	if bool(player.get("is_defeated")):
		# 现行机制允许被流放/已击倒继续用技能（14号RC0口径）；不因击败禁止决策。
		pass
	var pid: int = player.get_instance_id()
	if not spirit_system.has_method("get_skill_cooldown"):
		out["reason"] = "no_cooldown_api"
		return out
	var cd: float = float(spirit_system.get_skill_cooldown(pid, skill_id))
	out["cooldown_s"] = cd
	if cd > 0.0:
		out["reason"] = "cooldown"
		return out
	var cost: float = energy_cost_for(player, skill_id)
	out["cost"] = cost
	if float(player.get("spirit_energy")) + 0.0001 < cost:
		out["reason"] = "energy"
		return out
	var sd: Dictionary = DataManager.get_skill_by_id(skill_id)
	var charges_cfg: Variant = sd.get("charges", null)
	if charges_cfg is Dictionary and not (charges_cfg as Dictionary).is_empty():
		var trigger = spirit_system.get("skill_trigger")
		if trigger != null and trigger.has_method("get_skill_charges"):
			var ch: int = int(trigger.get_skill_charges(pid, skill_id))
			out["charges"] = ch
			if ch <= 0:
				out["reason"] = "charges"
				return out
	if str(sd.get("mode", "")) == "toggle":
		out["reason"] = "toggle_not_in_batch"
		return out
	out["ok"] = true
	return out


static func coverage_for_loadout(player: Node) -> Dictionary:
	var ids: Array = []
	if player != null and is_instance_valid(player) and player.get("equipped_skills") != null:
		ids = player.get("equipped_skills")
	var rows: Array[Dictionary] = []
	for sid_v in ids:
		var m := get_model(str(sid_v))
		if str(m.get("type", "active")) != "active":
			continue
		rows.append({"skill_id": m["skill_id"], "name": m["name"], "support": m["support"], "reason": m["reason"], "operator": m["operator"]})
	return {"count": rows.size(), "rows": rows}
