class_name SpiritAINavGrid
extends RefCounted
## 31号工单：受限网格寻路。合法区域由 FieldModel 决定；障碍清理由调用方提供纯回调。
## 返回 {ok, path:[Vector2...含终点], expansions, reason}；固定邻居顺序且无随机。

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)
]


static func _bounds(team: String, penalized: bool) -> Rect2:
	if not penalized:
		return SpiritAIFieldModel.inner_rect(team)
	if team == "b":
		return Rect2(-510.0, -325.0, 260.0, 650.0)
	return Rect2(250.0, -325.0, 260.0, 650.0)


static func _cell_pos(gx: int, gy: int, origin: Vector2, cell: float) -> Vector2:
	return origin + Vector2((float(gx) + 0.5) * cell, (float(gy) + 0.5) * cell)


static func _blocked(cb: Callable, pos: Vector2) -> bool:
	return cb.is_valid() and bool(cb.call(pos))


static func _passable(pos: Vector2, team: String, penalized: bool, cb: Callable) -> bool:
	return SpiritAIFieldModel.legal(pos, team, penalized, 10.0) and not _blocked(cb, pos)


static func find_path(start: Vector2, goal: Vector2, team: String, penalized: bool, cell_size: float = 20.0, max_expansions: int = 1024, is_blocked: Callable = Callable()) -> Dictionary:
	var bounds: Rect2 = _bounds(team, penalized)
	var cell: float = maxf(cell_size, 8.0)
	var w: int = maxi(1, int(floor(bounds.size.x / cell)))
	var h: int = maxi(1, int(floor(bounds.size.y / cell)))
	var origin: Vector2 = bounds.position
	var cell_count: int = w * h
	var passable: Array[bool] = []
	passable.resize(cell_count)
	for gy in range(h):
		for gx in range(w):
			passable[gy * w + gx] = _passable(_cell_pos(gx, gy, origin, cell), team, penalized, is_blocked)
	var start_safe: Vector2 = SpiritAIFieldModel.clamp_legal(start, team, penalized, 8.0)
	var goal_safe: Vector2 = SpiritAIFieldModel.clamp_legal(goal, team, penalized, 12.0)
	var sg := _nearest_passable(start_safe, passable, w, h, origin, cell)
	var gg := _nearest_passable(goal_safe, passable, w, h, origin, cell)
	if sg.x < 0 or gg.x < 0:
		return {"ok": false, "path": [], "expansions": 0, "reason": "no_passable_cell"}
	var s_id: int = sg.y * w + sg.x
	var g_id: int = gg.y * w + gg.x
	var g_pos: Vector2 = _cell_pos(gg.x, gg.y, origin, cell)
	if s_id == g_id:
		return {"ok": true, "path": [g_pos], "expansions": 0, "reason": ""}
	var g_cost: Dictionary = {s_id: 0.0}
	var f_cost: Dictionary = {s_id: start_safe.distance_to(g_pos)}
	var parent: Dictionary = {s_id: -1}
	var closed: Dictionary = {}
	var open: Array[int] = [s_id]
	var expansions: int = 0
	while not open.is_empty():
		var best_i: int = 0
		var best_id: int = open[0]
		var best_f: float = float(f_cost.get(best_id, INF))
		for i in range(1, open.size()):
			var oid: int = open[i]
			var of: float = float(f_cost.get(oid, INF))
			if of < best_f - 0.000001 or (absf(of - best_f) <= 0.000001 and oid < best_id):
				best_f = of
				best_id = oid
				best_i = i
		open.remove_at(best_i)
		if closed.has(best_id):
			continue
		closed[best_id] = true
		expansions += 1
		if expansions > max_expansions:
			return {"ok": false, "path": [], "expansions": expansions, "reason": "max_expansions"}
		if best_id == g_id:
			var rev: Array[Vector2] = []
			var cur: int = best_id
			var guard: int = 0
			while cur >= 0 and guard < cell_count + 5:
				var cx: int = cur % w
				var cy: int = cur / w
				rev.append(_cell_pos(cx, cy, origin, cell))
				cur = int(parent.get(cur, -1))
				guard += 1
			rev.reverse()
			# 终点尽量贴近真实目标（若直线可达）
			if not _blocked(is_blocked, goal_safe) and _line_clear(rev[rev.size() - 1], goal_safe, team, penalized, is_blocked):
				rev.append(goal_safe)
			return {"ok": true, "path": rev, "expansions": expansions, "reason": ""}
		var bx: int = best_id % w
		var by: int = best_id / w
		for di in range(DIRS.size()):
			var d: Vector2i = DIRS[di]
			var nx: int = bx + d.x
			var ny: int = by + d.y
			if nx < 0 or ny < 0 or nx >= w or ny >= h:
				continue
			var nid: int = ny * w + nx
			if not passable[nid] or closed.has(nid):
				continue
			if d.x != 0 and d.y != 0:
				if not passable[by * w + nx] or not passable[ny * w + bx]:
					continue
			var step: float = cell if (d.x == 0 or d.y == 0) else cell * 1.41421356
			var ng: float = float(g_cost.get(best_id, INF)) + step
			if ng + 0.000001 < float(g_cost.get(nid, INF)):
				g_cost[nid] = ng
				var npos: Vector2 = _cell_pos(nx, ny, origin, cell)
				f_cost[nid] = ng + npos.distance_to(g_pos)
				parent[nid] = best_id
				open.append(nid)
	return {"ok": false, "path": [], "expansions": expansions, "reason": "unreachable"}


static func _nearest_passable(pt: Vector2, passable: Array[bool], w: int, h: int, origin: Vector2, cell: float) -> Vector2i:
	var gx: int = clampi(int(floor((pt.x - origin.x) / cell)), 0, w - 1)
	var gy: int = clampi(int(floor((pt.y - origin.y) / cell)), 0, h - 1)
	if passable[gy * w + gx]:
		return Vector2i(gx, gy)
	var best := Vector2i(-1, -1)
	var best_d := INF
	for y in range(h):
		for x in range(w):
			if not passable[y * w + x]:
				continue
			var d: float = _cell_pos(x, y, origin, cell).distance_squared_to(pt)
			if d < best_d - 0.0001:
				best_d = d
				best = Vector2i(x, y)
	return best


static func _line_clear(a: Vector2, b: Vector2, team: String, penalized: bool, is_blocked: Callable) -> bool:
	var d: float = a.distance_to(b)
	if d <= 0.001:
		return true
	var steps: int = maxi(1, int(ceil(d / 8.0)))
	for i in range(1, steps + 1):
		var p: Vector2 = a.lerp(b, float(i) / float(steps))
		if not SpiritAIFieldModel.legal(p, team, penalized, 8.0) or _blocked(is_blocked, p):
			return false
	return true


static func smooth_path(path: Array, team: String, penalized: bool, is_blocked: Callable = Callable()) -> Array:
	if path.size() <= 2:
		return path
	var out: Array = [path[0]]
	var i: int = 0
	while i < path.size() - 1:
		var j: int = path.size() - 1
		while j > i + 1 and not _line_clear(path[i], path[j], team, penalized, is_blocked):
			j -= 1
		out.append(path[j])
		i = j
	return out
