extends Control
## 探索球员只随存档选择，不改比赛阵容。
const Ranger = preload("ranger.gd")
const ELEMENTS := ["神力","艮土","雷火","玄冰","巨木"]
const INK := Color("0a1829")
var viewport := SubViewport.new()
var selection := 1
var preview: Ranger
var current := 1
var confirm: Button
var choices := []
var rotating := false
var heading := PI-0.24
var zoomed := false
var camera := Camera3D.new()
signal decided(value: int)

func _ready():
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color("081526ed")
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var panel := Control.new()
	panel.position = (size-Vector2(1440,900))*0.5
	panel.size = Vector2(1440,900)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(panel)
	var box := SubViewportContainer.new()
	box.position = Vector2(636,52)
	box.size = Vector2(700,780)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(box)
	viewport.size = Vector2i(700,780)
	viewport.world_3d = World3D.new()
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	box.add_child(viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dddff9")
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 3.5
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.14
	camera.environment = env
	camera.fov = 31
	camera.near = 1
	viewport.add_child(camera)
	for a in [-32,144]:
		var sun := DirectionalLight3D.new()
		viewport.add_child(sun)
		sun.rotation_degrees = Vector3(-31,a,0)
		sun.light_energy = 1.12 if a<0 else 1.9
		sun.light_color = Color("fff5e4") if a<0 else Color("9edaff")
	_label(panel,Vector2(128,76),"源 地    /    探 索 球 员",38,Color.WHITE)
	_label(panel,Vector2(130,150),"选择本次出发的队员   ·   不影响比赛阵容",19,Color("bed1e0"))
	for i in 5:
		var text := "    0%d       %s       /       %s" % [i+1,Ranger.NAMES[i],ELEMENTS[i]]
		var btn := _button(panel,Vector2(130,221+90*i),text)
		btn.pressed.connect(_choose.bind(i+1))
		choices.append(btn)
	confirm = _button(panel,Vector2(130,702),"")
	confirm.alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm.pressed.connect(_accept)
	var back := _button(panel,Vector2(1160,38),"  Esc   返回")
	back.size = Vector2(169,55)
	back.pressed.connect(_cancel)
	_label(panel,Vector2(128,821),"1 – 5  选人     Enter  确认     Esc  取消",18,Color("c6dbe4"))
	_label(panel,Vector2(790,821),"拖动旋转    /    滚轮查看细节",18,Color("c6dbe4"))
	hide()

func _label(parent: Control, p: Vector2, text: String, sz: int, color: Color):
	var node := Label.new()
	node.position = p
	node.text = text
	node.add_theme_font_size_override("font_size",sz)
	node.add_theme_color_override("font_color",color)
	parent.add_child(node)

func _button(parent: Control, p: Vector2, text: String) -> Button:
	var b := Button.new()
	b.position = p
	b.size = Vector2(469,72)
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size",23)
	parent.add_child(b)
	_style(b,Color("1e3449"),Color.WHITE)
	return b

func _style(btn: Button, bg: Color, ink: Color):
	for state in ["normal","hover","pressed"]:
		var s := StyleBoxFlat.new()
		s.bg_color = bg if state=="normal" else bg.lightened(0.16)
		s.skew = Vector2(-0.11,0)
		btn.add_theme_stylebox_override(state,s)
	for k in ["font_color","font_hover_color","font_pressed_color"]:
		btn.add_theme_color_override(k,ink)

func open(index: int):
	current = index
	zoomed = false
	show()
	_choose(index)

func _choose(index: int):
	selection = index
	var tint := Color(Ranger.COLORS[index-1])
	for i in 5:
		_style(choices[i],Color(Ranger.COLORS[i]) if index==i+1 else Color("1b3045"),INK if index==i+1 else Color.WHITE)
	_style(confirm,tint,INK)
	confirm.text = "使用 "+Ranger.NAMES[index-1]+" 出发    →"
	if is_instance_valid(preview):
		preview.queue_free()
	preview = Ranger.new(index)
	viewport.add_child(preview)
	heading = PI-0.24

func _process(dt):
	if visible and is_instance_valid(preview):
		preview.pose(dt,0,false,Color.WHITE)
		preview.rotation.y = heading
		var h: float = Ranger.HEIGHTS[selection-1]
		camera.position = Vector3(0,h*(0.78 if zoomed else 0.5),h*(0.91 if zoomed else 2.05))

func _accept():
	_close(selection)

func _cancel():
	_close(current)

func _close(i: int):
	hide()
	rotating = false
	preview.queue_free()
	preview = null
	decided.emit(i)

func _input(event):
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode>=KEY_1 and event.keycode<=KEY_5:
			_choose(event.keycode-KEY_1+1)
		elif event.keycode==KEY_ENTER:
			_accept()
		elif event.keycode in [KEY_ESCAPE,KEY_V]:
			_cancel()
		get_viewport().set_input_as_handled()
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_LEFT:
			rotating = event.pressed and event.position.x>size.x*0.45
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			zoomed = event.button_index==MOUSE_BUTTON_WHEEL_UP
	if event is InputEventMouseMotion and rotating:
		heading += event.relative.x*0.012
