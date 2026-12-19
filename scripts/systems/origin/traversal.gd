extends Node3D
## 2D 碰撞与 3D 障碍共用中心点。只有临近指定倒木、岩台才允许起跳。
const F = preload("forms.gd")
var items: Array[Dictionary] = []
var action := ""
var progress := 0.0
var start := Vector2.ZERO
var end := Vector2.ZERO
var ledge := {}
var prompt := ""
var floor_y := 0.0
var land
var field
var face := Vector2.ZERO
var from_y := 0.0
var to_y := 0.0
var clearance_y := 0.0
var edge_fraction := 0.0

func build(terrain, rules):
	land = terrain
	field = rules
	for s in field.sites:
		var first: bool = s==field.sites[0]
		for side in [-1,1]:
			var pt: Vector2 = s.at+Vector2(380*side,560)
			if first:
				pt = field.START+Vector2(285*side,-246)
			if not _clearance(pt):
				continue
			var high: bool = side>0
			var entry := {"at":pt,"high":high,"top":land.level(pt)+(138 if high else 55)}
			items.append(entry)
			if high:
				_build_rock(entry)
			else:
				_build_log(entry)

func _clearance(p: Vector2) -> bool:
	if field.bank(p)<340 or field.edge(p)<385:
		return false
	for x in range(-210,211,70):
		for z in range(-210,211,70):
			if not field.walkable(p+Vector2(x,z)):
				return false
	return true

func _build_log(item: Dictionary):
	var p: Vector2 = item.at
	var center := Vector3(p.x,item.top-30,p.y)
	for x in range(-145,146,29):
		field.block(p+Vector2(x,0),49)
	F.part(self,"tube",center,Vector3(30,161,30),"724329",Vector3(0,0,90))
	for sign_x in [-1,1]:
		var edge: Vector3 = center+Vector3.RIGHT*sign_x*162
		F.part(self,"tube",edge,Vector3(25,1.5,25),"e8af63",Vector3(0,0,90))
		F.part(self,"ring",edge+Vector3.RIGHT*sign_x*2,Vector3.ONE*15,"ad6a39",Vector3(0,0,90))
		F.part(self,"leaf",center+Vector3(116*sign_x,24,0),Vector3(41,15,22),"709c49")
		F.rod(self,center+Vector3(96*sign_x,8,0),center+Vector3(98*sign_x,52,-21),8,"623824","taper")
	for i in [-1,1]:
		F.part(self,"tube",center+Vector3.RIGHT*64*i,Vector3(30.8,4,30.8),"f6ce79",Vector3(0,0,90))

func _build_rock(item: Dictionary):
	var p: Vector2 = item.at
	var top := Vector3(p.x,item.top,p.y)
	field.block(p,159)
	F.part(self,"taper",top-Vector3.UP*105,Vector3(163,98,163),"716052")
	F.part(self,"tube",top-Vector3.UP*22,Vector3(133,19,133),"a38a67")
	F.part(self,"tube",top-Vector3.UP*4,Vector3(131,4,131),"8ba456")
	for j in 8:
		var dir := Vector3.RIGHT.rotated(Vector3.UP,j*PI/4)
		for i in 3:
			F.part(self,"stone",top+dir*(132+i*4)-Vector3.UP*(18+i*38),Vector3(14,8,29),"edc383" if i==0 else "90765c",Vector3(0,j*45,0))

func near(p: Vector2) -> Dictionary:
	prompt = ""
	if not ledge.is_empty():
		prompt = "E   跳下岩台"
		return ledge
	for item in items:
		var d: Vector2 = p-item.at
		if item.high and d.length()<245:
			prompt = "E   攀上岩台"
			return item
		if not item.high and absf(d.x)<156 and absf(d.y)<156:
			prompt = "E   翻越倒木"
			return item
	return {}

func begin(p: Vector2, forward: Vector2) -> bool:
	if not action.is_empty() or field.move_scale<1.0:
		return false
	var item := near(p)
	if item.is_empty():
		return false
	start = p
	from_y = land.level(p)
	if not ledge.is_empty():
		var exit_pt: Vector2 = ledge.at+forward.normalized()*225
		if not field.walkable(exit_pt):
			return false
		action = "drop"
		end = exit_pt
		from_y = ledge.top
		ledge = {}
	elif item.high:
		action = "climb"
		ledge = item
		end = item.at + (p-item.at).normalized()*71
	else:
		end = Vector2(p.x,item.at.y+104*signf(item.at.y-p.y))
		if not field.walkable(end):
			return false
		action = "vault"
	to_y = item.top if action=="climb" else land.level(end)
	face = (end-p).normalized()
	# 依实际起跳距离定位岩唇或倒木，避免远近起跳共用一条固定抛物线。
	var path_length := maxf(0.01,p.distance_to(end))
	var center: Vector2 = item.at-p
	if action=="drop":
		# 出台前先跨过岩面。交点按包含侧石和鞋长的安全半径计算。
		var along := center.dot(face)
		edge_fraction = (along+sqrt(maxf(0,167.0*167.0-center.length_squared()+along*along)))/path_length
	elif action=="climb":
		edge_fraction = clampf((center.length()-163.0)/path_length,0,1)
	else:
		edge_fraction = center.dot(face)/path_length
		clearance_y = maxf(maxf(from_y,to_y)+70.0,item.top+43.0)
	progress = 0.0
	prompt = ""
	return true

func advance(p: Vector2, offset: Vector2, dt: float) -> Vector2:
	if action.is_empty():
		if not ledge.is_empty():
			floor_y = ledge.top
			return ledge.at+(p+offset-ledge.at).limit_length(108.0)
		var result: Vector2 = field.move_player(p,offset)
		floor_y = land.level(result)
		return result
	var duration: float = {"vault":0.66,"climb":1.13,"drop":0.68}[action]
	progress = minf(1,progress+dt/duration)
	var t := progress
	var horizontal := smoothstep(0,1,t)
	if action=="climb":
		# 靠近、抓握上拉、膝盖越沿、站稳。先垂直抬脚再向台内移动。
		horizontal = edge_fraction*smoothstep(0,0.26,t)+(1-edge_fraction)*smoothstep(0.61,0.97,t)
		floor_y = lerpf(from_y,to_y,smoothstep(0.10,0.70,t))+13.0*sin(PI*t)*smoothstep(0.30,0.65,t)
	elif action=="drop":
		var leave := clampf(edge_fraction*0.82,0.24,0.69)
		horizontal = edge_fraction*smoothstep(0,leave+0.08,t)+(1-edge_fraction)*smoothstep(leave-0.10,1,t)
		floor_y = lerpf(from_y,to_y,smoothstep(leave+0.08,1,t))+21.0*sin(t*PI)
	else:
		# 近距离起跳先提膝。以树干为中点，跨过侧枝再落地。
		var approach := smoothstep(0.18,0.58,t)
		horizontal = edge_fraction*approach+(1-edge_fraction)*smoothstep(0.42,1,t)
		floor_y = lerpf(from_y,clearance_y,smoothstep(0.035,0.31,t))
		floor_y = lerpf(floor_y,to_y,smoothstep(0.69,1,t))+5.0*sin(t*PI)
	if progress>=1:
		action = ""
	return start.lerp(end,horizontal)
