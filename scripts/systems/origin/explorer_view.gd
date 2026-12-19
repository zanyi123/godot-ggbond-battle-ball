extends RefCounted
## 使用同一台相机，右拖转向和自动锁敌共用原来的 yaw。
const F = preload("forms.gd")
const LABELS := ["偏肩", "居中", "第一人称"]
const EYES := [136.0,149.0,130.0,128.0,112.0]
var mode := 0
var previous := 0
var blend := 0.0
var shoulder := 1.0
var distance := 385.0
var hand: Node3D
var socket: Node3D
var wearer := 0
var pitch := 0.0
var raise := 0.0

func select(index: int):
	if index==2 and mode!=2:
		previous = mode
	mode = index

func wheel(g, button: int):
	match button:
		MOUSE_BUTTON_MIDDLE:
			select((mode+1)%3)
		MOUSE_BUTTON_WHEEL_UP:
			if mode!=2:
				if g.zoom<=260:
					select(2)
				else:
					g.zoom = maxf(260,g.zoom-44)
		MOUSE_BUTTON_WHEEL_DOWN:
			if mode==2:
				select(previous)
				g.zoom = 260.0
			else:
				g.zoom = minf(750,g.zoom+44)

# 近景单独绘制左腕，避免相机切入第三人称模型的头发和衣领。
func _wrist(g):
	if hand:
		hand.visible = false
		hand.queue_free()
	wearer = g.hero.number
	hand = F.pivot(g.camera)
	var accent := Color(g.hero.COLORS[wearer-1])
	var dark := Color("1c2b43")
	F.rod(hand,Vector3(-12,-15,23),Vector3.ZERO,5.2,dark,"taper")
	F.part(hand,"sphere",Vector3(1,1,-5),Vector3(4,2.5,5),dark,Vector3(18,0,0))
	for i in 4:
		F.part(hand,"sphere",Vector3(-1.7+1.7*i,2,-9),Vector3(.85,1.25,2.7-absf(i-1.5)*.45),dark,Vector3(15,0,0))
	F.part(hand,"sphere",Vector3(4.4,1,-4),Vector3(1.4,1.55,3.3),dark,Vector3(0,-27,0))
	var wrist := F.pivot(hand)
	wrist.quaternion = Quaternion(Vector3.UP,Vector3(-12,-15,23).normalized())
	if wearer!=3:
		F.part(wrist,"tube",Vector3.ZERO,Vector3(4.6,3.1,4.6),"344360")
		for sign_y in [-1,1]:
			F.part(wrist,"tube",Vector3.UP*sign_y*2.8,Vector3(4.8,.36,4.8),"e5b969")
	for i in 6:
		var a := TAU*i/6
		F.part(wrist,"gem" if wearer==3 else "box",Vector3(cos(a),0,-sin(a))*4.65,Vector3(.4,2.05,.72),accent,Vector3(0,i*60,0),1.5)
	socket = F.pivot(hand,Vector3(2,4,-2))
	F.part(socket,"sphere",Vector3.ZERO,Vector3.ONE*1.35,accent,Vector3.ZERO,2.0)

func update(g, dt: float, crossing: bool):
	var camera: Camera3D = g.camera
	var hero = g.hero
	if wearer!=hero.number:
		_wrist(g)
	var k := 1.0-exp(-14.0*dt)
	blend = lerpf(blend,1.0 if mode==2 else 0.0,k)
	shoulder = lerpf(shoulder,1.0 if mode==0 else 0.0,k)
	distance = lerpf(distance,g.zoom,k)
	var eye_y := lerpf(EYES[wearer-1],float(hero.HEIGHTS[wearer-1])*.825,hero.swim)
	var eye: Vector3 = hero.position+Vector3.UP*eye_y
	var lock: float = g.pitch
	if g.rules.firing and not g.rules.target.is_empty():
		var p: Vector2 = g.rules.target.pos
		lock = atan2(eye.y-g.land.level(p)-48,maxf(1,g.pos.distance_to(p)))
	pitch = lerpf(pitch,lock,k) if dt>0 else lock
	var angle := lerpf(maxf(.05,g.pitch),pitch,blend)
	var focus: Vector3 = hero.position+Vector3.UP*lerpf(106,eye_y,blend)
	var basis := Basis(Vector3.UP,g.yaw)*Basis(Vector3.RIGHT,-angle)
	var offset: float = g.SHOULDER*clampf(distance/435,.6,1)*shoulder*(1-blend)
	var arm := basis.x*offset+basis.z*distance*(1-blend)
	for j in range(2,21):
		var probe := focus+arm*(j/20.0)
		var p := Vector2(probe.x,probe.z)
		if probe.y<g.land.level(p)+12 or (not crossing and g.traversal.ledge.is_empty() and not g.rules.traversable(p)):
			arm *= (j-1)/20.0
			break
	camera.position = focus+arm
	var floor_y: float = g.land.level(Vector2(camera.position.x,camera.position.z))
	camera.position.y = maxf(camera.position.y,maxf(4,floor_y)+lerpf(42,8,blend))
	camera.basis = basis
	camera.fov = lerpf(62,72,blend)
	camera.near = lerpf(3,0.65,blend)
	hero.visible = arm.length()>55 and blend<.8
	hand.visible = blend>.78 and not crossing and g.rules.life>0
	raise = lerpf(raise,float(g.rules.firing),k)
	hand.position = Vector3(-17+raise*6,-22+raise*12+sin(hero.phase)*hero.speed*.52,-28-raise*5)
	hand.rotation.z = -.2+raise*.21

func emitter(hero) -> Vector3:
	return socket.global_position if hand.visible else hero.emitter()
