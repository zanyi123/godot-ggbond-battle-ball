extends Node3D
## 地表取样使用实际渲染三角面，桥面与攀爬优先于水体和危险地表。
const F = preload("forms.gd")
const HINT := {"lava":"岩浆 · 持续灼伤", "fire":"火焰 · 持续灼伤", "ice":"冰面 · 提前减速", "snow":"积雪 · 缓行", "mud":"泥地 · 缓行", "grass":"草丛 · 叶片扰动", "magnet":"磁场 · 脉冲减速", "void":"裂隙 · 源能流失", "wade":"浅水 · 涉水", "swim":"深水 · 游泳"}
const DPS := {"lava":18.0,"fire":10.0,"void":12.0}
const RATE := {"mud":0.59,"snow":0.74,"wade":0.69,"swim":0.57,"grass":0.94}
var kind := ""
var velocity := Vector2.ZERO
var step := 0.0
var side := 1
var ripples := []
var index := 0
var pulse := 0.0

func _ready():
	for i in 16:
		var n := F.part(self,"ring",Vector3.ZERO,Vector3.ONE,Color("99efff80"))
		n.visible = false
		ripples.append(n)

func sample(land,p: Vector2,above: bool) -> String:
	if above or land.rules.bridge(p):
		return ""
	var depth: float = land.WATER_Y-land.floor_at(p)
	if depth>1.0 and absf(p.x)<6250:
		return "swim" if depth>78 else "wade"
	return land.surface(p)

func damage(contact: String,dt: float) -> float:
	return float(DPS.get(contact,0))*dt

func drive(input: Vector2, scale_factor: float, dt: float) -> Vector2:
	pulse += dt
	var rate: float = RATE.get(kind,1.0)
	if kind=="magnet":
		rate = .72+.23*cos(pulse*6)
	var drag := 3.1 if kind=="ice" else (7.0 if kind=="swim" else 27.0)
	velocity = velocity.lerp(input*rate,1-exp(-drag*dt))
	if scale_factor<=0 or velocity.length_squared()<.04:
		velocity = Vector2.ZERO
	return velocity*scale_factor

func update(g,dt: float,motion: Vector2,hp: float):
	kind = sample(g.land,g.pos,not g.traversal.action.is_empty() or not g.traversal.ledge.is_empty())
	var loss := damage(kind,dt)
	if loss>0:
		# 无战斗时原有回血不能抵消环境伤害。
		g.rules.life = maxf(0,minf(hp,g.rules.life)-loss)
		g.rules.impact = maxf(g.rules.impact,0.12+0.04*sin(pulse*8))
	if kind.is_empty() or motion.length()<8:
		step = 0
		return
	step -= motion.length()*dt
	if step>0:
		return
	step = 36 if kind=="swim" else 48
	side *= -1
	var foot: Vector2 = g.pos+motion.normalized().orthogonal()*side*9.0
	var at := Vector3(foot.x,g.land.level(foot)+2,foot.y)
	if kind in ["wade","swim"]:
		at.y = g.land.WATER_Y+1.8
		_mark("ring",at,Vector3(10,2,10),Color("b7f8ff99"),Vector3(62,1,62),.65)
		for j in [-1,1]:
			_mark("sphere",at,Vector3(2,4,2),Color("b7f8ffc0"),Vector3.ONE,.26,Vector3(10*j,10,6))
	elif kind in ["snow","mud"]:
		var n := _mark("sphere",at,Vector3(4,1,9),Color("839bc7ac" if kind=="snow" else "412617af"),Vector3(4,1,8),2.0)
		n.rotation.y = atan2(motion.x,motion.y)
	else:
		var tint := Color({"grass":"a5e855","ice":"cdffff","magnet":"ffd060","void":"cf97ff"}.get(kind,"ffa043"))
		var n := _mark("leaf",at,Vector3(2,6,1),tint,Vector3.ONE,.43,Vector3(side*16,24,7))
		n.rotation.z = side*.74

func _mark(shape: String, at: Vector3, initial: Vector3, color: Color, final: Vector3, duration: float, drift:=Vector3.ZERO) -> MeshInstance3D:
	var n: MeshInstance3D = ripples[index]
	index = (index+1)%ripples.size()
	if n.has_meta("fade"):
		var old: Tween = n.get_meta("fade")
		if old.is_valid():
			old.kill()
	n.mesh = F.mesh(shape)
	n.position = at
	n.rotation = Vector3.ZERO
	n.scale = initial
	n.material_override = F.paint(color,.35)
	n.transparency = 0
	n.visible = true
	var tween := create_tween().set_parallel()
	n.set_meta("fade",tween)
	tween.tween_property(n,"scale",final,duration)
	tween.tween_property(n,"position",at+drift,duration)
	tween.tween_property(n,"transparency",1.0,duration)
	tween.chain().tween_callback(n.hide)
	return n
