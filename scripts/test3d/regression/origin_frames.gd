extends SceneTree
## 运行时抓帧，在 user:// 下输出。
func _initialize():
	call_deferred("run")

func shot(title: String):
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	print("shot ",title," ",img.save_png("user://"+title+".png")," ",OS.get_user_data_dir())

func run():
	if not "/.godot/origin-test/" in OS.get_user_data_dir().replace("\\","/"):
		quit(2)
		return
	var save = root.get_node("PlayerSaveManager")
	for k in ["origin_captures","spirit_system","origin_ranger"]:
		save.save_data.erase(k)
	change_scene_to_file("res://scenes/main/main_menu.tscn")
	await scene_changed
	current_scene._on_enter_player_mode()
	await shot("lobby")
	var button = current_scene.get_node("BtnOrigin")
	for press in [true,false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = button.get_global_rect().get_center()
		click.pressed = press
		root.push_input(click,true)
	await scene_changed
	await shot("entry")
	var scene = current_scene
	scene.roster.open(1)
	for i in range(1,6):
		scene.roster._choose(i)
		await shot("choose"+str(i))
	scene.roster._close(1)
	scene.set_physics_process(false)
	for item in scene.traversal.items.slice(0,2):
		scene.pos = item.at+Vector2.DOWN*(198 if item.high else 104)
		scene.yaw = 1.17
		scene.zoom = 316
		scene.interact = true
		for frame in 84:
			scene._physics_process(1.0/60)
			if frame==18 or frame==36:
				await shot(("climb" if item.high else "vault")+str(frame))
		if item.high:
			scene.interact = true
			for frame in 55:
				scene._physics_process(1.0/60)
	scene.yaw = 0
	scene.zoom = 355
	scene.pos = Vector2(-5400,5000)
	scene.hero.rotation.y = 0
	var e := InputEventKey.new()
	e.keycode = KEY_SPACE
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	for i in 57:
		scene._physics_process(1.0/60)
	await shot("fight")
	e = e.duplicate()
	e.pressed = false
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	scene.map_open = true
	await shot("map")
	scene.map_open = false
	for i in 170:
		scene.rules.tick(1.0/60, scene.pos, true)
	scene._update_view(0.01,Vector2.ZERO)
	await shot("caught")
	scene.rules.life = 100
	var dm = root.get_node("DataManager")
	scene.rules.setup(dm.elements,dm.spirits,scene.rules.records,-1)
	for i in [1,6,12,16,20,22]:
		scene._switch_ranger(1+i/5)
		scene.pos = scene.rules.sites[i].at + Vector2(78,313)
		scene.delay = 0
		scene.yaw = 0.0
		scene.pitch = 0.235
		scene.zoom = 313.0
		scene.rules.life = 100
		for step in 32:
			scene._physics_process(1.0/60)
		await shot("zone"+str(i))
		scene.set_physics_process(false)
		scene.hud.hide()
		scene.hero.hide()
		scene.feedback.hide()
		scene.wild.hide()
		var pet = scene.units[scene.rules.sites[i].id]
		var aim: Vector3 = pet.position+Vector3.UP*58
		scene.camera.position = aim+Vector3(153,63,188).rotated(Vector3.UP,pet.rotation.y)
		scene.camera.look_at(aim)
		scene.camera.fov = 38
		await shot("portrait"+str(i))
		scene.camera.fov = 62
		scene.hud.show()
		scene.hero.show()
		scene.feedback.show()
		scene.wild.show()
	scene.pos = Vector2(2020,4200)
	scene.zoom = 398
	scene.rules.target = {}
	scene.rules.charge = 0
	scene.delay = 0
	scene.yaw = PI/2
	scene.pitch = 0.11
	scene._update_view(0.1,Vector2.ZERO)
	await shot("water")
	quit()
