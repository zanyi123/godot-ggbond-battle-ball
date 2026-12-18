extends Node3D
const F = preload("forms.gd")
const Field = preload("range.gd")
var rules: Field
var rng := RandomNumberGenerator.new()
var noise := FastNoiseLite.new()
var bins := {}
var batches := []
var last_view := Vector2.INF
var ground := {
	"草木":Color("95c94e"),"大地":Color("cf9756"),"金刚":Color("cfb453"),
	"梦幻":Color("715394"),"冰雪":Color("dbf5fb"),"雷火":Color("77464a")
}

func build(field: Field):
	rules = field
	rng.seed = 3021
	noise.seed = 314
	noise.frequency = 0.002
	lighting()
	terrain()
	bridges()
	forest()
	landmarks()
	flush()

func lighting():
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	var mat := ShaderMaterial.new()
	mat.shader = preload("sky.gdshader")
	env.sky.sky_material = mat
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("ccdfff")
	env.ambient_light_energy = 0.53
	env.fog_enabled = true
	env.fog_light_color = Color("bce2fa")
	env.fog_density = 0.000046
	env.fog_sky_affect = 0.05
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.19
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.07
	env.tonemap_white = 3.2
	env.fog_sun_scatter = 0.13
	env.adjustment_contrast = 1.12
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-49,-38,0)
	sun.light_color = Color("fff2d6")
	sun.light_energy = 0.93
	sun.light_angular_distance = 0.35
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3300
	sun.shadow_normal_bias = 1.0
	add_child(sun)

func region(p: Vector2) -> String:
	var x := p.x+sin(p.y/1000)*500
	var z := p.y+sin(p.x/800)*530
	if z < -5450 and absf(x)<5000:
		return "冰雪"
	if x < -5400 and z < -7500:
		return "梦幻"
	if x < -4700 and z < -1900:
		return "金刚"
	if x > 4600 and z < -1300:
		return "雷火"
	if x > 4200:
		return "大地"
	return "草木"

func height(p: Vector2) -> float:
	var d := rules.bank(p)
	if d < 0:
		return maxf(-105,0.48*d)
	var hills := 197 + 96*sin(p.x/930)*cos(p.y/1460) + 71*sin(p.y/617+p.x/1190) + 32*noise.get_noise_2dv(p)
	return smoothstep(0,1490,d)*hills+minf(36,d*0.36)+maxf(0,-rules.edge(p))*0.65

func floor_at(p: Vector2) -> float:
	# 与地形网格相同的对角线插值，避免足底在陡坡穿模。
	var q := (p/120).floor()*120
	var t := (p-q)/120
	var h := lerpf(height(q),height(q+Vector2(120,120)),minf(t.x,t.y))
	if t.x>t.y:
		h += (t.x-t.y)*(height(q+Vector2(120,0))-height(q))
	else:
		h += (t.y-t.x)*(height(q+Vector2(0,120))-height(q))
	return h

func level(p: Vector2) -> float:
	return 55.0 if rules.bridge(p) else floor_at(p)

func path(p: Vector2) -> float:
	var dx := absf(absf(p.x)-5500+sin(p.y/1170)*410)
	var dz := INF
	for z in Field.BRIDGES:
		dz = minf(dz,absf(p.y-z-sin(p.x/1700)*425*smoothstep(1600,4500,absf(p.x))))
	return minf(dx,dz)

func terrain():
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := 120
	var cols := 329
	for j in 279:
		for i in cols:
			var p := Vector2((i-164)*step,(j-139)*step)
			var h := height(p)
			var n := noise.get_noise_2dv(p)
			var c: Color = ground[region(p)]
			c = c.lerp(Color("f3d39a"),(1-smoothstep(96,220,path(p)+n*54))*0.85)
			c = c.lerp(Color("ffe499"),1-smoothstep(28,160,rules.bank(p)))
			c = c.darkened(0.07+n*0.36)
			st.set_color(c)
			st.add_vertex(Vector3(p.x,h,p.y))
			if i*j > 0:
				var k := j*cols+i
				for idx in [k-cols-1,k-cols,k,k-cols-1,k,k-1]:
					st.add_index(idx)
	st.generate_normals()
	var mesh := MeshInstance3D.new()
	mesh.mesh = st.commit()
	mesh.material_override = surface(0)
	add_child(mesh)
	var water := MeshInstance3D.new()
	water.mesh = PlaneMesh.new()
	water.mesh.size = Vector2(12500,34000)
	water.position.y = 4
	var shader := ShaderMaterial.new()
	shader.shader = preload("water.gdshader")
	water.material_override = shader
	add_child(water)

func bridges():
	for z in Field.BRIDGES:
		var x := rules.river(z)
		for i in range(-18,19):
			put("box",Vector3(x+i*48,43,z),Vector3(23.6,12,226),Color("ac693b").lightened(rng.randf()*0.19))
		for s in [-1,1]:
			for i in range(-4,5):
				put("taper",Vector3(x+i*208,31,z+s*228),Vector3(16,87,16),Color("603835"))
				put("sphere",Vector3(x+i*208,120,z+s*228),Vector3.ONE*15,Color("ffdf6e"))
			put("box",Vector3(x,98,z+s*228),Vector3(855,6,6),Color("83452a"))

func put(shape: String, p: Vector3, size: Vector3, color: Color, rot:=Vector3.ZERO, detail:=false):
	var tile := Vector2i(floori(p.x/3000),floori(p.z/3000))
	var key := str(tile)+shape+str(detail)
	if not bins.has(key):
		bins[key] = [shape,tile,detail,[]]
	bins[key][3].append([Transform3D(Basis.from_euler(rot).scaled_local(size),p),color])

func surface(kind: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("wilds.gdshader")
	mat.set_shader_parameter("surface_type",kind)
	return mat

func flush():
	var materials := [surface(0),surface(1),surface(2),surface(3)]
	for group in bins.values():
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = F.mesh(group[0])
		mm.instance_count = group[3].size()
		for i in mm.instance_count:
			mm.set_instance_transform(i,group[3][i][0])
			mm.set_instance_color(i,group[3][i][1])
		var n := MultiMeshInstance3D.new()
		n.multimesh = mm
		var kind := 0
		if group[2]:
			kind = 3
		elif group[0]=="leaf":
			kind = 1
		elif group[0]=="taper":
			kind = 2
		n.material_override = materials[kind]
		if group[2]:
			n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		batches.append([n,Vector2(group[1])*3000+Vector2(1500,1500),4600 if group[2] else 11200])
	bins.clear()

func cull(p: Vector2):
	if last_view.distance_to(p)<250:
		return
	last_view = p
	for b in batches:
		b[0].visible = p.distance_to(b[1]) < b[2]

func tree(base: Vector3, size: float, key: String):
	var bark := Color("75402c")
	var c := Color(["3c993b","65b532","488e49","8abd38"][rng.randi()%4])
	if key=="梦幻":
		c = Color("9457ce")
		bark = Color("382455")
	elif key=="金刚" or key=="大地":
		c = Color("f59b25")
	var tilt := rng.randf_range(-0.21,0.21)
	put("taper",base+Vector3(0,202,0)*size,Vector3(60,223,60)*size,bark,Vector3(0,0,tilt))
	for i in 5:
		var a := TAU*i/5.0+tilt
		var dir := Vector3(cos(a),0,sin(a))
		put("taper",base+(dir*49+Vector3.UP*30)*size,Vector3(32,91,38)*size,bark,Vector3(0,-a,0.89))
		put("taper",base+(dir*82+Vector3.UP*342)*size,Vector3(30,158,31)*size,bark,Vector3(0,-a,-0.8))
		var center := base+(dir*156+Vector3.UP*(461+38*sin(a*3)))*size
		put("leaf",center,Vector3(197,128,174)*size,c.darkened(rng.randf()*0.19),Vector3(0,a,tilt))
		put("leaf",center+Vector3.UP*89*size,Vector3(140,89,142)*size,c.lightened(0.1),Vector3(0,a,tilt))
	put("leaf",base+Vector3(0,594,0)*size,Vector3(246,154,231)*size,c.lightened(0.09))
	var p := Vector2(base.x,base.z)
	rules.block(p,size*73+19)

func forest():
	for i in 2350:
		var p := Vector2(rng.randf_range(-18000,18000),rng.randf_range(-15000,15000))
		if rules.bank(p)<200 or path(p)<315 or p.distance_to(Field.START)<810:
			continue
		if p.distance_to(rules.nearest(p).at)<820:
			continue
		var key := region(p)
		var base := Vector3(p.x,height(p)-13,p.y)
		var size := rng.randf_range(0.63,1.63)
		if key=="草木" or (key in ["梦幻","大地","金刚"] and rng.randf()<0.39):
			tree(base,size,key)
		else:
			outcrop(base,size,key)
	for i in 310:
		var a := i*TAU/310
		var p := Vector2.from_angle(a)
		p *= 1.0/maxf(absf(p.x)/18000,absf(p.y)/15000)
		p += p.normalized()*(rules.edge(p)+420)
		var h := rng.randf_range(680,2000)
		var tint := Color("6f7787") if p.y<0 else Color("8c7863")
		put("taper",Vector3(p.x,h*0.45,p.y),Vector3(680,h*0.64,710),tint,Vector3(0,a,0.13*sin(a*31)))
		put("leaf",Vector3(p.x,h*1.04,p.y),Vector3(525,202,520),Color("eef7ff") if p.y<0 else Color("6da647"))
	for i in 18500:
		var p := Vector2(rng.randf_range(-18100,18100),rng.randf_range(-15200,15200))
		if i<750:
			p = Field.START+Vector2(rng.randf_range(-2500,2500),rng.randf_range(-3000,1500))
		if rules.bank(p)<85 or path(p)<123:
			continue
		var key := region(p)
		var base := Vector3(p.x,height(p)-4,p.y)
		var tint: Color = ground[key].darkened(0.18)
		if key=="草木":
			tint = Color("62ae37")
		var size := rng.randf_range(0.5,1.6)
		var flowers := rng.randf()<0.28
		for j in 3:
			var off := Vector3(j*14,0,sin(j*5)*17)*size
			put("tip",base+off+Vector3.UP*13*size,Vector3(5,16,4)*size,tint.lightened(j*0.08),Vector3(0,j,0.55-j*0.56),true)
			if flowers:
				put("leaf",base+off+Vector3.UP*(29+6*sin(j*3.5))*size,Vector3(8,5,8)*size,Color(["fff1a8","fffddd","ff9667","eccaff"][i%4]),Vector3.ZERO,true)

func outcrop(base: Vector3, size: float, key: String):
	var stone := Color("a06745")
	var gem := Color("e38a42")
	match key:
		"冰雪":
			stone = Color("85c7ec")
			gem = Color("bcffff")
		"梦幻":
			stone = Color("473767")
			gem = Color("d75fee")
		"雷火":
			stone = Color("502f3d")
			gem = Color("ff5521")
		"金刚":
			stone = Color("74645c")
			gem = Color("ffcc38")
	put("stone",base,Vector3(180,156,166)*size,stone,Vector3(0.27,0.43,0.36))
	for i in 4:
		var h := rng.randf_range(97,298)
		put("gem",base+Vector3((i-2)*48,h*0.67,0)*size,Vector3(65,h,67)*size,gem.lerp(stone,i*0.18),Vector3(sin(i)*0.23,0,0.45-0.23*i))
	rules.block(Vector2(base.x,base.z),size*167+15)

func landmarks():
	# 从栖息地向外留足交战空间。临水地标避开桥头和通行水岸。
	for s in rules.sites:
		var p: Vector2 = s.at
		if s.key=="草木":
			for side in [-1,1]:
				var pt := p+Vector2(side*870,-910)
				tree(Vector3(pt.x,height(pt),pt.y),2.3,"草木")
			for j in 45:
				var a := j*2.4
				var at := p+Vector2.from_angle(a)*rng.randf_range(320,750)
				if path(at)<108:
					continue
				var base := Vector3(at.x,height(at),at.y)
				for i in 6:
					put("leaf",base+Vector3(0,14,0),Vector3(12,54,8),Color("499b36").lightened(0.045*i),Vector3(0,i,1.12-i*.09),true)
				put("leaf",base+Vector3(0,44,0),Vector3(11,9,11),Color("ffba37"),Vector3.ZERO,true)
				for i in 5:
					var angle := TAU*i/5.0
					put("leaf",base+Vector3(14*cos(angle),39,14*sin(angle)),Vector3(11,6,10),Color("fff9df") if j%2==0 else Color("ff9182"),Vector3(0,angle,0.3),true)
		elif s.key=="冰雪":
			# 冰塔与湖面浮冰
			for j in 13:
				var z: float = p.y+sin(j*4.1)*900-600
				var x := rules.river(z)+rules.width(z)*sin(2.26*j)*0.74
				var h := rng.randf_range(190,640) if j%3==0 else 24.0
				put("stone",Vector3(x,6,z),Vector3(174,35,128),Color("eeffff"))
				put("gem",Vector3(x,h*0.51,z),Vector3(117,h,112),Color("68c4eb"),Vector3(0.1,j,0.13))
				if j%3==0:
					put("gem",Vector3(x+55,h*0.8,z),Vector3(54,h*0.76,61),Color("cbfaff"),Vector3(0.1,j,0.13))
		elif s.key=="梦幻":
			# 高悬的断环与漂浮晶片
			var center := Vector3(p.x,height(p)+770,p.y-1160)
			for j in 30:
				if j%7==0:
					continue
				var a := j*TAU/30
				put("box",center+Vector3(cos(a),sin(a),0)*448,Vector3(36,41,26),Color("e391ff"),Vector3(0,0,a))
				put("stone",center+Vector3(cos(a*3)*370,sin(a)*325,sin(7*a)*220),Vector3(39,64,34),Color("512e72"),Vector3(0,a,j))
		elif s.key=="雷火":
			var pt := p-Vector2(0,1660)
			var top := Vector3(pt.x,height(pt)+1240,pt.y)
			put("taper",top-Vector3.UP*750,Vector3(930,735,810),Color("432838"))
			put("taper",top-Vector3.UP*65,Vector3(572,80,541),Color("ff6b16"))
			for j in 14:
				var a := j*TAU/14
				put("gem",top+Vector3(370*cos(a),0,370*sin(a)),Vector3(91,rng.randf_range(200,580),92),Color("ff9b19"),Vector3(0,-a,-0.41))
			for j in 10:
				var foot := pt+Vector2.from_angle(j*TAU/10)*580
				rules.block(foot,385)
		else:
			var col := Color("a7623b") if s.key=="大地" else Color("645050")
			var cap := Color("e5975d") if s.key=="大地" else Color("ffcf52")
			for side in [-1,1]:
				var pt := p+Vector2(620*side,-1200)
				var high := height(pt)
				for j in 6:
					var r := 302-j*16
					put("taper",Vector3(pt.x,high+170*j,pt.y),Vector3(r,99,r),col.lightened(j*0.04),Vector3(0,j,0.09*side))
					put("tube",Vector3(pt.x,high+170*j+72,pt.y),Vector3(r*0.82,26,r*0.82),cap)
				rules.block(pt,323)
			put("stone",Vector3(p.x,height(p)+1010,p.y-1200),Vector3(1050,209,347),col)
			put("stone",Vector3(p.x,height(p)+1130,p.y-1200),Vector3(943,128,304),cap)
