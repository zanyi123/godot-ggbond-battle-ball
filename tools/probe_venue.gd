extends SceneTree
## 恒源星火场 · 自动探针（2026-12-22）
## 验证：场景可建、白线几何与 field_zone.gd 一致、6 座元素碑、5 名源地角色可切换（33 骨）。
## 运行：godot --headless --path <项目> --script tools/probe_venue.gd
## 注意：白线 93 个网格 = 外边界4 + 内场4 + 中线1 + 左右凹外场各10 + 中圈64；几何与权威常量一致。

var _pass := 0
var _fail := 0

func _check(cond: bool, label: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS: ", label, ("  " + detail) if detail != "" else "")
	else:
		_fail += 1
		print("  FAIL: ", label, ("  " + detail) if detail != "" else "")


func _initialize() -> void:
	_run()


func _run() -> void:
	print("\n========== 恒源星火场 · 场景探针 ==========\n")
	var scene: PackedScene = load("res://scenes/venue/arena_venue.tscn")
	_check(scene != null, "场景 arena_venue.tscn 可加载")
	if scene == null:
		quit(1); return
	var venue: Node3D = scene.instantiate()
	root.add_child(venue)
	await process_frame
	await process_frame
	await process_frame

	var Zone = load("res://scripts/battle/field_zone.gd")
	# ── 白线：93 个网格，几何精确
	var lines: Node3D = venue._world.get_node("WhiteLines")
	_check(lines.get_child_count() == 93, "白线网格数 93（4外框+4内框+1中线+20凹边+64中圈）", "实测 %d" % lines.get_child_count())
	var bmin := Vector3(INF, INF, INF)
	var bmax := Vector3(-INF, -INF, -INF)
	for c in lines.get_children():
		var mi := c as MeshInstance3D
		var bb: AABB = mi.transform * mi.get_aabb()
		bmin = bmin.min(bb.position)
		bmax = bmax.max(bb.position + bb.size)
	_check(absf(bmin.x + 653.5) < 0.2 and absf(bmax.x - 653.5) < 0.2, "白线外边界 x=±650（线宽7/2=3.5）", "bbox x=[%.2f, %.2f]" % [bmin.x, bmax.x])
	_check(absf(bmin.z + 393.5) < 0.2 and absf(bmax.z - 393.5) < 0.2, "白线外边界 z=±390", "bbox z=[%.2f, %.2f]" % [bmin.z, bmax.z])
	# 中圈半径 60（64 段，每段中心到原点 ~60；取各段中心统计）
	var ring_found := 0
	for c in lines.get_children():
		var mi3 := c as MeshInstance3D
		var d: float = Vector2(mi3.position.x, mi3.position.z).length()
		if absf(d - 60.0) < 0.6 and mi3.get_aabb().size.x < 10.0:
			ring_found += 1
	_check(ring_found == 64, "中圈半径=60（Zone.CENTER_CIRCLE_RADIUS，64 段）", "找到 %d 段" % ring_found)
	# 中线在 x=0、z=-260..260
	var mid_count := 0
	for c in lines.get_children():
		var mi2 := c as MeshInstance3D
		var bb2: AABB = mi2.transform * mi2.get_aabb()
		if absf(bb2.position.x + bb2.size.x * 0.5) < 0.2 and absf(bb2.size.x - 5.0) < 0.3 and bb2.size.z > 500.0:
			mid_count += 1
			_check(absf(bb2.position.z + 260.0) < 0.2 and absf(bb2.size.z - 520.0) < 0.3, "中线几何 z=-260..260（中线宽5）", "z=[%.1f, %.1f]" % [bb2.position.z, bb2.position.z + bb2.size.z])
	_check(mid_count == 1, "中线存在且唯一", "count=%d" % mid_count)

	# ── 场地表面：内场 760×520，六块外场
	var fr: Node3D = venue._world.get_node("FieldRoot")
	_check(fr.get_child_count() == 13, "FieldRoot 子节点 13（底石座+4描边+禁区+内场+6外场）", "实测 %d" % fr.get_child_count())
	var inner: Dictionary = Zone.INNER
	var inner_mi := fr.get_child(6) as MeshInstance3D
	var ib: AABB = inner_mi.get_aabb()
	_check(inner_mi.position.is_equal_approx(Vector3(inner["x"] + inner["width"] * 0.5, 0.25, inner["y"] + inner["height"] * 0.5)), "内场中心与 Zone.INNER 一致", str(inner_mi.position))
	_check(absf(ib.size.x - inner["width"]) < 0.1 and absf(ib.size.z - inner["height"]) < 0.1, "内场尺寸 760×520", str(ib.size))
	var outer_specs := [
		[-445.0, 0.0, 130.0, 650.0, "左外场主体"], [-315.0, -292.5, 130.0, 65.0, "左上臂"], [-315.0, 292.5, 130.0, 65.0, "左下臂"],
		[445.0, 0.0, 130.0, 650.0, "右外场主体"], [315.0, -292.5, 130.0, 65.0, "右上臂"], [315.0, 292.5, 130.0, 65.0, "右下臂"],
	]
	var ok_outer := true
	for i in 6:
		var mi3 := fr.get_child(7 + i) as MeshInstance3D
		var s: Array = outer_specs[i]
		if not mi3.position.is_equal_approx(Vector3(s[0], 0.25, s[1])):
			ok_outer = false
		if absf(mi3.get_aabb().size.x - s[2]) > 0.1 or absf(mi3.get_aabb().size.z - s[3]) > 0.1:
			ok_outer = false
	_check(ok_outer, "6 块凹字形外场位置/尺寸与 Zone.LEFT/RIGHT_OUTER 一致")

	# ── 外饰六元素碑与标题
	_check(venue.ELEMENTS.size() == 6, "六元素源能碑 6 座", ",".join(venue.ELEMENTS.map(func(e): return e["name"])))
	var pylons: Node3D = venue._world.get_node("ElementPylons")
	_check(pylons.get_child_count() == 6, "ElementPylons 子节点 6", "实测 %d" % pylons.get_child_count())
	var title: Label3D = venue._world.get_node("OriginGate").get_node("VenueTitle")
	_check(title != null and title.text == "恒源星火场", "场名牌文字正确", title.text if title else "null")
	_check(venue._world.get_node_or_null("BlueWhitePlanet") != null, "蓝白星远景行星存在")
	_check(venue._world.get_node_or_null("CloudSea") != null, "云海平面存在")
	_check(venue._world.get_node_or_null("Tribunes") != null, "环形看台存在")
	_check(venue._world.get_node_or_null("AncientDebris") != null, "高级文明残骸环存在")

	# ── 角色：5 名源地 Ranger 全部可切换，33 骨
	var names := ["林源", "石岳", "伊斯克拉", "霜见", "清鸢"]
	for i in 5:
		venue._spawn_ranger(i)
		await process_frame
		var r = venue._ranger
		var bones: int = r.rig.get_bone_count() if r.rig != null else -1
		var meshes: int = r.find_children("*", "MeshInstance3D", true, false).size()
		_check(r != null and bones == 33 and meshes >= 5 and r.is_visible_in_tree(), "Ranger %d %s：33 骨、可见" % [i + 1, names[i]], "bones=%d meshes=%d" % [bones, meshes])
	venue._spawn_ranger(0)
	await process_frame
	_check(venue._camera != null and venue._camera.current, "相机已激活（默认第三人称）")
	_check(venue._hud != null, "HUD 已建立")
	var win_pos: Vector2i = DisplayServer.window_get_position()
	print("  INFO: window pos=%s（离屏夹具应位于屏幕外；直接运行 arena_venue.tscn 则是正常窗口）" % str(win_pos))

	print("\n========== 结果：%d PASS / %d FAIL ==========\n" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
