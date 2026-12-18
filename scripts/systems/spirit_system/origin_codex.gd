extends Control
## 元灵系统 • 野外源兽页。显示层只读共享物种定义和当前存档的捕捉记录。
const Catalog = preload("origin_catalog.gd")
const Collection = preload("origin_collection.gd")
const Beast = preload("res://scripts/systems/origin/beasts.gd")
const INK := Color("091321")
const PAPER := Color("f4f7fa")
const SUB := Color("a6b9cf")
const LINE := Color("293d53")
const GOLD := Color("ffcd72")
const CENTER := Vector2(644,438)
const PREVIEW := Rect2(337,136,614,604)

var species: Array[Dictionary] = []
var counts := {}
var rows: Array[Button] = []
var details := {}
var selected := 0
var completed := 0
var caught := 0
var total := 0
var accent := Color.WHITE
var view := SubViewport.new()
var camera := Camera3D.new()
var model: Node3D
var t := 0.0
var drag := false
var manual := false
var glow := GradientTexture2D.new()
var demo := Button.new()
var action := {}
var play_time := -1.0
var camera_height := 55.0

func _ready():
	name = "OriginCollection"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	species = Catalog.all()
	counts = Catalog.counts(Collection.load_records(get_node("/root/PlayerSaveManager")))
	var back := Button.new()
	back.name = "Return"
	back.text = "返回元灵系统    Esc"
	back.position = Vector2(1155,39)
	back.size = Vector2(234,53)
	back.add_theme_font_override("font",ThemeDB.fallback_font)
	back.add_theme_color_override("font_color",PAPER)
	back.add_theme_font_size_override("font_size",20)
	back.pressed.connect(_close)
	add_child(back)
	for i in species.size():
		var entry := species[i]
		caught += counts.get(entry.id,0)
		total += entry.total
		completed += int(counts.get(entry.id,0)>0)
		var row := Button.new()
		row.name = entry.id
		row.flat = true
		row.position = Vector2(50,175+102*i)
		row.size = Vector2(274,93)
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.pressed.connect(select_species.bind(i))
		row.mouse_entered.connect(queue_redraw)
		row.mouse_exited.connect(queue_redraw)
		for state in ["normal","pressed","hover","hover_pressed"]:
			row.add_theme_stylebox_override(state,StyleBoxEmpty.new())
		add_child(row)
		rows.append(row)
	_create_preview()
	_setup_details()
	demo.name = "Demo"
	demo.position = Vector2(526,726)
	demo.size = Vector2(236,54)
	demo.text = "演示技能动作"
	demo.add_theme_font_override("font",ThemeDB.fallback_font)
	demo.add_theme_font_size_override("font_size",21)
	demo.pressed.connect(_start_demo)
	add_child(demo)
	demo.disabled = species.is_empty()
	if not species.is_empty():
		select_species(0)

func _create_preview():
	glow.width = 512
	glow.height = 512
	glow.fill = GradientTexture2D.FILL_RADIAL
	glow.fill_from = Vector2(0.5,0.5)
	glow.fill_to = Vector2(0.5,0.0)
	glow.gradient = Gradient.new()
	glow.gradient.colors = PackedColorArray([Color.WHITE,Color(1,1,1,0)])
	var stage := SubViewportContainer.new()
	stage.position = PREVIEW.position
	stage.size = PREVIEW.size
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(stage)
	view.size = Vector2i(PREVIEW.size)
	view.transparent_bg = true
	view.world_3d = World3D.new()
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = Viewport.MSAA_4X
	stage.add_child(view)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.TRANSPARENT
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("dce9ff")
	environment.ambient_light_energy = 0.44
	view.world_3d.environment = environment
	camera.position = Vector3(0,125,270)
	camera.current = true
	view.add_child(camera)
	for item in [[Vector3(-46,-38,0),Color("fff3d6"),1.06],[Vector3(-20,142,0),Color("bbecff"),1.05]]:
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = item[0]
		sun.light_color = item[1]
		sun.light_energy = item[2]
		view.add_child(sun)

func _setup_details():
	# 详情保持为真实 Label，长句按中文边界换行。
	for field in [
		["name",154,50],["status",230,20],["behavior",401,20],
		["description",449,19],["skill",582,30],["effect",638,19]
	]:
		var label := Label.new()
		label.position = Vector2(986,field[1])
		label.size = Vector2(396,42)
		label.add_theme_font_override("font",ThemeDB.fallback_font)
		label.add_theme_font_size_override("font_size",field[2])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		details[field[0]] = label

func select_species(i: int):
	if species.is_empty():
		return
	selected = wrapi(i,0,species.size())
	var s := species[selected]
	accent = Color(s.color)
	var owned: int = counts.get(s.id,0)
	details.name.text = s.title
	details.status.text = "%s    %d / %d" % ["已捕捉" if owned else "未捕捉",owned,s.total]
	details.behavior.text = "主动攻击   ·   进入领地即警戒" if s.aggressive else "被动防御   ·   遭到攻击才还击"
	details.description.text = s.description
	details.skill.text = s.skill.name
	details.effect.text = s.skill.description
	for field in details:
		var color := PAPER
		if field in ["description","effect"]:
			color = SUB
		elif field in ["skill","behavior"] or (field=="status" and owned>0):
			color = accent
		details[field].add_theme_color_override("font_color",color)
	if is_instance_valid(model):
		model.free()
	model = Beast.new(s.key)
	view.add_child(model)
	camera_height = {"大地":39.0,"金刚":46.0,"梦幻":61.0}.get(s.key,55.0)
	camera.position.y = 125
	camera.look_at(Vector3.UP*camera_height)
	action = {"hp":s.hp,"max_hp":s.hp,"phase":"idle","progress":0.0}
	play_time = -1.0
	demo.text = "演示技能动作"
	demo.add_theme_color_override("font_color",accent)
	_reset_angle()
	queue_redraw()

func _reset_angle():
	camera.fov = 36.0
	model.rotation.y = -0.55
	manual = false
	t = 0.0

func _process(dt: float):
	if not is_visible_in_tree() or not is_instance_valid(model):
		return
	t += dt
	if not manual:
		model.rotation.y = -0.55+0.25*sin(t*0.7)
	if play_time>=0:
		_advance_demo(dt)
	model.act(dt,t,action,dt*300 if action.phase=="attack" else 0.0,null)

func _start_demo():
	if play_time<0:
		play_time = 0.0

func _advance_demo(dt: float):
	# 使用实战相同的时间参数与姿态函数，图鉴无目标，不进入伤害结算。
	play_time += dt
	var skill: Dictionary = species[selected].skill
	var u := play_time
	action.phase = "idle"
	action.progress = 0.0
	for phase in [["windup","蓄力",skill.windup],["attack","出招",skill.duration],["recover","恢复",skill.recovery]]:
		if u < phase[2]:
			action.phase = phase[0]
			action.progress = u/phase[2]
			demo.text = phase[1]
			break
		u -= phase[2]
	if action.phase=="idle":
		demo.text = "演示技能动作"
		play_time = -1.0
	var lift := 0.0
	if action.phase=="attack":
		lift = sin(action.progress*PI)*{"雷火":101,"梦幻":44}.get(model.kind,0)
	camera.position.y = 125+lift
	camera.look_at(Vector3.UP*(camera_height+lift))

func _gui_input(event):
	if species.is_empty():
		return
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_LEFT:
			drag = event.pressed and PREVIEW.has_point(event.position)
			if event.double_click and drag:
				_reset_angle()
		elif event.pressed and PREVIEW.has_point(event.position):
			if event.button_index==MOUSE_BUTTON_WHEEL_UP:
				camera.fov = maxf(30,camera.fov-2)
			elif event.button_index==MOUSE_BUTTON_WHEEL_DOWN:
				camera.fov = minf(48,camera.fov+2)
	elif event is InputEventMouseMotion and drag:
		manual = true
		model.rotation.y += event.relative.x*0.012

func _input(event):
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_ESCAPE:
			_close()
		KEY_UP, KEY_LEFT:
			select_species(selected-1)
		KEY_DOWN, KEY_RIGHT:
			select_species(selected+1)
		_:
			return
	get_viewport().set_input_as_handled()

func _close():
	hide()
	queue_free()

func _text(x: float,y: float,value: String,sz: int,color:=PAPER):
	draw_string(ThemeDB.fallback_font,Vector2(x,y),value,HORIZONTAL_ALIGNMENT_LEFT,-1,sz,color)

func _draw():
	draw_rect(Rect2(Vector2.ZERO,size),INK)
	if species.is_empty():
		_text(50,82,"暂无源兽数据",30)
		return
	var s := species[selected]
	draw_texture_rect(glow,Rect2(188,-140,930,1160),false,Color(accent,0.17))
	_draw_platform()
	_text(50,82,"源兽图鉴",38)
	_text(252,79,"已捕捉  %d / %d  种" % [completed,species.size()],20,SUB)
	_text(496,79,"捕捉记录    %02d  /  %02d" % [caught,total],20,GOLD)
	draw_line(Vector2(50,118),Vector2(1390,118),LINE,1)
	_text(50,158,"物种",18,SUB)
	_text(258,158,"捕捉",18,SUB)
	for i in species.size():
		_draw_row(i)
	_text(992,149,"源兽    /    %02d" % [selected+1],16,SUB)
	_text(1165,200,"%s   ·   %s   ·   %s" % [s.element,s.animal,s.rarity],21,accent)
	draw_line(Vector2(986,285),Vector2(1386,285),LINE,1)
	_text(986,325,"栖息地",18,SUB)
	_text(1216,325,"单点出现率",18,SUB)
	_text(986,370,s.zone,27)
	_text(1216,370,"%d%%" % roundi(s.chance*100),27)
	draw_line(Vector2(986,531),Vector2(1386,531),LINE,1)
	_text(986,568,"野外技能",18,SUB)
	for j in 3:
		var x := 986+j*138
		_text(x,739,["伤害","蓄力","冷却"][j],17,SUB)
		_text(x,776,[str(int(s.skill.damage)),str(s.skill.windup)+" 秒",str(s.skill.cooldown)+" 秒"][j],23)
	draw_line(Vector2(50,811),Vector2(1390,811),LINE,1)
	_text(50,858,"方向键切换物种      拖动旋转      滚轮缩放      双击复位",18,SUB)
	_text(886,858,"在栖息地附近探索，每 20 秒重试，最迟 60 秒现身",17,SUB)

func _draw_row(i: int):
	var info := species[i]
	var tint := Color(info.color)
	var rect := rows[i].get_rect()
	var y := rect.position.y
	var active := i==selected
	if active or rows[i].is_hovered():
		draw_rect(rect,Color(tint,0.14 if active else 0.08))
		draw_rect(Rect2(rect.position,Vector2(4,rect.size.y)),tint)
	else:
		draw_line(rect.end-Vector2(rect.size.x,0),rect.end,LINE,1)
	draw_circle(Vector2(96,y+46),24,Color(tint,0.13))
	_text(75,y+53,info.element,20,tint)
	_text(141,y+43,info.title,24,PAPER)
	var owned: int = counts.get(info.id,0)
	_text(141,y+71,"已捕捉" if owned else "未捕捉",16,tint if owned else SUB)
	_text(253,y+53,"%d / %d" % [owned,info.total],18,tint if owned else SUB)

func _draw_platform():
	# 底座为界面绘制，模型和灯光属于独立 3D 世界。
	for i in 12:
		var angle := i*TAU/12
		draw_arc(CENTER,251,angle+0.02,angle+0.49,32,Color(accent,0.14),1.4,true)
	for i in 96:
		var d := Vector2.from_angle(TAU*i/96)
		draw_line(CENTER+247*d,CENTER+(236 if i%4==0 else 243)*d,Color(accent,0.23),1,true)
	draw_texture_rect(glow,Rect2(405,568,478,135),false,Color(0,0,0,0.95))
	draw_set_transform(Vector2(CENTER.x,637),0,Vector2(1,0.21))
	for r in [174,201,218]:
		draw_arc(Vector2.ZERO,r,0,TAU,128,Color(accent,0.54 if r==201 else 0.24),2,true)
	draw_set_transform(Vector2.ZERO)
