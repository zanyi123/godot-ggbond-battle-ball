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

	# ── 2026-12-25 主人红圈纠偏：仅圆台顶面（白线外一圈广场）改统一哑光灰
	var gray_top: MeshInstance3D = venue._world.get_node_or_null("ArenaFloorGrayTop") as MeshInstance3D
	var gray_gm: StandardMaterial3D = gray_top.material_override as StandardMaterial3D if gray_top != null else null
	var gray_ok: bool = gray_gm != null \
		and gray_gm.specular_mode == BaseMaterial3D.SPECULAR_DISABLED \
		and absf(gray_gm.metallic) < 0.001 \
		and gray_gm.roughness >= 0.99 \
		and absf(gray_gm.albedo_color.r - gray_gm.albedo_color.g) < 0.01 \
		and absf(gray_gm.albedo_color.g - gray_gm.albedo_color.b) < 0.01
	_check(gray_ok, "红圈区域（圆台顶面平台）=统一中性灰哑光（无高光/无金属/粗糙1.0）", ("mat=%s" % str(gray_gm.albedo_color)) if gray_gm != null else "mat=null")
	var gt_aabb: AABB = gray_top.get_aabb() if gray_top != null else AABB()
	var gray_top_y: float = gray_top.position.y + gt_aabb.size.y * 0.5 if gray_top != null else -1.0
	var gray_top_r: float = gt_aabb.size.x * 0.5 if gray_top != null else 0.0
	_check(gray_top_y > 0.05 and gray_top_r >= 902.5, "灰台面抬高并盖过主圆台顶缘（消除共面 z-fighting）", "top_y=%.2f r=%.1f" % [gray_top_y, gray_top_r])
	var platform_rings := 0
	var platform_boxes := 0
	var rim_rings := 0
	for c in venue._world.get_children():
		if c is MeshInstance3D:
			var mm: Mesh = c.mesh
			var rr: float = Vector2(c.position.x, c.position.z).length()
			if mm is TorusMesh and c.position.y > 0.5:
				var torus_r: float = (mm as TorusMesh).get_aabb().size.x * 0.5 * c.scale.x
				if torus_r > 700.0 and torus_r < 880.0:
					platform_rings += 1
				elif torus_r >= 880.0:
					rim_rings += 1
			elif mm is BoxMesh and c.position.y > 0.5 and c.position.y < 3.0 and rr > 700.0 and rr < 880.0:
				platform_boxes += 1
	_check(platform_rings == 0 and platform_boxes == 0, "圆台顶面内圈金环/源能蓝环/六条金脉已撤（只留统一灰台面）", "rings=%d boxes=%d" % [platform_rings, platform_boxes])
	_check(rim_rings >= 1, "圆台台缘金环保留", "rim=%d" % rim_rings)
	# 白线框内蓝色禁区底面必须保持原样（不能误改）
	var boundary_mi: MeshInstance3D = fr.get_child(5) as MeshInstance3D
	var bmat: Material = boundary_mi.material_override
	var boundary_ok: bool = bmat is ShaderMaterial and (bmat as ShaderMaterial).shader != null \
		and (bmat as ShaderMaterial).shader.resource_path == "res://scripts/venue/shaders/venue_boundary.gdshader"
	_check(boundary_ok, "白线框内蓝色禁区底面保持原 venue_boundary shader（未改错区域）")
	_check(ResourceLoader.exists("res://scripts/venue/shaders/venue_boundary.gdshader"), "venue_boundary.gdshader 文件保留")

	# ── 2026-12-25：内外场分区只读查询（来自 field_zone.gd，不复制规则）
	var zpts: Array = [
		[Vector2(0, 100), Zone.ZoneType.INNER_FIELD, "内场"],
		[Vector2(-445, 0), Zone.ZoneType.OUTER_LEFT, "左外场"],
		[Vector2(445, 0), Zone.ZoneType.OUTER_RIGHT, "右外场"],
		[Vector2(0, 330), Zone.ZoneType.BLUE_BOUNDARY, "蓝色禁区"],
		[Vector2(0, -330), Zone.ZoneType.BLUE_BOUNDARY, "蓝色禁区(后)"],
		[Vector2(-650, 0), Zone.ZoneType.BLUE_BOUNDARY, "外框外"],
	]
	var zones_ok := true
	for zp in zpts:
		var got: int = venue.query_zone_2d(zp[0])
		if got != zp[1]:
			zones_ok = false
			print("    分区不符 %s got=%d want=%d" % [str(zp[0]), got, zp[1]])
	_check(zones_ok, "query_zone_2d 与 field_zone.get_zone_at 一致（内场/左右外场/禁区对照 6 点）")
	venue._ranger_pos = Vector3(-445.0, 0.1, 0.0)
	venue._update_hud()
	_check(venue._pos_label.text.contains("分区：左外场"), "观览 HUD 只读分区显示（左外场）", venue._pos_label.text)
	venue._ranger_pos = Vector3(0.0, 0.1, 150.0)

	# ── 外饰六元素碑与标题
	_check(venue.ELEMENTS.size() == 6, "六元素源能碑 6 座", ",".join(venue.ELEMENTS.map(func(e): return e["name"])))
	var pylons: Node3D = venue._world.get_node("ElementPylons")
	_check(pylons.get_child_count() == 6, "ElementPylons 子节点 6", "实测 %d" % pylons.get_child_count())
	var title: Label3D = venue._world.get_node("OriginGate").get_node("VenueTitle")
	_check(title != null and title.text == "恒源星火场", "场名牌文字正确", title.text if title else "null")
	_check(venue._world.get_node_or_null("BlueWhitePlanet") != null, "蓝白星远景行星存在")
	# ── 2026-12-25 远景太空/行星升级：分层球壳 + 4K 自产贴图 + 真实光照/微动态
	var p_surf: MeshInstance3D = venue._world.get_node_or_null("BlueWhitePlanet/BlueWhitePlanetSurface") as MeshInstance3D
	var p_cloud: MeshInstance3D = venue._world.get_node_or_null("BlueWhitePlanet/BlueWhitePlanetClouds") as MeshInstance3D
	var p_atmo: MeshInstance3D = venue._world.get_node_or_null("BlueWhitePlanet/BlueWhiteAtmosphere") as MeshInstance3D
	_check(p_surf != null and p_cloud != null and p_atmo != null, "行星分层栈齐全：表面球 + 云层壳 + 大气外晕壳")
	var smesh: SphereMesh = p_surf.mesh as SphereMesh if p_surf != null else null
	var cmesh: SphereMesh = p_cloud.mesh as SphereMesh if p_cloud != null else null
	var amesh: SphereMesh = p_atmo.mesh as SphereMesh if p_atmo != null else null
	_check(smesh != null and smesh.radial_segments == 384 and smesh.rings == 192, "表面球高分段 384×192（二次返修，原 256×128）", "seg=%d rings=%d" % [smesh.radial_segments if smesh != null else -1, smesh.rings if smesh != null else -1])
	_check(cmesh != null and cmesh.radial_segments == 256 and cmesh.rings == 128 and amesh != null and amesh.radial_segments == 192 and amesh.rings == 96, "云壳 256×128 / 大气壳 192×96 独立几何")
	var sr: float = p_surf.scale.x if p_surf != null else 0.0
	var cr: float = p_cloud.scale.x if p_cloud != null else 0.0
	var ar: float = p_atmo.scale.x if p_atmo != null else 0.0
	_check(sr > 0.0 and cr > sr and ar > cr, "壳层半径递增：表面 < 云壳 < 大气外晕", "%.1f < %.1f < %.1f" % [sr, cr, ar])
	_check(p_surf.material_override is ShaderMaterial and p_cloud.material_override is ShaderMaterial and p_atmo.material_override is ShaderMaterial, "三层均为独立 ShaderMaterial")
	var surf_mat: ShaderMaterial = p_surf.material_override as ShaderMaterial if p_surf != null else null
	var cloud_mat: ShaderMaterial = p_cloud.material_override as ShaderMaterial if p_cloud != null else null
	var atmo_mat: ShaderMaterial = p_atmo.material_override as ShaderMaterial if p_atmo != null else null
	_check(surf_mat != null and surf_mat.shader != null and surf_mat.shader.resource_path == "res://scripts/venue/shaders/venue_planet.gdshader" and surf_mat.shader.code.contains("fog_disabled") and surf_mat.shader.code.contains("INV_VIEW_MATRIX") and surf_mat.shader.code.contains("samplerCube") and not surf_mat.shader.code.contains("dir_to_uv"), "地表 shader：samplerCube 方向采样（无 dir_to_uv）+ fog_disabled + INV_VIEW_MATRIX")
	_check(cloud_mat != null and cloud_mat.shader != null and cloud_mat.shader.resource_path == "res://scripts/venue/shaders/venue_planet_clouds.gdshader" and cloud_mat.shader.code.contains("samplerCube") and not cloud_mat.shader.code.contains("dir_to_uv") and cloud_mat.shader.code.contains("fog_disabled") and atmo_mat != null and atmo_mat.shader != null and atmo_mat.shader.resource_path == "res://scripts/venue/shaders/venue_atmosphere.gdshader" and atmo_mat.shader.code.contains("fog_disabled"), "云壳 samplerCube（无 dir_to_uv）/大气壳 fog_disabled")
	var tex_ok := true
	var tex_info: Array = []
	var sky_mat: ShaderMaterial = venue._world.get_node("VenueEnvironment").environment.sky.sky_material
	for tex in [surf_mat.get_shader_parameter("albedo_cube"), surf_mat.get_shader_parameter("height_cube"), surf_mat.get_shader_parameter("cloud_cube"), surf_mat.get_shader_parameter("mask_cube"), sky_mat.get_shader_parameter("star_cube")]:
		if tex is Cubemap:
			tex_info.append("L%d %dx%d mip=%s" % [tex.get_layers(), tex.get_width(), tex.get_height(), str(tex.has_mipmaps())])
		else:
			tex_ok = false
	_check(tex_ok and venue._space_textures.size() == 5, "5 个 Cubemap 全部装载（每枚 6 面）", "textures=%d %s" % [venue._space_textures.size(), str(tex_info)])
	var ac: Cubemap = surf_mat.get_shader_parameter("albedo_cube") as Cubemap
	var hc: Cubemap = surf_mat.get_shader_parameter("height_cube") as Cubemap
	var cc: Cubemap = surf_mat.get_shader_parameter("cloud_cube") as Cubemap
	var mc: Cubemap = surf_mat.get_shader_parameter("mask_cube") as Cubemap
	var sc: Cubemap = sky_mat.get_shader_parameter("star_cube") as Cubemap
	_check(ac != null and ac.get_layers() == 6 and ac.get_width() == 1024 and ac.get_height() == 1024 and cc != null and cc.get_layers() == 6 and cc.get_width() == 1024 and hc != null and hc.get_layers() == 6 and hc.get_width() == 512 and mc != null and mc.get_layers() == 6 and mc.get_width() == 512, "Cubemap 规格：albedo/clouds 1024²×6 面、height/masks 512²×6 面")
	_check(sky_mat.shader != null and sky_mat.shader.resource_path == "res://scripts/venue/shaders/venue_sky.gdshader" and sky_mat.shader.code.contains("samplerCube") and not sky_mat.shader.code.contains("star_map") and sc != null and sc.get_layers() == 6 and sc.get_width() == 1024, "天空 shader 绑定自产 Cubemap 星图（6 面 1024²，无 star_map/等距柱状采样）")
	_check(not sky_mat.shader.code.contains("atan(") and not sky_mat.shader.code.contains("asin(") and surf_mat.shader != null and not surf_mat.shader.code.contains("atan(") and not surf_mat.shader.code.contains("asin(") and cloud_mat.shader != null and not cloud_mat.shader.code.contains("atan(") and not cloud_mat.shader.code.contains("asin(") and atmo_mat.shader != null and not atmo_mat.shader.code.contains("atan(") and not atmo_mat.shader.code.contains("asin("), "全太空 shader 零 atan/asin（无极点/经度回绕缝：天空/地表/云壳/大气）")
	# 微动态：引擎帧驱动 & 确定性单步
	var rot_s0: float = p_surf.rotation.y
	var rot_c0: float = p_cloud.rotation.y
	for fi in 4:
		await process_frame
	var ds: float = absf(wrapf(p_surf.rotation.y - rot_s0, -PI, PI))
	var dc: float = absf(wrapf(p_cloud.rotation.y - rot_c0, -PI, PI))
	_check(ds > 1e-6 and dc > ds and dc > 1.5 * ds, "微动态：地表自转 + 云壳更快漂移（实测帧驱动）", "d_surface=%.6f d_cloud=%.6f" % [ds, dc])
	var rot_sb: float = p_surf.rotation.y
	var rot_cb: float = p_cloud.rotation.y
	venue._update_planet(1.0)
	var rot_s1: float = p_surf.rotation.y
	var rot_c1: float = p_cloud.rotation.y
	var rel1: float = float(surf_mat.get_shader_parameter("cloud_rel_angle"))
	var step_s: float = wrapf(rot_s1 - rot_sb, -PI, PI)
	var step_c: float = wrapf(rot_c1 - rot_cb, -PI, PI)
	_check(step_s > 0.0 and step_c > step_s and absf((rot_c1 - rot_s1) - rel1) < 1e-4, "云影相对角与云壳/地表旋转一致（cloud_rel_angle 同步）", "step_s=%.4f step_c=%.4f rel=%.4f" % [step_s, step_c, rel1])
	# 其它 shader 参数有效性
	_check(surf_mat.get_shader_parameter("sun_dir") is Vector3 and (surf_mat.get_shader_parameter("sun_dir") as Vector3).is_normalized() and surf_mat.get_shader_parameter("ocean_glint") != null and cloud_mat.get_shader_parameter("cloud_opacity") != null and atmo_mat.get_shader_parameter("intensity") != null, "太阳方向/海面高光/云量/大气强度参数均已绑定")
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

	# ── 2026-12-25：比赛模式绑定（外部 field_zone 规则源；预览角色/镜头/HUD 自动停用）
	var zref = Zone.new()
	zref.name = "RuleRef"
	# 后绑定：加入树之后绑定
	venue.bind_match_runtime(zref)
	await process_frame
	await process_frame
	_check(venue.is_match_runtime() and venue._ranger == null and venue._camera == null and venue._hud == null, "后绑定 MATCH：预览 Ranger/相机/HUD 已停用")
	_check(venue.get_node_or_null("VenueHUD") == null and venue.find_children("*", "Camera3D", true, false).is_empty(), "后绑定 MATCH：VenueHUD/预览相机节点已移除")
	_check(venue._world.get_node_or_null("FieldRoot") != null and venue._world.get_node_or_null("WhiteLines").get_child_count() == 93, "MATCH 下球场/白线保留（93 网格）")
	_check(venue.query_zone_2d(Vector2(-445, 0)) == Zone.ZoneType.OUTER_LEFT and venue.query_zone_2d(Vector2(0, 330)) == Zone.ZoneType.BLUE_BOUNDARY, "MATCH 使用注入的 field_zone 查询分区")
	# 前绑定：加入树之前绑定（_ready 跳过预览部件）
	var venue2: Node3D = scene.instantiate()
	venue2.bind_match_runtime(zref)
	root.add_child(venue2)
	await process_frame
	await process_frame
	_check(venue2.is_match_runtime() and venue2.get_node_or_null("VenueHUD") == null and venue2._ranger == null and venue2._camera == null, "前绑定 MATCH：_ready 不建预览角色/相机/HUD")
	_check(venue2._world.get_node_or_null("FieldRoot").get_child_count() == 13 and venue2._world.get_node_or_null("WhiteLines").get_child_count() == 93, "前绑定 MATCH：球场/白线仍完整")
	_check(venue2.query_zone_2d(Vector2(0, 100)) == Zone.ZoneType.INNER_FIELD and venue2.query_zone_2d(Vector2(445, 0)) == Zone.ZoneType.OUTER_RIGHT, "前绑定 MATCH：内外场查询与规则一致")
	_check(venue2._world.get_node_or_null("ArenaFloorGrayTop") != null, "前绑定 MATCH：圆台灰地板仍在")

	# ── 2026-12-25：正式桥开关（默认关；打开即加载本场地并绑规则；占位环境/太阳被清）
	var CFG = load("res://scripts/battle3d/battle3d_const.gd")
	_check(CFG.USE_VENUE_ARENA == false, "正式桥开关默认关（CFG.USE_VENUE_ARENA=false，验收前不改变正式场地）")
	var bridge_script = load("res://scripts/battle3d/battle_arena_3d_bridge.gd")
	var bridge = Node.new()
	bridge.set_script(bridge_script)
	root.add_child(bridge)
	_check(bridge.use_venue_arena == false, "新建桥默认 use_venue_arena=false")
	var fake_world := Node3D.new()
	var fake_env := WorldEnvironment.new()
	fake_env.name = "FakeWorldEnv"
	var fake_sun := DirectionalLight3D.new()
	fake_sun.name = "SunLight"
	fake_world.add_child(fake_env)
	fake_world.add_child(fake_sun)
	root.add_child(fake_world)
	bridge._world = fake_world
	bridge._field_zone = zref as Node2D
	bridge.use_venue_arena = true
	bridge.call("_spawn_field_model")
	await process_frame
	await process_frame
	_check(bridge._venue_model != null and bridge._venue_model.is_match_runtime(), "桥开 use_venue_arena 后加载场地并进入 MATCH")
	_check(bridge._venue_model != null and bridge._venue_model._world.get_node_or_null("WhiteLines").get_child_count() == 93, "桥加载的场地白线完整（93 网格）")
	_check(fake_world.get_node_or_null("FakeWorldEnv") == null and fake_world.get_node_or_null("SunLight") == null, "桥的占位环境/太阳被移除（由场地天空/灯光接管）")
	_check(bridge._venue_model != null and bridge._venue_model.get_node_or_null("VenueHUD") == null, "桥加载的场地不显示预览 HUD")
	zref.free()

	print("\n========== 结果：%d PASS / %d FAIL ==========\n" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
