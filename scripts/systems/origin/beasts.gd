extends Node3D
## 六种源兽使用分件式模型。头部朝本地 +Z，眼、耳、尾、背部特征独立。
const F = preload("forms.gd")
const MODEL_MAP := {
	"草木":["青藤","鹿","1e9582","a7ee61"],
	"大地":["厚土","龟","915137","ffad5c"],
	"冰雪":["冰棱","狐","4689dc","99faff"],
	"雷火":["火闪","狼","d63721","ffbf27"],
	"金刚":["铁金","犀","4a4260","ffb542"],
	"梦幻":["虚空","猫","482981","d783ff"]
}
var head: Node3D
var tail: Node3D
var aura: Node3D
var kind: String
var fur: Color
var light: Color
var body: Node3D
var legs := []
var eyes := []
var seed_time := 0.0
var ears: Array[Node3D] = []
var hips: Array[Vector3] = []
var thighs: Array[MeshInstance3D] = []
var shins: Array[MeshInstance3D] = []
var head_rest: Vector3
var height: float
var leg_width: float
var stride := 0.0
var pace := 0.0
var last_hp := -1.0
var flinch := 0.0
var last_phase := "idle"
var settling := 0.0

func _init(key: String):
	kind = key
	fur = Color(MODEL_MAP[key][2])
	light = Color(MODEL_MAP[key][3])
	body = F.pivot(self)
	var heavy := key in ["金刚","大地"]
	var y: int = {"草木":54,"大地":24,"冰雪":39,"雷火":45,"金刚":36,"梦幻":37}[kind]
	var fat: int = {"草木":20,"大地":34,"冰雪":22,"雷火":25,"金刚":34,"梦幻":20}[kind]
	F.part(body,"sphere",Vector3(0,y,0),Vector3(fat,24,38),fur)
	F.part(body,"sphere",Vector3(0,y-6,6),Vector3(fat-2,19,35),"fff3ce")
	head = F.pivot(body,Vector3(0,y+13,29))
	F.part(head,"sphere",Vector3.ZERO,Vector3(27,25,25),fur)
	F.part(head,"sphere",Vector3(0,-10,14),Vector3(22,13,15),"fff4d6")
	F.part(head,"sphere",Vector3(0,-6,28),Vector3(4.4,3.1,2.1),"29213b")
	F.part(head,"gem",Vector3(0,10,23),Vector3(5,8,3),light,Vector3(0,0,180),0.6)
	for s in [-1,1]:
		for z in [-18,19]:
			var leg := F.pivot(body,Vector3(s*(fat-6),y-6,z))
			legs.append(leg)
			var r := 10.0 if heavy else 5.6
			leg_width = r
			hips.append(leg.position)
			# 前膝和后肘的屈向相反，掌部自成枢轴以保持脚底平稳。
			F.part(body,"sphere",leg.position,Vector3(r*1.6,y*0.32,r*1.7),fur)
			thighs.append(F.part(body,"coat",Vector3.ZERO,Vector3.ONE,fur))
			shins.append(F.part(body,"coat",Vector3.ZERO,Vector3.ONE,fur))
			var ankle := Vector3.ZERO
			F.part(leg,"sphere",ankle+Vector3(0,0,2),Vector3(r*1.42,6.4,r*1.72),light.lerp(Color.WHITE,0.38))
			F.part(leg,"tube",ankle+Vector3.UP*7,Vector3(r*1.19,2.1,r*1.2),light)
			if kind!="草木":
				for toe in [-1,0,1]:
					F.part(leg,"sphere",ankle+Vector3(toe*r*0.62,-1,r*1.55),Vector3(r*.45,3.9,4.6),"fff6cf")
		var eye := F.pivot(head,Vector3(s*13,0,20))
		eye.rotation.y = s*0.44
		eyes.append(eye)
		F.part(eye,"sphere",Vector3.ZERO,Vector3(6,7.8,3.1),"151434")
		F.part(eye,"sphere",Vector3(0,-1,1),Vector3(5,6.5,2.6),light,Vector3.ZERO,0.2)
		F.part(eye,"sphere",Vector3(0,0,2),Vector3(3.8,5.2,2.1),"10223a")
		F.part(eye,"sphere",Vector3(-1,2.4,4),Vector3.ONE*1.9,"ffffff",Vector3.ZERO,0.7)
		F.part(head,"sphere",Vector3(s*18,-8,20),Vector3(4,1.6,2),"ffa382")
		F.part(head,"sphere",Vector3(s*12,9,19.7),Vector3(5,1.6,2.2),light,Vector3(0,26*s,15*s))
		if key != "大地":
			var ear := F.pivot(head,Vector3(s*17,13,0))
			ears.append(ear)
			ear.rotation.z = -s*(0.94 if key in ["草木","金刚"] else 0.42)
			var length := 10 if heavy else 18
			F.part(ear,"tip",Vector3(0,length-4,0),Vector3(11,length,8),fur)
			F.part(ear,"tip",Vector3(0,length-3,4),Vector3(7,length-4,4),light)
	tail = F.pivot(body,Vector3(0,y,-30))
	aura = F.pivot(self,Vector3(0,y+10,0))
	for i in 9:
		var a := i*TAU/9
		F.part(aura,"gem",Vector3(51*cos(a),sin(3*a)*29,51*sin(a)),Vector3(1.6,3,1.6),light,Vector3.ZERO,1.1)
	build_features()
	height = y
	head_rest = head.position
	animate(0.0,0.0)

func build_features():
	if kind == "草木":
		head.position.y += 7
		F.part(body,"sphere",Vector3(0,62,23),Vector3(16,22,15),fur)
		for s in [-1,1]:
			for i in 4:
				F.part(body,"sphere",Vector3(18*s,58+5*sin(i*3.8),-20+i*7),Vector3(2,3,3),"fff5ab")
			var base := Vector3(s*9,19,1)
			var fork := Vector3(s*15,36,-4)
			F.rod(head,base,fork,3.2,"895339")
			F.rod(head,fork,Vector3(s*13,48,-6),2.5,"f7c761","tip")
			F.rod(head,fork,Vector3(s*25,40,0),2.3,"f7c761","tip")
			for i in 3:
				F.part(head,"sphere",Vector3(s*(16+6*i),45-i*4,-3),Vector3(5,9,2.7),light if i!=1 else Color("4ec637"),Vector3(5,0,-s*(30+18*i)))
			for i in 5:
				F.part(body,"sphere",Vector3(s*15,63-i*2,19-i*4),Vector3(10,15,5),light if i%2==0 else Color("4cbe64"),Vector3(50,0,s*32))
		F.part(tail,"sphere",Vector3(0,8,-5),Vector3(11,17,10),light,Vector3(-35,0,0))

	elif kind == "大地":
		head.position = Vector3(0,28,42)
		head.scale = Vector3(0.84,0.82,0.85)
		F.part(body,"sphere",Vector3(0,38,-7),Vector3(45,34,44),"593636")
		F.part(body,"ring",Vector3(0,30,-7),Vector3(47,53,47),"f1aa5a")
		F.part(body,"ring",Vector3(0,36,-7),Vector3(47,25,47),"ffd68e")
		for s in [-1,1]:
			F.part(head,"stone",Vector3(s*15,15,-3),Vector3(12,10,11),"dc8751")
		for i in 8:
			var a := TAU*i/8
			var pt := Vector3(cos(a)*30,52,sin(a)*30-7)
			F.part(body,"stone",pt,Vector3(17,15,17),"a75b32",Vector3(0,a,0.3))
			F.part(body,"stone",pt+Vector3.UP*7,Vector3(14,12,13),"ce844a")
		F.part(body,"taper",Vector3(0,68,-7),Vector3(25,10,24),"d2874d")
		F.part(body,"ring",Vector3(0,79,-7),Vector3.ONE*14,light,Vector3.ZERO,0.6)
		F.part(tail,"tip",Vector3(0,-2,-12),Vector3(9,19,9),fur,Vector3(-95,0,0))
	elif kind == "金刚":
		head.scale = Vector3(1.18,1.12,1.09)
		F.part(head,"sphere",Vector3(0,-8,18),Vector3(21,14,15),"d9b482")
		for s in [-1,1]:
			F.part(head,"sphere",Vector3(7*s,-7,31),Vector3(3.4,2.7,1.8),"402e47")
		F.rod(head,Vector3(0,-3,26),Vector3(0,22,41),8,light,"gem",0.23)
		for i in 4:
			var plate := Vector3(0,54,10-i*11)
			F.part(body,"stone",plate,Vector3(40-i,29-i,18),"45384a")
			F.part(body,"stone",plate+Vector3.UP*3,Vector3(39-i,28-i,15),"bd7225")
			F.part(body,"gem",plate+Vector3.UP*29,Vector3(7,12,7),light,Vector3(-25,0,0),0.6)
		for s in [-1,1]:
			F.part(head,"box",Vector3(s*13,10,19),Vector3(11,2.5,3),light,Vector3(0,25*s,20*s))
			F.part(body,"gem",Vector3(s*33,50,12),Vector3(14,23,16),light,Vector3(-25,0,-s*24))
	elif kind == "冰雪":
		F.part(body,"sphere",Vector3(0,46,19),Vector3(29,24,20),"deffff")
		for sign_x in [-1,1]:
			F.part(head,"tip",Vector3(24*sign_x,-5,5),Vector3(11,18,11),"c6fcff",Vector3(-20,0,-sign_x*95))
		for i in range(-3,4):
			var a := i*0.41
			var vec := Vector3(sin(a),cos(a),-1.0)
			F.rod(tail,Vector3.ZERO,vec*(65-abs(i)*6),11,Color("8beafaed"),"gem",0.22)
			F.rod(body,Vector3(0,49,-4),Vector3(sin(a)*39,62+cos(a)*39,-12),9,Color("a1faffed"),"gem",0.28)
		for s in [-1,1]:
			F.part(head,"gem",Vector3(s*18,-15,7),Vector3(12,23,10),"f2ffff",Vector3(-30,0,-s*112))
	elif kind == "雷火":
		head.scale = Vector3(1.04,0.96,1.18)
		for s in [-1,1]:
			for i in 3:
				F.part(head,"tip",Vector3(s*22,8-i*6,-7),Vector3(7,20,7),"ff7830",Vector3(-63,0,-s*44))
		for i in 9:
			var a := TAU*i/9
			F.rod(body,Vector3(0,57,17),Vector3(sin(a)*35,59+cos(a)*33,-14),16,"fc6317","tip",0.35)
		for i in 3:
			var a := Vector3(0,14*i,-17*i)
			F.rod(tail,a,a+Vector3(0,26,-35),15-i*2,"ff5418","tip",0.65)
			F.rod(tail,a+Vector3(8,0,0),a+Vector3(8,25,-33),7,light,"tip",0.86)
		for s in [-1,1]:
			var a := Vector3(s*27,59,4)
			for off in [Vector3(12*s,14,-15),Vector3(-10*s,1,-5),Vector3(s*9,11,-22)]:
				F.rod(body,a,a+off,1.8,"ffec75","tube",1.8)
				a += off
	else:
		head.scale = Vector3(1.16,1.06,1.02)
		for i in 9:
			var a := i*0.48
			var pt := Vector3(0,21+sin(a-1.6)*24,-21-sin(a)*26)
			F.part(tail,"sphere",pt,Vector3.ONE*(7+i*0.49),fur.lerp(light,i/10.0))
		for i in 3:
			F.part(aura,"ring",Vector3.ZERO,Vector3(59,18,59),Color("bf83ff92"),Vector3(24+i*47,0,24),0.64)
		F.part(body,"sphere",Vector3(0,50,0),Vector3(35,33,44),Color("7c4ddc54"))
		for s in [-1,1]:
			for i in 3:
				F.rod(head,Vector3(s*16,-9,20),Vector3(s*35,-4-i*5,24),0.65,light)

func animate(t: float, alert: float):
	# 图鉴/导出只播放呼吸、张望及原地预备动作。
	_pose(t+seed_time,alert,0.0,0.0,null)

func contact_point() -> Vector3:
	return body.global_transform * Vector3(0,height+6,9)

func act(dt: float, t: float, site: Dictionary, distance: float, ground):
	var phase: String = site.phase
	var u := clampf(site.progress,0,1)
	var moving := distance>0.01 and (phase=="walk" or (phase=="attack" and kind=="金刚"))
	if moving:
		var step_length := 46.0 if kind=="大地" else 84.0
		if phase=="attack":
			step_length = 122.0
		stride += minf(0.85,TAU*distance/step_length)
	pace = move_toward(pace,1.0 if moving else 0.0,dt*8)
	if last_hp<0:
		last_hp = site.max_hp
	if site.hp<last_hp and flinch<=0:
		flinch = 0.23
	last_hp = site.hp
	flinch = maxf(0,flinch-dt)
	if phase in ["idle","walk"] and last_phase in ["windup","attack","recover"]:
		settling = 1.0
	last_phase = phase
	settling = maxf(0.0,settling-dt*2.8)
	var windup_weight := smoothstep(0,0.93,u) if phase=="windup" else 0.0
	var launch := u if phase=="attack" else 0.0
	var recover := 1.0-smoothstep(0.05,0.88,u) if phase=="recover" else 0.0
	if phase=="attack":
		# 火闪前段扑击、后段站稳吐火。图鉴与独立预览没有锁定路径时沿用整段扑击。
		if kind=="雷火" and site.has("lanes"):
			launch = clampf(u/site.lanes[0].t1,0.0,1.0)
		windup_weight = 1.0-smoothstep(0,0.31,launch)
		recover = smoothstep(0.76,1.0,launch)
	var prev := body.transform
	var old_head := head.transform
	var old_tail := tail.transform
	_pose(t+seed_time,windup_weight,launch,recover,ground)
	if settling>0:
		var weight := minf(0.93,settling*settling)
		body.transform = body.transform.interpolate_with(prev,weight)
		head.transform = head.transform.interpolate_with(old_head,weight)
		tail.transform = tail.transform.interpolate_with(old_tail,weight)

func _pose(time: float, windup_weight: float, launch: float, recover: float, ground):
	var spring := sin(launch*PI)
	var effort := maxf(windup_weight,maxf(spring,recover))
	var pain := sin(flinch*PI/0.23)
	var bounce := sin(stride*2)*pace
	var breath := sin(time*2.84)
	var lift := 0.0
	var tuck := 0.0
	var dip := 5*windup_weight+3*recover
	var pitch := windup_weight*0.09
	var nod := 0.0
	var trail := sin(time*3.86)*0.31
	var reach := 0.0
	var stretch := 1.0
	var retract := 0.0
	match kind:
		"草木":
			# 抬头聚力，再抬起前蹄向地面踏落。
			var graze := smoothstep(0.4,0.96,sin(time*1.44)) if last_phase=="idle" else 0.0
			nod = -0.49*windup_weight+0.45*recover+0.55*graze
			pitch = -0.52*spring+0.10*recover+0.23*graze
			lift = 9*spring
			trail += 0.43*sin(time*9)
		"大地":
			retract = maxf(windup_weight,maxf(spring,0.85*recover))
			lift = 20*spring
			tuck = retract
			dip = 4*retract
			pitch = 0.0
			trail *= 0.18
		"冰雪":
			var sniff := 0.38+0.084*sin(time*11) if last_phase=="walk" else 0.0
			nod = 0.38*windup_weight-0.46*spring+sniff
			dip += 6*windup_weight
			pitch = 0.21*windup_weight-0.20*spring
			trail += 0.57*sin(time*6)*effort
			stretch = 1+0.36*effort+0.05*breath
		"雷火":
			dip += 6*windup_weight
			lift = 103*spring
			# 前半程昂首，后半程前爪下探准备着地。
			pitch = -0.44*sin(launch*TAU)+0.16*windup_weight
			reach = spring
			nod = 0.24*windup_weight-0.18*spring
			stretch = 1+0.32*spring
		"金刚":
			nod = 0.40*windup_weight+0.34*spring-0.4*recover
			pitch = 0.19*windup_weight+0.13*spring
			trail *= 0.42
		"梦幻":
			# 蜷身、隐没，闪至落点后扑下。
			lift = 14+7*sin(time*2.2)+46*spring
			tuck = 0.58*windup_weight+0.86*spring
			pitch = -0.25*windup_weight+0.44*spring
			nod = -0.22*windup_weight
			trail += 0.54*sin(time*2.5)
			body.scale = Vector3.ONE*(1-0.93*pow(spring,5))
	body.position = Vector3(0,lift-dip+breath*0.68+bounce*1.53,-4*pain-6*windup_weight)
	body.rotation = Vector3(pitch-0.08*pain,0.031*pace*cos(stride),0.045*pace*sin(stride))
	head.position = head_rest+Vector3(0,1.6*breath-3*recover,-38*retract-3*pain)
	head.rotation.x = nod-0.05+sin(time*2.1)*0.063-0.18*pain+0.14*settling
	head.rotation.y = (1-effort)*(0.22*sin(time*1.4)+0.06*cos(time*0.8))
	head.rotation.z = 0.074*sin(time*1.8)+0.17*pain
	for i in ears.size():
		ears[i].rotation.x = -0.66*windup_weight+0.15*maxf(0,sin(time*6.8+i))**4
	var flick := 0.66*windup_weight if kind=="冰雪" else -0.32*windup_weight
	tail.rotation = Vector3(0.14*breath+flick,trail,0.08*pace*cos(stride))
	tail.scale = Vector3.ONE*stretch
	aura.position.y = body.position.y+height+10
	aura.rotation.y = time*0.58+launch*TAU
	aura.scale = Vector3.ONE*(1+effort*0.36+0.19*pain)
	for eye in eyes:
		eye.scale.y = 0.12 if fmod(time,3.6)<0.12 or pain>0.90 else 1.0-0.28*windup_weight
	for i in legs.size():
		var front := i%2==1
		var side := -1.0 if i<2 else 1.0
		var cycle := stride+(PI if i in [1,2] else 0.0)
		if kind=="大地" and front:
			cycle += 1.24
		var pad := Vector3(hips[i].x+side*3,5,hips[i].z+1)
		pad.z += sin(cycle)*pace*(7 if kind=="大地" else 14)
		pad.z += reach*(22 if front else -20)
		pad.y += maxf(0,cos(cycle))*pace*height*0.23
		if kind=="金刚" and i==3:
			pad.y += 11*windup_weight*maxf(0,sin(time*16))
		if kind=="草木" and front:
			pad.y += 24*spring
		if ground!=null and lift<10:
			var point := transform*pad
			pad.y += clampf(ground.level(Vector2(point.x,point.z))-position.y,-6,6)
		if kind!="梦幻":
			var planted := body.transform.affine_inverse()*pad
			pad = planted.lerp(pad,smoothstep(0,10,lift))
		pad = pad.lerp(hips[i]+Vector3(0,-2,0),tuck)
		var leg: Node3D = legs[i]
		leg.position = pad
		leg.rotation.x = -body.rotation.x*0.85+0.12*pace*cos(cycle)
		var knee := hips[i].lerp(pad,0.51)
		knee.z += (1 if front else -1)*(4+4*pace*maxf(0,cos(cycle)))
		F.span(thighs[i],knee,hips[i],leg_width*1.03)
		F.span(shins[i],pad,knee,leg_width*0.90)
