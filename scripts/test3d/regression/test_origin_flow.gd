extends SceneTree
## 必须在独立的 APPDATA=.godot/origin-test 下跑，避免覆盖真实玩家进度。
var passed := 0
var failed := 0

func check(ok: bool, msg: String):
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL ",msg)

func _initialize():
	call_deferred("run")

func key(code: Key, pressed: bool):
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func run():
	if not "/.godot/origin-test/" in OS.get_user_data_dir().replace("\\","/"):
		printerr("需要隔离目录 .godot/origin-test")
		quit(2)
		return
	var save = root.get_node("PlayerSaveManager")
	save.save_data.erase("origin_captures")
	save.save_data.erase("spirit_system")
	save.save_data.erase("origin_ranger")
	save.save_slot()
	change_scene_to_file("res://scenes/main/main_menu.tscn")
	await scene_changed
	current_scene._on_enter_player_mode()
	await process_frame
	var button = current_scene.get_node_or_null("BtnOrigin")
	check(button != null and button.is_visible_in_tree(), "F1 玩家入口")
	if not button:
		quit(1)
		return
	button.pressed.emit()
	await scene_changed
	var game = current_scene
	var field = game.rules
	check(game.name=="Origin" and game.units.size()==24,"F2 场景")
	check(game.hero.rig.get_bone_count()==33,"F3 林源骨架")
	var models := {}
	for s in field.sites:
		var pet = game.units[s.id]
		check(pet.kind==s.key and pet.body.get_child_count()>0,"F4 模型 "+s.title)
		models[pet.kind] = true
	check(models.size()==6,"F5 六种")
	check(field.target.is_empty(),"F6 入口安全")
	check(game.hud.site_at((game.hud.map_center+field.sites[3].at*game.hud.SCALE)*game.hud.size/Vector2(1440,900))==field.sites[3],"F7 地图追踪")
	reachability(field)
	game.set_physics_process(false)
	for i in [2,3,4,5,1]:
		key(KEY_V,true)
		key(KEY_V,false)
		check(game.roster.visible,"F18 V 打开")
		key(KEY_1+i-1,true)
		key(KEY_1+i-1,false)
		key(KEY_ENTER,true)
		key(KEY_ENTER,false)
		await process_frame
		check(game.hero.number==i and game.hero.rig.get_bone_count()==33 and save.save_data.get("origin_ranger")==i,"F19 五名球员切换 "+str(i))
		var rock = game.traversal.items[1]
		game.pos = rock.at+Vector2.DOWN*198
		game.hero.rotation.y = 0
		game.interact = true
		for f in 20:
			game._physics_process(1.0/60)
		var rig: Skeleton3D = game.hero.rig
		for side in ["Left","Right"]:
			var hand := rig.get_bone_global_pose(rig.find_bone(side+"Hand")).origin
			var goal: Vector3 = game.hero.grip + Vector3(-18 if side=="Left" else 18,2,0)
			var gap := hand.distance_to(goal)
			print("Grip ",i," ",side," ",gap)
			check(gap<5.0,"F28 双手抓握 "+str(i)+side)
		for f in 56:
			game._physics_process(1.0/60)
		game.interact = true
		for f in 48:
			game._physics_process(1.0/60)
	print("地标数 ",game.traversal.items.size())
	var tr = game.traversal
	check(tr.items.size()>=2,"F20 地标")
	for mark in tr.items:
		var p: Vector2 = mark.at+Vector2.DOWN*(198 if mark.high else 104)
		var ok: bool = field.walkable(p) and tr.begin(p,Vector2.UP)
		if ok:
			for f in 72:
				p = tr.advance(p,Vector2.ZERO,1.0/60)
			if mark.high:
				ok = tr.begin(p,Vector2.UP)
				for f in 48:
					p = tr.advance(p,Vector2.ZERO,1.0/60)
		check(ok and tr.ledge.is_empty() and field.walkable(p) and p.y<mark.at.y,"F29 全图地标通行 "+str(mark.at))
	for mark in tr.items.slice(0,2):
		game.pos = mark.at+Vector2.DOWN*(204 if mark.high else 95)
		game.hero.rotation.y = 0
		key(KEY_E,true)
		key(KEY_E,false)
		for f in 20:
			game._physics_process(1.0/60)
		check(tr.action==("climb" if mark.high else "vault") and game.hero.position.y>game.land.level(game.pos)+8,"F21 起跳")
		for f in 60:
			game._physics_process(1.0/60)
		if mark.high:
			check(not tr.ledge.is_empty() and absf(game.hero.position.y-mark.top)<1.0,"F22 到达岩台")
			key(KEY_E,true)
			key(KEY_E,false)
			for f in 55:
				game._physics_process(1.0/60)
		check(tr.ledge.is_empty() and field.walkable(game.pos) and game.pos.y<mark.at.y,"F23 安全落地")
	game.pos = field.START
	game.yaw = 0
	field.setup(root.get_node("DataManager").elements,root.get_node("DataManager").spirits,{},-1)
	Input.action_press("move_up")
	for i in 92:
		game._physics_process(1.0/60)
	Input.action_release("move_up")
	check(field.target.is_empty() and game.pos.y<field.START.y and field.life==100,"F8 被动型接近不攻击")
	key(KEY_SPACE,true)
	for i in 45:
		game._physics_process(1.0/60)
	check(game.beam.visible and field.target.hp<field.target.max_hp,"F9 空格出光")
	var laser_start: Vector3 = game.core.transform*Vector3.DOWN
	check(laser_start.distance_to(game.hero.emitter())<0.05,"F24 当前物理步手环与激光接合")
	key(KEY_SPACE,false)
	Input.action_press("move_down")
	# 青藤命中后定身。验证实际出圈的那一帧，不把行走速度写成固定脱战时间。
	var rooted := 0
	var crossed := false
	for i in 270:
		var prior: Vector2 = game.pos
		var immobilized: bool = field.move_scale == 0
		game._physics_process(1.0/60)
		if immobilized and prior.is_equal_approx(game.pos):
			rooted += 1
		var distance: float = game.pos.distance_to(field.sites[0].at)
		if i==189:
			print("F10 frame 190: ", distance," rooted ",rooted)
		if distance>field.TERRITORY:
			crossed = true
			print("F10 exit frame ", i+1," / ",distance)
			break
		if field.target.is_empty():
			break
	Input.action_release("move_down")
	check(rooted>=53 and rooted<=55,"F25 青藤缠绕约0.9秒")
	check(crossed and field.target.is_empty() and not game.beam.visible and field.move_scale==1.0,"F10 出圈当帧脱战")
	game.pos = field.START-Vector2(0,390)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = true
	Input.parse_input_event(mouse)
	Input.flush_buffered_events()
	for i in 229:
		game._physics_process(1.0/60)
	mouse = mouse.duplicate()
	mouse.pressed = false
	Input.parse_input_event(mouse)
	Input.flush_buffered_events()
	check(field.records.size()==1 and game.units.size()==23,"F11 左键捕捉")
	save.load_slot(1)
	check(save.save_data.get("spirit_system",{}).get("origin_captures",{}).size()==1,"F12 落盘")
	game.pos = field.sites[16].at+Vector2(250,0)
	for i in 1500:
		if game.leaving:
			break
		game._physics_process(1.0/60)
	check(field.life<=0 and game.leaving,"F13 败退")
	if not game.leaving:
		quit(1)
		return
	await scene_changed
	check(current_scene.has_node("BtnOrigin"),"F14 回到玩家大厅")
	current_scene.get_node("BtnOrigin").pressed.emit()
	await scene_changed
	check(current_scene.units.size()==23 and not current_scene.units.has(field.sites[0].id),"F15 重进")
	key(KEY_ESCAPE,true)
	key(KEY_ESCAPE,false)
	await scene_changed
	check(current_scene.has_node("BtnOrigin"),"F16 主动离开")
	current_scene.get_node("BtnSpirits").pressed.emit()
	await process_frame
	var ui = current_scene.get_node("SpiritUI")
	ui.get_node("BtnOriginCollection").pressed.emit()
	await process_frame
	var page = ui.get_node("OriginCollection")
	check(page.is_visible_in_tree() and page.counts.get("spirit_caomu")==1,"F26 捕捉后从大厅打开图鉴")
	check(page.details["status"].text.contains("已捕捉") and page.details["skill"].text==field.sites[0].skill.name,"F27 实战与图鉴技能一致")
	print("ORIGIN FLOW ",passed," passed / ",failed," failed")
	quit(int(failed>0))

func reachability(field):
	# 整张地图按 100 像素采样，通向全部领地的路径还须逐段检查碰撞。
	var start: Vector2 = field.START.snapped(Vector2(100,100))
	var todo := [start]
	var seen := {start:true}
	var index := 0
	while index<todo.size():
		var p: Vector2 = todo[index]
		index += 1
		for step in [Vector2.UP,Vector2.DOWN,Vector2.LEFT,Vector2.RIGHT]:
			var dst: Vector2 = p+step*100
			if not seen.has(dst) and field.walkable(dst) and field.move(p,step*100)==dst:
				todo.append(dst)
				seen[dst] = true
	for s in field.sites:
		check(seen.has(s.at.snapped(Vector2(100,100))), "F17 连通 "+s.id)
	print("可达网格 ",seen.size())
