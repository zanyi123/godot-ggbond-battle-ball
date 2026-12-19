extends RefCounted
## 每个地点合批为一个贴地网格。UV 是椭圆局部坐标，UV2.x 为生态材质编号。
const KINDS := ["lava","fire","ice","snow","mud","grass","magnet","void"]
const ZONES := {"草木":["grass","grass"],"大地":["mud","mud"],"冰雪":["ice","snow"],"雷火":["lava","fire"],"金刚":["magnet","magnet"],"梦幻":["void","void"]}
const CELL := 1200.0
var patches: Array[Dictionary] = []
var cells := {}
var paint := ShaderMaterial.new()
var sparks := ShaderMaterial.new()

func build(land):
	paint.shader = preload("habitat.gdshader")
	sparks.shader = preload("habitat_air.gdshader")
	for site in land.rules.sites:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var air := SurfaceTool.new()
		air.begin(Mesh.PRIMITIVE_TRIANGLES)
		var count := 0
		for kind in ZONES[site.key]:
			var patch := _place(land,site,kind,count)
			if patch.is_empty():
				continue
			patches.append(patch)
			var cell := Vector2i((patch.center/CELL).floor())
			for dx in range(-1,2):
				for dy in range(-1,2):
					var key := cell+Vector2i(dx,dy)
					if not cells.has(key):
						cells[key] = []
					cells[key].append(patch)
			_floor_mesh(st,land,patch)
			_air_mesh(air,land,patch)
			count += 1
		if count:
			_batch(land,site.at,st,paint,5700)
			_batch(land,site.at,air,sparks,3500)

func surface(p: Vector2) -> String:
	var cell := Vector2i((p/CELL).floor())
	if cells.has(cell):
		for patch in cells[cell]:
			var d: Vector2 = p-patch.center
			if d.length_squared()>patch.bound*patch.bound:
				continue
			var uv: Vector2 = d.rotated(-patch.angle)/patch.axes
			# 同 habitat.gdshader 的边缘函数，动画不改变边界。
			if uv.length()+0.075*sin(uv.x*6.0+uv.y*3.0)*cos(uv.y*5.0-uv.x*2.0)<=1.0:
				return patch.kind
	return ""

func _place(land,site: Dictionary,kind: String,index: int) -> Dictionary:
	# 搜索半径限制在既有场地内，避开南侧翻越物及其起落点。窄岸改用小片。
	var phase := sin(site.at.x*0.01+site.at.y)*0.36
	for i in 72:
		var scale := 1.0 if i<36 else 0.64
		var a := -PI*0.5+phase+(index*2-1)*1.12+i*2.399963
		var center: Vector2 = site.at+Vector2.from_angle(a)*(515+float(i%5)*54)
		var axes := Vector2(244 if index==0 else 183,105+24*cos(a))*scale
		var bound := axes.x*1.08
		if center.y>site.at.y+150 or center.distance_to(land.rules.START)<bound+420:
			continue
		if land.rules.bank(center)<bound*1.65+75 or land.rules.edge(center)<bound+120 or land.path(center)<bound+112:
			continue
		var clear := true
		for other in patches:
			if center.distance_squared_to(other.center)<pow(bound+other.bound+85,2):
				clear = false
				break
		if not clear or not land.rules.walkable(center):
			continue
		for j in 12:
			if not land.rules.walkable(center+Vector2.from_angle(j*TAU/12.0)*bound):
				clear = false
				break
		if clear:
			return {"center":center,"site":site.id,"kind":kind,"angle":a+1.28,"axes":axes,"bound":bound}
	return {}

func _batch(land,at: Vector2,st: SurfaceTool,mat: ShaderMaterial,reach: float):
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 180
	land.add_child(node)
	land.batches.append([node,at,reach])

func _floor_mesh(st: SurfaceTool,land,patch: Dictionary):
	# 对齐地形的 120 像素网格与三角形对角线，坡面不悬空、不穿插。
	var lo := Vector2i(((patch.center-Vector2.ONE*patch.bound)/120.0).floor())
	var hi := Vector2i(((patch.center+Vector2.ONE*patch.bound)/120.0).ceil())
	var code := KINDS.find(patch.kind)
	for y in range(lo.y,hi.y):
		for x in range(lo.x,hi.x):
			for corner in [Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.ZERO,Vector2.ONE,Vector2.DOWN]:
				var p: Vector2 = (Vector2(x,y)+corner)*120
				st.set_uv((p-patch.center).rotated(-patch.angle)/patch.axes)
				st.set_normal(Vector3.UP)
				st.set_uv2(Vector2(code,0))
				st.add_vertex(Vector3(p.x,land.height(p)+0.85,p.y))

func _air_mesh(st: SurfaceTool,land,patch: Dictionary):
	# 火舌与空中微粒在着色器端变形，无逐粒节点或逐帧脚本。
	var code := KINDS.find(patch.kind)
	for i in 32:
		var a := i*2.399963
		var d: Vector2 = Vector2.from_angle(a)*patch.axes*sqrt((i+0.5)/38.0)
		var p: Vector2 = patch.center+d.rotated(patch.angle)
		var flame := code<2 and i%3!=0
		var h := (48.0+32.0*sin(a*4.0)) if flame else 5.0+2.0*sin(a)
		var root := Vector3(p.x,land.floor_at(p)+1,p.y)
		var side := Vector3(cos(a),0,sin(a))*h*(0.24 if flame else 0.65)
		for uv in [Vector2(-1,0),Vector2(1,0),Vector2(0,1)]:
			st.set_uv(uv)
			st.set_uv2(Vector2(code,a))
			st.add_vertex(root+side*uv.x+Vector3.UP*uv.y*h)
