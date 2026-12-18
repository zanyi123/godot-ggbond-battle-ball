extends SceneTree
## --fixed-fps 30，按场景切镜。仅在隔离测试档使用。
var game
var frame := 0

func _initialize():
	call_deferred("record")

func key(code: Key, down: bool):
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func clip(count: int, turn := 0.0):
	for i in count:
		await process_frame
		game.roster.heading += turn
		for j in 2:
			game._physics_process(1.0/60)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		if img.save_jpg("user://motion/frame%04d.jpg"%frame,0.94)!=OK:
			quit(1)
			return
		frame += 1
	print("Motion ",frame," ",game.pos," ",game.traversal.action," ",game.rules.life," ",game.rules.records.size())

func record():
	if not "/.godot/origin-test/" in OS.get_user_data_dir().replace("\\","/"):
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(OS.get_user_data_dir()+"/motion")
	var save = root.get_node("PlayerSaveManager")
	for k in ["origin_captures","spirit_system","origin_ranger"]:
		save.save_data.erase(k)
	game = load("res://scenes/origin/origin.tscn").instantiate()
	game.encounter_seed = -1
	root.add_child(game)
	current_scene = game
	game.set_physics_process(false)
	game.roster.open(1)
	for n in range(1,6):
		if n!=1:
			game.roster._choose(n)
		await clip(24,0.022)
	game.roster._close(1)
	game.zoom = 300
	game.pos = game.rules.START+Vector2.DOWN*660
	Input.action_press("move_up")
	await clip(43)
	key(KEY_SHIFT,true)
	await clip(53)
	key(KEY_SHIFT,false)
	Input.action_release("move_up")
	for item in game.traversal.items.slice(0,2):
		game.pos = item.at+Vector2.DOWN*(198 if item.high else 104)
		game.yaw = 1.17
		game.zoom = 313
		await clip(7)
		game.interact = true
		await clip(46 if item.high else 29)
		if item.high:
			game.interact = true
			await clip(32)
	var dm = root.get_node("DataManager")
	for i in [0,6,12,16,20,22]:
		game.rules.setup(dm.elements,dm.spirits,game.rules.records,-1)
		game._switch_ranger(1+i/5)
		game.pos = game.rules.sites[i].at + Vector2(60,379)
		game.yaw = 0.0
		game.pitch = 0.217
		game.zoom = 360
		game.hero.rotation.y = 0
		game.delay = 0
		key(KEY_SPACE,i<16)
		await clip(132 if i==0 else 73)
		key(KEY_SPACE,false)
		print("site ",i," ",game.rules.sites[i].phase)
	print("MOTION COMPLETE ",frame)
	quit()
