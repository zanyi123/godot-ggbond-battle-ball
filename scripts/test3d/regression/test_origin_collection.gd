extends SceneTree
## 只在隔离档运行。APPDATA 指向工程的 .godot/collection-test 后运行。
var passed := 0
var failed := 0

func _initialize():
	call_deferred("run")

func check(ok: bool, name: String):
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL ",name)

func click(button: Control):
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = button.get_global_rect().get_center()
		event.pressed = pressed
		root.push_input(event,true)
	await process_frame

func shot(title: String):
	if DisplayServer.get_name()=="headless":
		return
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png("user://"+title+".png")==OK, "截图 "+title)

func run():
	if not "/.godot/collection-test/" in OS.get_user_data_dir().replace("\\","/"):
		printerr("需使用隔离的 APPDATA=.godot/collection-test")
		quit(2)
		return
	var records = load("res://scripts/systems/spirit_system/origin_collection.gd")
	if records == null:
		quit(1)
		return
	var save = root.get_node("PlayerSaveManager")
	var data = root.get_node("DataManager")
	save.load_slot(1)
	save.save_data.erase("spirit_system")
	save.save_data.erase("origin_captures")
	check(records.load_records(save).is_empty(), "空存档")
	var old := {"spirit_caomu_0":"spirit_caomu"}
	save.save_data.origin_captures = old
	save.save_data.spirit_system = {"other_setting":7}
	var merged: Dictionary = records.load_records(save)
	check(merged==old,"旧记录兼容")
	merged["spirit_bingxue_1"] = "spirit_bingxue"
	check(old.size()==1, "旧数据隔离")
	records.store_records(save,merged)
	merged.clear()
	save.load_slot(1)
	check(save.save_data.spirit_system.other_setting==7,"保留其他字段")
	check(records.load_records(save).size()==2,"合并后重载")
	var species: Array = data.spirits.duplicate(true)
	var skills: Array = data.skills.duplicate(true)
	change_scene_to_file("res://scenes/main/main_menu.tscn")
	await scene_changed
	current_scene._on_enter_player_mode()
	await process_frame
	await click(current_scene.get_node("BtnSpirits"))
	var ui = current_scene.get_node("SpiritUI")
	var entry = ui.get_node_or_null("BtnOriginCollection")
	check(entry!=null and entry.is_visible_in_tree(),"从元灵系统进入")
	if entry==null:
		quit(1)
		return
	await shot("collection_entry")
	var before = save.save_data.duplicate(true)
	await click(entry)
	var page = ui.get_node("OriginCollection")
	check(page.is_visible_in_tree() and page.species.size()==6,"六兽数据齐备")
	check(page.counts.get("spirit_caomu")==1 and page.counts.get("spirit_bingxue")==1,"跨版数据同步")
	for i in 6:
		await click(page.rows[i])
		var info: Dictionary = page.species[i]
		check(page.selected==i and page.model.kind==info.key, "选中 "+info.title)
		check(page.model.get_viewport().world_3d != root.world_3d, "独立模型世界")
		check(page.details["skill"].text==info.skill.name,"技能名称 "+info.title)
		check(page.details["behavior"].text.contains("主动" if info.aggressive else "被动"),"习性 "+info.title)
		check(page.details["status"].text.contains("已捕捉" if page.counts.get(info.id,0)>0 else "未捕捉"),"收集状态")
		await shot("collection_"+str(i))
		await click(page.demo)
		check(page.play_time>=0,"动作演示按钮")
		page.play_time = info.skill.windup + info.skill.duration*0.5
		page._process(0.001)
		check(page.model.last_phase=="attack","实战攻击动作")
		page.play_time = 20.0
		page._process(0.001)
		check(page.model.last_phase=="idle" and page.play_time<0,"回到待机")
	var angle: float = page.model.rotation.y
	var drag := InputEventMouseButton.new()
	drag.button_index = MOUSE_BUTTON_LEFT
	drag.position = Vector2(640,410)
	drag.pressed = true
	root.push_input(drag,true)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(80,0)
	motion.position = drag.position + motion.relative
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion,true)
	var release = drag.duplicate()
	release.pressed = false
	root.push_input(release,true)
	check(page.model.rotation.y!=angle and page.manual,"拖动旋转")
	var wheel = drag.duplicate()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	root.push_input(wheel,true)
	var wheel_end = wheel.duplicate()
	wheel_end.pressed = false
	root.push_input(wheel_end,true)
	check(page.camera.fov<36.0,"滚轮缩放")
	var reset = drag.duplicate()
	reset.double_click = true
	root.push_input(reset,true)
	root.push_input(release.duplicate(),true)
	await process_frame
	check(page.camera.fov==36.0 and not page.manual,"双击复原")
	check(save.save_data==before,"预览不改档")
	check(data.spirits.size()==species.size() and data.skills==skills,"不覆盖参赛物种或技能")
	await click(page.get_node("Return"))
	await process_frame
	check(not ui.has_node("OriginCollection") and ui.is_visible_in_tree(),"退出图鉴还原元灵页")
	await click(entry)
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	root.push_input(key,true)
	await process_frame
	await process_frame
	check(not ui.has_node("OriginCollection"),"Esc 返回")
	print("ORIGIN COLLECTION ",passed," passed / ",failed," failed")
	quit(int(failed>0))
