class_name SpiritAIFieldModel
extends RefCounted
## 31号工单：场地语义唯一出口（新 AI 不猜旧 goal/SIDE_ANCHOR）。
## 坐标依据仍读 field_zone.gd 权威常量；本文件只做只读查询与合法位置投影。

const ZoneScript = preload("res://scripts/battle/field_zone.gd")
const INNER_X_MIN := -380.0
const INNER_X_MAX := 380.0
const INNER_Y_MIN := -260.0
const INNER_Y_MAX := 260.0
const SAFE_MARGIN := 10.0


static func attack_dir(team: String) -> Vector2:
	return Vector2.LEFT if team == "b" else Vector2.RIGHT


static func forward_dir(team: String) -> Vector2:
	return attack_dir(team)


static func own_inner_center(team: String) -> Vector2:
	return Vector2(190.0, 0.0) if team == "b" else Vector2(-190.0, 0.0)


static func own_baseline(team: String) -> Vector2:
	return ZoneScript.knowledge_goal_area_point(team)


static func enemy_baseline(team: String) -> Vector2:
	return Vector2(320.0, 0.0) if team == "a" else Vector2(-320.0, 0.0)


static func own_outer_rects(team: String) -> Array:
	var o: Dictionary = ZoneScript.RIGHT_OUTER if team == "a" else ZoneScript.LEFT_OUTER
	return [o.main, o.top_arm, o.bot_arm]


static func own_outer_center(team: String) -> Vector2:
	return Vector2(445.0, 0.0) if team == "a" else Vector2(-445.0, 0.0)


static func inner_rect(team: String = "") -> Rect2:
	if team == "a":
		return Rect2(-380.0, -260.0, 380.0, 520.0)
	if team == "b":
		return Rect2(0.0, -260.0, 380.0, 520.0)
	return Rect2(-380.0, -260.0, 760.0, 520.0)


static func _in_rect(pos: Vector2, r: Dictionary, margin: float = 0.0) -> bool:
	var x0: float = float(r.get("x", 0.0)) + margin
	var y0: float = float(r.get("y", 0.0)) + margin
	var x1: float = float(r.get("x", 0.0)) + float(r.get("width", 0.0)) - margin
	var y1: float = float(r.get("y", 0.0)) + float(r.get("height", 0.0)) - margin
	return pos.x >= x0 and pos.x <= x1 and pos.y >= y0 and pos.y <= y1


static func legal(pos: Vector2, team: String, penalized: bool, margin: float = 0.0) -> bool:
	if team != "a" and team != "b":
		return false
	if penalized:
		if not _in_outer_raw(pos, team):
			return false
		if margin <= 0.0:
			return true
		# 外场是凹字形三矩形并集：安全边距要对外轮廓做圆盘腐蚀，
		# 不能对每个子矩形各自内缩（会把主体/手臂的内部接缝误封成不可通行）。
		for i in range(8):
			var a: float = TAU * float(i) / 8.0
			if not _in_outer_raw(pos + Vector2(cos(a), sin(a)) * margin, team):
				return false
		return true
	return _in_rect(pos, _inner_rect_for_team(team), margin)


static func _in_outer_raw(pos: Vector2, team: String) -> bool:
	for r in own_outer_rects(team):
		if _in_rect(pos, r, 0.0):
			return true
	return false


static func _inner_rect_for_team(team: String) -> Dictionary:
	if team == "a":
		return {"x": -380.0, "y": -260.0, "width": 380.0, "height": 520.0}
	return {"x": 0.0, "y": -260.0, "width": 380.0, "height": 520.0}


static func in_own_inner(pos: Vector2, team: String) -> bool:
	return _in_rect(pos, _inner_rect_for_team(team), 0.0)


static func in_own_outer(pos: Vector2, team: String) -> bool:
	for r in own_outer_rects(team):
		if _in_rect(pos, r, 0.0):
			return true
	return false


static func clamp_legal(pos: Vector2, team: String, penalized: bool, margin: float = 6.0) -> Vector2:
	if legal(pos, team, penalized, margin):
		return pos
	if not penalized:
		var r: Dictionary = _inner_rect_for_team(team)
		return Vector2(
			clampf(pos.x, float(r["x"]) + margin, float(r["x"]) + float(r["width"]) - margin),
			clampf(pos.y, float(r["y"]) + margin, float(r["y"]) + float(r["height"]) - margin)
		)
	# 凹字形：取所有合法子矩形最近投影，再取最近；确定性同距取先出现
	var best := pos
	var best_d := INF
	for rr in own_outer_rects(team):
		var x0: float = float(rr["x"]) + margin
		var x1: float = float(rr["x"]) + float(rr["width"]) - margin
		var y0: float = float(rr["y"]) + margin
		var y1: float = float(rr["y"]) + float(rr["height"]) - margin
		var c := Vector2(clampf(pos.x, x0, x1), clampf(pos.y, y0, y1))
		var d := pos.distance_squared_to(c)
		if d < best_d - 0.0001:
			best_d = d
			best = c
	return best


static func clamp_margin(pos: Vector2, team: String, penalized: bool, margin: float = 8.0) -> Vector2:
	return clamp_legal(pos, team, penalized, margin)


## 主客职责站位（均衡，不把固定点当战术结论；用于没有更好任务时的落点）。
static func default_hold_pos(team: String, index: int, mode: String = "balanced") -> Vector2:
	var fwd := attack_dir(team)
	var base := own_inner_center(team)
	var depth := 70.0
	var lateral := 0.0
	if mode == "offensive":
		depth = 130.0
	if mode == "defensive":
		depth = -70.0
	if index == 0:
		lateral = -100.0
	elif index == 2:
		lateral = 100.0
	var p := base + fwd * depth + Vector2(0.0, lateral)
	return clamp_legal(p, team, false, 20.0)


## 均匀离散采样：仅作落点/站位候选，确定性输出。points 限制 max_count。
static func sample_positions(team: String, penalized: bool, anchor: Vector2, radius: float, count: int, margin: float = 16.0) -> Array[Vector2]:
	var out: Array[Vector2] = []
	count = maxi(count, 1)
	var seeds: Array[Vector2] = [
		anchor,
		anchor + Vector2(70.0, 0.0),
		anchor + Vector2(-70.0, 0.0),
		anchor + Vector2(0.0, 70.0),
		anchor + Vector2(0.0, -70.0),
		anchor + Vector2(55.0, 55.0),
		anchor + Vector2(-55.0, 55.0),
		anchor + Vector2(55.0, -55.0),
		anchor + Vector2(-55.0, -55.0),
		anchor + Vector2(110.0, 0.0),
		anchor + Vector2(-110.0, 0.0),
		anchor + Vector2(0.0, 110.0)
	]
	if radius > 0.0:
		seeds = [anchor]
		for i in range(count):
			if i == 0:
				seeds.append(anchor)
				continue
			var ang: float = TAU * float(i - 1) / float(maxi(count - 1, 1))
			seeds.append(anchor + Vector2(cos(ang), sin(ang)) * radius)
	for s in seeds:
		if out.size() >= count:
			break
		var c := clamp_legal(s, team, penalized, margin)
		if not out.has(c):
			out.append(c)
	return out


static func point_to_segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 <= 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func rect_size_of_shape(shape: CollisionShape2D) -> Vector2:
	if shape == null or shape.shape == null:
		return Vector2.ZERO
	if shape.shape is RectangleShape2D:
		return (shape.shape as RectangleShape2D).size
	if shape.shape is CircleShape2D:
		var rr: float = (shape.shape as CircleShape2D).radius
		return Vector2(rr * 2.0, rr * 2.0)
	if shape.shape is CapsuleShape2D:
		var cc: CapsuleShape2D = shape.shape
		return Vector2(cc.radius * 2.0, cc.height)
	return Vector2.ZERO
