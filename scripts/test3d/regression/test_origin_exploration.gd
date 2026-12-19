extends SceneTree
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

func wheel(game, button):
	var e := InputEventMouseButton.new()
	e.pressed = true
	e.button_index = button
	game._unhandled_input(e)
	for i in 50:
		game._update_view(1.0/60,Vector2.ZERO)

func run():
	if not "/.godot/origin-test/" in OS.get_user_data_dir().replace("\\","/"):
		quit(2)
		return
	change_scene_to_file("res://scenes/origin/origin.tscn")
	await scene_changed
	var g = current_scene
	g.set_physics_process(false)
	var dt := 1.0/60
	var f = g.rules
	var land = g.land
	wheel(g,MOUSE_BUTTON_MIDDLE)
	check(g.view.mode==1 and absf(g.camera.position.x-g.pos.x)<1,"居中")
	wheel(g,MOUSE_BUTTON_MIDDLE)
	check(g.view.mode==2 and not g.hero.visible and g.view.hand.visible,"第一人称")
	for n in range(1,6):
		g._switch_ranger(n)
		g._update_view(dt,Vector2.ZERO)
		check(g.camera.position.y>g.hero.position.y+100 and not g.hero.visible,"换人视线")
	wheel(g,MOUSE_BUTTON_WHEEL_DOWN)
	check(g.hero.visible and g.view.mode==1,"拉远")
	for i in 6:
		wheel(g,MOUSE_BUTTON_WHEEL_UP)
	check(g.view.mode==2,"滚轮进入")
	var z := 1000.0
	var p := Vector2(f.river(z),z)
	check(not f.walkable(p) and f.traversable(p),"深水通道")
	g.pos = p
	for i in 30:
		g._physics_process(dt)
	check(g.hero.swim>0.95 and g.camera.position.y>4,"游泳视线")
	Input.action_press("move_right")
	for i in 900:
		g._physics_process(dt)
		if f.bank(g.pos)>55:
			break
	Input.action_release("move_right")
	check(f.bank(g.pos)>50 and g.hero.swim<0.1,"上岸")
	for bridge_z in f.BRIDGES:
		var q := Vector2(f.river(bridge_z),bridge_z)
		check(g.travel.sample(land,q,false)=="" and land.level(q)==55,"桥面")
	for hz in [30,60,120]:
		var hp := 100.0
		for j in hz:
			hp -= g.travel.damage("lava",1.0/hz)
		check(absf(hp-82)<0.01,"熔岩伤害与帧率无关")
	var positions := {}
	for area in land.habitats.patches:
		positions[area.kind] = area.center
		check(g.travel.sample(land,area.center,false)==area.kind and g.travel.sample(land,area.center,true)=="","区域判定及离地保护")
	for k in g.travel.HINT:
		g.travel.kind = k
		g.travel.velocity = Vector2.ZERO
		for j in 30:
			g.travel.drive(Vector2.RIGHT*100,1,dt)
		var v: float = g.travel.velocity.x
		if k in ["swim","wade","snow","mud","grass","magnet"]:
			check(v>0 and v<99,"地表阻力 "+k)
		if k=="ice":
			check(g.travel.drive(Vector2.ZERO,1,dt).x>65,"冰面惯性")
		check(g.travel.drive(Vector2.RIGHT*100,0,dt)==Vector2.ZERO,"定身优先 "+k)
	check(positions.size()==8,"全地表覆盖")
	for patch in land.habitats.patches:
		if patch.kind!="lava":
			continue
		g.pos = patch.center
		f.life = 100
		g._physics_process(dt)
		check(f.life<100 and g.travel.kind=="lava","岩浆接触")
		var hp: float = f.life
		g.pos = f.START
		g._physics_process(dt)
		check(f.life>=hp,"离开立即停止扣血")
		break
	var data = root.get_node("DataManager")
	f.setup(data.elements,data.spirits,{},-1)
	var site = f.sites[0]
	if g.units.has(site.id):
		g.units[site.id].queue_free()
		g.units.erase(site.id)
	g.pos = site.at+Vector2.DOWN*390
	for i in 30:
		f.tick(dt,g.pos,true)
		g._update_view(dt,Vector2.ZERO)
	check(g.units.has(site.id) and g.beam.visible and g.view.hand.visible,"重新布置遭遇后补齐模型")
	check((g.core.transform*Vector3.DOWN).distance_to(g.view.socket.global_position)<0.1,"第一人称出光位置")
	check(g.camera.is_position_in_frustum(g.units[site.id].contact_point()),"第一人称锁定目标可见")
	g.map_open = true
	var previous: float = f.life
	g.pos = positions.lava
	g._physics_process(dt)
	check(f.life==previous,"查看地图时暂停伤害")
	g.feedback.beam_sound.stop()
	g.queue_free()
	for i in 8:
		await process_frame
	print("EXPLORATION ",passed," passed / ",failed," failed")
	quit(int(failed>0))
