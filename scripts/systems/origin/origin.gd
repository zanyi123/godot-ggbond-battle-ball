extends Node3D
const Field = preload("range.gd")
const Landscape = preload("landscape.gd")
const Ranger = preload("ranger.gd")
const Beast = preload("beasts.gd")
const F = preload("forms.gd")
var rules := Field.new()
var land := Landscape.new()
const Collection = preload("res://scripts/systems/spirit_system/origin_collection.gd")
var hero: Ranger
var traversal := preload("traversal.gd").new()
var roster := preload("ranger_select.gd").new()
var wild := preload("wild_visual.gd").new()
var encounter_seed := 0
var interact := false
var ignore_mouse := false
var camera := Camera3D.new()
var view := preload("explorer_view.gd").new()
var travel := preload("terrain_contact.gd").new()
var units := {}
var pos := Field.START
var yaw := 0.0
var pitch := 0.28
var zoom := 385.0
var beam: MeshInstance3D
var core: MeshInstance3D
var message := ""
var delay := 0.0
var retreat := 0.0
var map_open := false
var leaving := false
var hud := preload("hud.gd").new()
var waypoint := {}
var boundary := MeshInstance3D.new()
var marked := ""
var flash: MeshInstance3D
const SHOULDER := -110.0
var feedback := preload("feedback.gd").new()

func _ready():
	rules.setup(DataManager.elements,DataManager.spirits,Collection.load_records(PlayerSaveManager),encounter_seed)
	# JSON 旧档可能存为数字或数字字符串。异常值仅在本次进入时回退，不改写存档。
	var saved: Variant = PlayerSaveManager.save_data.get("origin_ranger",1)
	var index := 1
	if saved is int or saved is float or (saved is String and saved.is_valid_int()):
		index = int(saved)
	hero = Ranger.new(index)
	add_child(land)
	land.build(rules)
	add_child(traversal)
	traversal.build(land,rules)
	traversal.floor_y = land.level(pos)
	add_child(wild)
	add_child(hero)
	add_child(camera)
	add_child(travel)
	camera.current = true
	camera.fov = 62
	camera.near = 3.0
	camera.far = 24000
	for site in rules.sites:
		if not rules.records.has(site.id):
			_ensure_unit(site)
	beam = F.part(self,"tube",Vector3.ZERO,Vector3.ONE,Color(0.11,0.96,1,0.47),Vector3.ZERO,1.4)
	core = F.part(self,"tube",Vector3.ZERO,Vector3.ONE,"deffff",Vector3.ZERO,2.1)
	add_child(feedback)
	add_child(boundary)
	flash = F.part(self,"sphere",Vector3.ZERO,Vector3.ONE,"bdffff",Vector3.ZERO,1.5)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(hud)
	hud.bind(self)
	layer.add_child(roster)
	roster.decided.connect(_switch_ranger)
	rules.captured.connect(_caught)
	rules.struck.connect(func():
		hero.recoil = 1.0
		feedback.impact.play()
	)
	_update_view(0,Vector2.ZERO)

# 档案重载或重新布置遭遇后，按规则层个体 ID 补齐当前可见模型。
func _ensure_unit(site: Dictionary):
	if is_instance_valid(units.get(site.id)):
		return
	var unit := Beast.new(site.key)
	add_child(unit)
	units[site.id] = unit
	unit.seed_time = units.size()*0.83

func _switch_ranger(index: int):
	ignore_mouse = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	if index==hero.number:
		return
	var previous := hero
	hero = Ranger.new(index)
	add_child(hero)
	hero.transform = previous.transform
	previous.queue_free()
	PlayerSaveManager.save_data["origin_ranger"] = index
	PlayerSaveManager.save_slot()
	message = Ranger.NAMES[index-1]+" 已出发"
	delay = 1.6
	_update_view(0,Vector2.ZERO)

func _unhandled_input(event):
	if roster.visible:
		return
	if map_open and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		ignore_mouse = true
		waypoint = hud.site_at(event.position)
		map_open = waypoint.is_empty()
		feedback.beam_sound.stream_paused = map_open
		return
	if not map_open and rules.life>0:
		if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			yaw -= event.relative.x*0.005
			pitch = clampf(pitch+event.relative.y*0.003,-1.12 if view.mode==2 else 0.05,1.15)
		if event is InputEventMouseButton and event.pressed:
			view.wheel(self,event.button_index)
			if view.mode!=2:
				pitch = maxf(.05,pitch)
	if event is InputEventKey and event.pressed and not event.echo:
		if rules.life <= 0:
			return
		if event.keycode==KEY_V and not map_open:
			if rules.target.is_empty() and traversal.action.is_empty():
				interact = false
				roster.open(hero.number)
			else:
				message = "脱战或落地后可切换球员"
				delay = 1.6
		if event.keycode==KEY_E and not map_open:
			interact = true
		if event.keycode == KEY_M:
			interact = false
			map_open = not map_open
			feedback.beam_sound.stream_paused = map_open
		if event.keycode == KEY_ESCAPE:
			if map_open:
				map_open = false
				feedback.beam_sound.stream_paused = false
			else:
				back()

func back():
	if not leaving:
		leaving = true
		if GameManager.last_menu_mode.is_empty():
			GameManager.last_menu_mode = "player"
		get_tree().change_scene_to_file("res://scenes/main/main_menu.tscn")

func _caught(site: Dictionary):
	Collection.store_records(PlayerSaveManager,rules.records)
	if waypoint == site:
		waypoint = {}
	var pet: Node3D = units[site.id]
	feedback.burst(pet.position+Vector3.UP*50,site.color)
	units.erase(site.id)
	var tween := create_tween().set_parallel()
	tween.tween_property(pet,"position",view.emitter(hero),0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(pet,"scale",Vector3.ONE*0.03,0.55)
	tween.chain().tween_callback(pet.queue_free)
	message = "已捕捉  ·  "+site.title
	delay = 3.3

func _physics_process(dt: float):
	if leaving or map_open or roster.visible:
		return
	if rules.life<=0:
		beam.visible = false
		core.visible = false
		flash.visible = false
		feedback.beam_sound.stop()
		hero.fall = retreat
		hero.pose(dt,0,false,Color.WHITE)
		retreat += dt
		if retreat>1.6:
			back()
		return
	delay = maxf(0,delay-dt)
	yaw += (float(Input.is_key_pressed(KEY_LEFT))-float(Input.is_key_pressed(KEY_RIGHT)))*dt*2.15
	var mv := Input.get_vector("move_left","move_right","move_up","move_down").rotated(-yaw)
	if interact:
		var facing := mv.normalized() if mv.length()>0.1 else Vector2.UP.rotated(-hero.rotation.y)
		traversal.begin(pos,facing)
		interact = false
	var speed := 520 if Input.is_key_pressed(KEY_SHIFT) else 158
	var on_ground := traversal.action.is_empty() and traversal.ledge.is_empty()
	travel.kind = travel.sample(land,pos,not on_ground)
	var velocity := travel.drive(mv*speed,rules.move_scale,dt)
	if on_ground:
		velocity += rules.pull_velocity(pos)
	elif not traversal.action.is_empty():
		travel.velocity = Vector2.ZERO
	var next := traversal.advance(pos,velocity*dt,dt)
	var motion := (next-pos)/dt
	pos = next
	var was_active := not rules.target.is_empty()
	var click := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	ignore_mouse = ignore_mouse and click
	var shoot := (click and not ignore_mouse) or Input.is_key_pressed(KEY_SPACE)
	var before := rules.life
	rules.tick(dt,pos,shoot and traversal.action.is_empty())
	travel.update(self,dt,motion,before)
	if traversal.action.is_empty():
		traversal.near(pos)
	if was_active and rules.target.is_empty() and delay==0:
		message = "已离开领地  ·  战斗结束"
		delay = 2
	_update_view(dt,motion)

func _update_view(dt: float, motion: Vector2):
	land.cull(pos)
	var crossing := not traversal.action.is_empty()
	var y := traversal.floor_y if crossing or not traversal.ledge.is_empty() else land.level(pos)
	var depth := land.WATER_Y-y
	hero.swim = smoothstep(55,96,depth) if not crossing and traversal.ledge.is_empty() else 0.0
	if hero.swim>0:
		y = lerpf(y,land.WATER_Y-0.70*hero.HEIGHTS[hero.number-1],hero.swim)
	hero.position = Vector3(pos.x,y,pos.y)
	hero.action = traversal.action
	hero.travel = traversal.progress
	var target := rules.target
	var aim := traversal.face if crossing else motion
	if rules.firing:
		aim = target.pos-pos
		hero.tilt = clampf(atan2(land.level(target.pos)+48-y-104,aim.length()),-0.69,0.54)
	if aim.length()>0.1:
		hero.rotation.y = lerp_angle(hero.rotation.y,atan2(-aim.x,-aim.y),minf(1,dt*18))
	if traversal.action=="climb":
		var ledge = traversal.ledge
		var lip: Vector2 = ledge.at-traversal.face*130
		hero.grip = hero.to_local(Vector3(lip.x,ledge.top,lip.y))
	hero.relative_yaw = angle_difference(hero.rotation.y,atan2(-motion.x,-motion.y)) if motion.length()>1 else 0.0
	hero.slope = Vector2.ZERO
	if not crossing and traversal.ledge.is_empty() and not rules.bridge(pos) and hero.swim<1:
		var right := Vector2.RIGHT.rotated(-hero.rotation.y)*16.0
		var rear := Vector2.DOWN.rotated(-hero.rotation.y)*16.0
		hero.slope = Vector2(land.floor_at(pos+right)-land.floor_at(pos-right),land.floor_at(pos+rear)-land.floor_at(pos-rear)).limit_length(18.0)/32.0
	hero.pose(dt,0.0 if crossing else motion.length()/520.0,rules.firing,target.get("color",Color("ffbc47")))
	if not target.is_empty() and rules.firing:
		var toward: Vector2 = target.pos-pos
		yaw = lerp_angle(yaw,atan2(-toward.x,-toward.y),minf(1,dt*6))
	view.update(self,dt,crossing)
	flash.visible = rules.firing
	boundary.visible = not target.is_empty()
	if boundary.visible and marked != target.id:
		marked = target.id
		_draw_edge(target)
	beam.visible = rules.firing
	core.visible = rules.firing
	for site in rules.sites:
		if site.present and not rules.records.has(site.id):
			_ensure_unit(site)
	wild.tick(dt,rules,land,pos,units)
	var source := Vector3.ZERO
	if not target.is_empty():
		var pet: Beast = units[target.id]
		source = pet.position
		if beam.visible:
			var dest := pet.contact_point()
			flash.position = dest
			flash.scale = Vector3.ONE*(12+4*sin(rules.elapsed*39))
			F.span(beam,view.emitter(hero),dest,5+sin(rules.elapsed*37))
			F.span(core,view.emitter(hero),dest,1.7)
	feedback.tick(dt,rules.firing,rules.charge,source,view.emitter(hero))

func _draw_edge(site: Dictionary):
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 128:
		for pair in [Vector2(0,0),Vector2(0,1),Vector2(1,1),Vector2(0,0),Vector2(1,1),Vector2(1,0)]:
			var p: Vector2 = site.at+Vector2.from_angle(TAU*(i+pair.x)/128)*(Field.TERRITORY-12*pair.y)
			st.add_vertex(Vector3(p.x,maxf(10,land.level(p)+8),p.y))
	boundary.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = site.color
	boundary.material_override = mat
