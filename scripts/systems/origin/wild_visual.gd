extends Node3D
## 用野外判定的锁定轨迹绘制预警。离线演示也走相同的轨迹生成器。
const Rules = preload("range.gd")
var lanes: Array[Dictionary] = []
const F = preload("forms.gd")
const Beast = preload("beasts.gd")
var warning := MeshInstance3D.new()
var effects := Node3D.new()
var marker_mat := StandardMaterial3D.new()
var pieces: Array[MeshInstance3D] = []
var used := 0
var marker_id := ""
var marker_end := Vector2.INF
var marker_start := Vector2.INF
var marker_radius := 0.0

func _init():
	add_child(warning)
	add_child(effects)
	marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_mat.vertex_color_use_as_albedo = true
	marker_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	marker_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	warning.material_override = marker_mat
	warning.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	warning.visible = false

func tick(dt: float, field, land, player: Vector2, units: Dictionary):
	used = 0
	warning.visible = false
	for site in field.sites:
		var pet: Beast = units.get(site.id)
		if pet==null:
			continue
		pet.visible = site.present and player.distance_squared_to(site.pos)<4200.0*4200.0
		if not pet.visible:
			continue
		var p: Vector2 = site.pos
		var delta := p.distance_to(Vector2(pet.position.x,pet.position.z))
		pet.position = Vector3(p.x,land.level(p),p.y)
		pet.rotation.y = lerp_angle(pet.rotation.y,site.facing,clampf(dt*13,0,1)) if delta<65 else site.facing
		pet.act(dt,field.elapsed,site,delta if delta<65 else 0.0,land)
		if site==field.target and site.phase in ["windup","attack","recover"]:
			_draw_skill(site,pet,land,field.elapsed)
	for i in range(used,pieces.size()):
		pieces[i].visible = false

func at(land, p: Vector2, dy:=0.0) -> Vector3:
	return Vector3(p.x,maxf(4.0,land.level(p))+dy,p.y)

func _circle_mesh(s: Dictionary, land):
	lanes = s.lanes if s.has("lanes") else Rules.attack_lanes(s)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for lane in lanes:
		var wave: bool = lane.kind=="wave"
		var radius: float = lane.radius
		if wave:
			radius += lane.a.distance_to(lane.b)
		_band(st,land,lane.a,lane.a if wave else lane.b,radius,s.color)
	warning.mesh = st.commit()

func _band(st: SurfaceTool,land,start: Vector2,end: Vector2,r: float,color: Color):
	var stroke := clampf(r*0.071,5,12)
	var long_path := start!=end
	var forward := end-start
	var angle := forward.angle()-PI*0.5
	var centers: Array[Vector2] = []
	var normals: Array[Vector2] = []
	# 冲撞的判定为沿线扫过的圆盘并集，画近、远两半圆及两条直边。
	for cap in 2:
		var c := start if cap==1 else end
		for i in 33:
			centers.append(c)
			normals.append(Vector2.from_angle(angle+PI*cap+PI*i/32.0))
		if long_path:
			for k in range(1,17):
				centers.append(c.lerp(start if cap==0 else end,k/17.0))
				normals.append(normals.back())
	var bands := [0.0,r*0.5,r-stroke*1.36,r-stroke,r-stroke*0.36,r]
	# 同一采样点由邻接三角形复用，警告出现的首帧只取地形高度一次。
	var points := PackedVector3Array()
	for i in centers.size():
		for radius in bands:
			var p: Vector2 = centers[i]+normals[i]*radius
			points.append(at(land,p,4.0))
	for i in centers.size():
		if not long_path and i%33==32:
			continue
		for j in range(1,bands.size()):
			var tint := color
			match j:
				1: tint = Color("e1382826")
				2: tint = Color("ef3d333c")
				3: tint = Color("8b2125e0")
				4: tint = Color("ff714b") if i%8<6 else Color("fff5b4")
				5: tint = Color("fff1b8")
			for n in [0,1,2,2,1,3]:
				var idx: int = (i+(n&1))%centers.size()
				st.set_color(tint)
				st.add_vertex(points[idx*bands.size()+j-1+(n>>1)])

func _piece(shape: String, c: Color, glow:=0.0) -> MeshInstance3D:
	if used==pieces.size():
		var n := MeshInstance3D.new()
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		effects.add_child(n)
		pieces.append(n)
	var obj := pieces[used]
	used += 1
	obj.visible = true
	obj.mesh = F.mesh(shape)
	obj.material_override = F.paint(c,glow)
	return obj

func segment(a: Vector3, b: Vector3, r: float, c: Color, shape:="tube", glow:=0.32):
	if a.distance_squared_to(b)<0.01 or r<0.09:
		return
	F.span(_piece(shape,c,glow),a,b,r)

func halo(p: Vector3, r: float, c: Color, tilting:=0.0):
	if r<0.5:
		return
	var n := _piece("ring",c,0.51)
	n.transform = Transform3D(Basis(Vector3.RIGHT,tilting).scaled_local(Vector3(r,7,r)),p)

func _draw_skill(s: Dictionary, pet: Beast, land, time: float):
	var u: float = clampf(s.progress,0,1)
	var c: Color = s.color
	var r: float = s.skill.radius
	var a := pet.contact_point()
	var b := at(land,s.aim,8.0)
	if s.phase!="recover":
		if s.key=="梦幻":
			var pull: float = s.skill.get("pull_range",225.0)
			for i in 16:
				var radial := Vector2.from_angle(i*TAU/16+time*0.65)
				var dist := pull*(1-fmod(time*1.4+i*0.25,1.0))
				segment(at(land,s.aim+radial*dist,12),at(land,s.aim+radial*(dist*0.75),20),3.8,c,"tip",0.8)
		warning.visible = true
		if marker_id!=s.id or s.aim!=marker_end or s.start!=marker_start or marker_radius!=r:
			marker_id = s.id
			marker_start = s.start
			marker_end = s.aim
			marker_radius = r
			_circle_mesh(s,land)
		marker_mat.albedo_color.a = 0.90+0.1*cos(time*17)
	if s.phase=="windup":
		for i in 7:
			var t := i*TAU/7.0+time*2.5
			var offset := Vector3(cos(t),0.45*sin(t*2.0),sin(t))*(104-u*49)
			segment(a+offset,a+offset*0.84,1.6+u*1.8,c,"gem",0.75)
		for lane in lanes:
			var dir: Vector2 = lane.a.direction_to(lane.b)
			var tip: Vector2 = lane.a.lerp(lane.b,0.25+0.65*u)
			for side in [-1,1]:
				segment(at(land,tip-dir.rotated(side*0.55)*23,7.0),at(land,tip,7.0),3.1,Color("fff4b7"))
		if s.key=="金刚":
			var front := Vector2(sin(s.facing),cos(s.facing))
			for i in range(-6,7):
				var q := at(land,s.start+front.rotated(i*PI/18)*96,12)
				segment(q,q+Vector3.UP*(37+u*40),5,c,"gem",0.65)
	elif s.phase=="attack":
		for lane in lanes:
			_draw_lane(lane,u,land,c,time)
		match s.key:
			"雷火":
				var src := at(land,s.start,45.0)
				for i in 12:
					var f := maxf(0,u-i*0.024)
					var p := src.lerp(at(land,s.pos,45.0),f/maxf(0.001,u))+Vector3.UP*103*sin(PI*f)
					segment(p,p+Vector3(sin(i*2)*20,22+i,cos(i*2)*20),14-i*0.9,Color("ff6321") if i%3 else Color("ffe450"),"gem",0.83)
			"金刚":
				var dir: Vector2 = (s.aim-s.start).normalized()
				for side in [-1,1]:
					for i in 5:
						var pt: Vector2 = s.pos+dir.orthogonal()*(33+i*5)*side-dir*(18*i)
						var h := at(land,pt)
						segment(h,h+Vector3(side*7,18+sin(i+time*23)*9,6),6,c,"gem",0.63)
			"梦幻":
				halo(at(land,s.start,68),71*(1-u),c,PI*0.5)
				halo(b+Vector3.UP*58,71*u,c,PI*0.5)
				for i in 8:
					var f := i/8.0
					var p := at(land,s.start.lerp(s.aim,f),sin(time*11+i)*20+54)
					segment(p,p+Vector3(9,26,2),5,Color("6839a5"),"gem",0.42)
	else:
		_impact(s,land,b,u,c,r)

func _draw_lane(lane: Dictionary,u: float,land,c: Color,time: float):
	if u<lane.t0 or (u>lane.t1 and lane.kind!="trail"):
		return
	var t := Rules.lane_progress(lane,u)
	var a: Vector2 = lane.a
	var end: Vector2 = lane.b
	var tip := a.lerp(end,t)
	var head := at(land,tip,40)
	var dir := a.direction_to(end)
	var forward := Vector3(dir.x,0,dir.y)
	match lane.kind:
		"vine","sweep":
			var prev := at(land,a,9)
			for i in range(1,13):
				var v := i/12.0
				var next := at(land,a.lerp(tip,v)+dir.orthogonal()*sin(v*TAU*2)*13,9+v*17)
				segment(prev,next,5+v*4,Color("388b39"))
				segment(next,next+Vector3(13*sin(i),20,12*cos(i)),7,c,"tip")
				prev = next
		"wave":
			var dist := tip.distance_to(a)
			var prev := at(land,a+Vector2.RIGHT*dist,7)
			for i in range(1,41):
				var p := at(land,a+Vector2.from_angle(i*TAU/40)*dist,7)
				segment(prev,p,6,c)
				segment(p,p+Vector3.UP*(23+12*sin(i*3.4)),13,Color("b77342"),"stone",0.0)
				prev = p
		"boulder":
			var roll := (forward*cos(t*TAU*2)+Vector3.UP*sin(t*TAU*2))*36
			segment(head-roll,head+roll,35,Color("ad6541"),"stone",0.0)
		"ice":
			segment(head-forward*69,head+forward*18,13,c,"gem",0.85)
			segment(head-forward*34+Vector3.UP*7,head+forward*17,5,Color.WHITE,"tip",0.95)
		"trail":
			for i in 15:
				var p := at(land,a.lerp(tip,i/14.0),7)
				segment(p,p+Vector3(8,37+15*sin(time*20+i),3),18,Color("ff5319"),"tip",0.83)
		"fire","void":
			var glow := Color("ffe87f") if lane.kind=="fire" else Color("7035cf")
			segment(head-forward*60,head+forward*14,18,c,"gem",0.85)
			segment(head-Vector3.UP*15,head+Vector3.UP*15,15,glow,"stone",0.62)

func _impact(s: Dictionary,land,b: Vector3,u: float,c: Color,r: float):
	if u>0.82:
		return
	var size := sin(PI*pow(u/0.82,0.6))
	var radius := r*(0.4+0.60*smoothstep(0,0.34,u))
	for i in 12:
		var dir := Vector2.from_angle(i*TAU/12)
		var n := Vector3(dir.x,0,dir.y)
		var p := at(land,s.aim+dir*radius*0.78)
		match s.key:
			"草木":
				var prev := p
				for j in range(1,5):
					var offset := n.rotated(Vector3.UP,j*0.36)*radius*(j*0.09)
					var next := p-offset+Vector3.UP*(j*19*size)
					segment(prev,next,4.8*size,Color("36924c"))
					if j%2==1:
						segment(next,next+n*17+Vector3.UP*12,7*size,c,"tip")
					prev = next
			"大地":
				segment(p,p+n*14+Vector3.UP*(42*size),23*size,Color("af6941"),"stone",0.0)
				segment(p,p+n*35+Vector3.UP*8,4*size,c)
			"冰雪":
				segment(p,p+n*26+Vector3.UP*size*(78 if i%2 else 115),17*size,c,"gem",0.49)
				segment(p,p-n*23+Vector3.UP*size*56,9*size,Color("a8eaff"),"gem",0.27)
			"雷火":
				segment(p,p+n*16+Vector3.UP*size*(62+30*sin(i*4)),14*size,c,"tip",0.81)
				segment(p,p+n*10+Vector3.UP*size*34,8*size,Color("ffdb5b"),"tip",0.83)
			"金刚":
				segment(p,p+n*36+Vector3.UP*size*55,8*size,c,"gem",0.72)
			"梦幻":
				var h := b+Vector3.UP*48+n.rotated(Vector3.UP,3*u)*r*size
				segment(h,h+Vector3.UP*31-n*18,8*size,c,"gem",0.77)
	if s.key=="梦幻":
		halo(b+Vector3.UP*size*47,r*size,Color("8342ccab"),u*PI)
		for i in 3:
			var origin := b+Vector3(0,41+i*15,33)
			segment(origin+Vector3(-r*size,40,0),origin+Vector3(r*size,-21,0),6*size,Color("eed8ff"),"tip",0.78)
