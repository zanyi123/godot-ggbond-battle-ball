extends RefCounted
## 源地独立的 XZ 平面规则，坐标仍为 GD 像素，显示层只读。
const START := Vector2(-5400, 5460)
const EXTENT := Vector2(18000, 15000)
const BRIDGES := [-4000.0, 4200.0, 11400.0]
const TERRITORY := 1000.0
const REACH := 735.0
const STANDOFF := {"草木":330.0,"大地":170.0,"冰雪":495.0,"雷火":210.0,"金刚":370.0,"梦幻":285.0}
## 序号写入存档，只可追加。名称、颜色和技能由元灵系统提供。
const PLACES := {
	"草木": [Vector2(-5400,4600),Vector2(-10800,8400),Vector2(-15600,4300),Vector2(-9600,400),Vector2(-3800,11000),Vector2(-14000,12500)],
	"大地": [Vector2(6000,5500),Vector2(11400,4300),Vector2(14800,8500),Vector2(4900,11500),Vector2(10000,12900),Vector2(9000,1100)],
	"冰雪": [Vector2(-3550,-8300),Vector2(2870,-7100),Vector2(2100,1300),Vector2(-230,-13000)],
	"雷火": [Vector2(8500,-5400),Vector2(14500,-2600),Vector2(13600,-8750),Vector2(9800,-12500)],
	"金刚": [Vector2(-15200,-3800),Vector2(-9100,-5200)],
	"梦幻": [Vector2(-7900,-11900),Vector2(-13900,-10500)]
}
const Catalog = preload("res://scripts/systems/spirit_system/origin_catalog.gd")
static var TYPES := _index_types()

static func _index_types() -> Dictionary:
	var result := {}
	for item in Catalog.all():
		if PLACES.has(item.key):
			result[item.key] = [item.element,item.title,item.zone,Color(item.color),PLACES[item.key]]
	return result

const RETRY := 20.0
const GUARANTEE := 3
const ACTIVE_RADIUS := 4200.0
const LASER_DPS := 32.0
var sites: Array[Dictionary] = []
var records := {}
var target := {}
var life := 100.0
var charge := 0.0
var impact := 0.0
var firing := false
var elapsed := 0.0
var obstacles := {}
var move_scale := 1.0
var status := ""
var status_left := 0.0
var rng := RandomNumberGenerator.new()
signal captured(site: Dictionary)
signal struck

## 0 每次探索独立抽签。正数可复现实验，-1 仅供全点位实机验收。
func setup(elements: Dictionary, spirits: Array, saved: Dictionary, seed_value: int = 0):
	sites.clear()
	records = saved.duplicate(true)
	target = {}
	charge = 0
	life = 100
	firing = false
	impact = 0
	elapsed = 0
	_clear_status()
	if seed_value == 0:
		rng.randomize()
	else:
		rng.seed = seed_value
	var valid := {}
	for item in spirits:
		valid[item.id] = item.element
	for entry in Catalog.all():
		if valid.get(entry.id) != entry.key or not TYPES.has(entry.key):
			push_error("无匹配元灵条目 "+entry.id)
			continue
		var places: Array = TYPES[entry.key][4]
		var amount := 2 * int(elements.element_encounter_rate.get(entry.key,0))
		for i in mini(amount,places.size()):
			var s := entry.duplicate(true)
			s.species = entry.id
			s.id = entry.id+"_"+str(i)
			s.color = Color(entry.color)
			s.at = places[i]
			s.pos = s.at
			s.aim = s.at
			s.start = s.at
			s.facing = 0.0
			s.max_hp = entry.hp
			s.power = s.skill.damage
			s.misses = 0
			s.wait_left = 0.0
			s.present = false
			s.phase = "hidden"
			s.progress = 0.0
			s.hit = false
			s.patrol = 0
			s.clock = 0.0
			if not records.has(s.id):
				_spawn(s,seed_value == -1 or s.id=="spirit_caomu_0")
			sites.append(s)

func _spawn(s: Dictionary, guaranteed: bool):
	if guaranteed or s.misses >= GUARANTEE or rng.randf() < s.chance:
		s.present = true
		s.wait_left = 0.0
		_begin(s,"idle",0.4 + absf(s.at.x) * 0.00005)
	else:
		s.misses += 1
		s.wait_left += RETRY

func _begin(s: Dictionary, phase: String, duration: float):
	s.phase = phase
	s.progress = 0.0
	s.clock = 0.0
	s.length = duration

func river(z: float) -> float:
	return 600.0 + 1100.0 * sin(z / 3600.0)

func width(z: float) -> float:
	return 550.0 + 2080.0 * smoothstep(3400.0, 300.0, absf(z+8000.0))

func bank(p: Vector2) -> float:
	return absf(p.x-river(p.y)) - width(p.y)

func bridge(p: Vector2) -> bool:
	for z in BRIDGES:
		if absf(p.y-z) < 213 and absf(p.x-river(z)) < 890:
			return true
	return false

func edge(p: Vector2) -> float:
	return minf(EXTENT.x - absf(p.x) + 340*sin(p.y/990), EXTENT.y - absf(p.y) + 360*cos(p.x/1200))

func cell(p: Vector2) -> Vector2i:
	return Vector2i((p/600.0).floor())

func block(p: Vector2, radius: float):
	var k := cell(p)
	if not obstacles.has(k):
		obstacles[k] = []
	obstacles[k].append(Vector3(p.x, p.y, radius))

func walkable(p: Vector2) -> bool:
	return (bank(p) >= 15 or bridge(p)) and traversable(p)

## 球员可下水。陆生源兽仍走 walkable，共享地图边界与实物阻挡。
func traversable(p: Vector2) -> bool:
	if edge(p) < 90:
		return false
	var k := cell(p)
	for x in range(-1,2):
		for y in range(-1,2):
			for b in obstacles.get(k + Vector2i(x,y), []):
				if p.distance_squared_to(Vector2(b.x,b.y)) < b.z*b.z:
					return false
	return true

func move(p: Vector2, offset: Vector2) -> Vector2:
	return _slide(p,offset,walkable)

func move_player(p: Vector2, offset: Vector2) -> Vector2:
	return _slide(p,offset,traversable)

func _slide(p: Vector2, offset: Vector2, allowed: Callable) -> Vector2:
	var steps := maxi(1, ceili(offset.length()/22))
	for i in steps:
		var next := p + offset/steps
		if allowed.call(Vector2(next.x,p.y)):
			p.x = next.x
		if allowed.call(Vector2(p.x,next.y)):
			p.y = next.y
	return p

func nearest(p: Vector2) -> Dictionary:
	var best := INF
	var found := {}
	for site in sites:
		var d := p.distance_squared_to(site.at)
		if d < best:
			best = d
			found = site
	return found

func nearby(p: Vector2) -> Dictionary:
	var best := INF
	var found := {}
	for s in sites:
		if not s.present:
			continue
		var d := p.distance_squared_to(s.pos)
		if d < best:
			best = d
			found = s
	return found

func _clear_status():
	move_scale = 1.0
	status = ""
	status_left = 0.0

func _disengage():
	var s := target
	s.hp = s.max_hp
	s.hit = false
	s.aim = s.at
	s.start = s.pos
	_begin(s,"walk",2.5)
	target = {}
	charge = 0.0
	impact = 0.0
	firing = false
	_clear_status()

func _patrol(s: Dictionary, dt: float):
	s.clock += dt
	s.progress = minf(1.0,s.clock/s.length)
	if s.phase=="idle":
		if s.progress>=1.0:
			s.patrol += 1
			# 巡游方向由点位和步次确定，避免每帧消耗刷新骰子。
			var angle: float = s.patrol*2.4 + s.at.x*0.0017
			s.aim = s.at + Vector2.from_angle(angle)*minf(110,s.speed*1.3)
			_begin(s,"walk",3.2)
		return
	var delta: Vector2 = s.aim-s.pos
	if delta.length()<3 or s.progress>=1.0:
		_begin(s,"idle",1.25)
		return
	s.facing = lerp_angle(s.facing,atan2(delta.x,delta.y),minf(1.0,dt*7))
	s.pos = move(s.pos,delta.limit_length(s.speed*dt))

func _wildlife(dt: float, p: Vector2):
	for s in sites:
		# 只累计在栖息地附近探索的时间，不能在出生点挂机刷出全图珍稀。
		if p.distance_squared_to(s.at)>ACTIVE_RADIUS*ACTIVE_RADIUS:
			continue
		if not s.present:
			if records.has(s.id):
				continue
			s.wait_left -= dt
			while s.wait_left<=0.00001 and not s.present:
				_spawn(s,false)
		if s.present and s != target:
			_patrol(s,dt)

func _windup(s: Dictionary, p: Vector2):
	s.start = s.pos
	s.hit = false
	var diff: Vector2 = p-s.pos
	s.aim = p
	if diff.length_squared()>0:
		s.facing = atan2(diff.x,diff.y)
	if s.key=="金刚":
		s.aim = s.at+(p+diff.normalized()*125-s.at).limit_length(TERRITORY-10)
	# 火闪和铁金的攻击路线受障碍物约束，标记与实际停止点一致。
	if s.key in ["雷火","金刚"]:
		var offset: Vector2 = s.aim-s.start
		var steps := maxi(1,ceili(offset.length()/20))
		for i in range(1,steps+1):
			var probe: Vector2 = s.start+offset*(float(i)/steps)
			if not walkable(probe):
				s.aim = s.start+offset*(float(i-1)/steps)
				break
	# 狼和猫停在前爪能触及落点的距离，避免还击时穿进球员。
	if s.key in ["雷火","梦幻"]:
		var contact: Vector2 = s.aim-s.start
		s.landing = s.aim-contact.limit_length(75.0)
		if not walkable(s.landing):
			s.landing = s.start
	s.lanes = attack_lanes(s)
	s.swept = 0.0
	_begin(s,"windup",s.skill.windup)

func pull_velocity(p: Vector2) -> Vector2:
	if target.is_empty() or target.key!="梦幻" or target.phase not in ["windup","attack"]:
		return Vector2.ZERO
	var delta: Vector2 = target.aim-p
	if delta.length()>=target.skill.pull_range:
		return Vector2.ZERO
	return (delta*3.0).limit_length(target.skill.pull_speed)

## 每条攻击轨迹只在锁定时生成一次。判定与预警共享端点、半径、时间窗。
static func _lane(a: Vector2,b: Vector2,r: float,kind: String,t0:=0.0,t1:=1.0) -> Dictionary:
	return {"a":a,"b":b,"radius":r,"kind":kind,"t0":t0,"t1":t1}

static func attack_lanes(s: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var a: Vector2 = s.start
	var b: Vector2 = s.aim
	var d := a.direction_to(b) if a!=b else Vector2.DOWN
	var side := d.orthogonal()
	var r: float = s.skill.radius
	match s.key:
		"草木":
			var span: Vector2 = side*s.skill.get("span",180.0)
			# 主藤越过锁定点一小步，直线后退仍可能被缠住；横扫留在原锁定点。
			result.append(_lane(a,b+d*96,r,"vine",0,0.62))
			result.append(_lane(b-span,b+span,r,"sweep",0.52,1))
		"大地":
			result.append(_lane(a,b+d*56,r,"wave",0,0.83))
			result.append(_lane(a,b,r*1.4,"boulder",0.26,1))
		"冰雪":
			for i in range(-2,3):
				var angle := deg_to_rad(float(s.skill.get("spread",15.0))*i)
				result.append(_lane(a,a+d.rotated(angle)*maxf(300,a.distance_to(b)+80),r,"ice"))
		"雷火":
			result.append(_lane(a,b,r,"trail",0,0.60))
			for i in [-1,1]:
				var delay := 0.12 if i==-1 else 0.35
				result.append(_lane(a,b+side*minf(135,a.distance_to(b)*0.36)*i,r*0.62,"fire",delay,delay+0.65))
		"金刚":
			result.append(_lane(a,b,r,"charge"))
		"梦幻":
			for i in 4:
				var dir := Vector2.from_angle(i*PI*0.5)
				result.append(_lane(b+dir*s.skill.get("pull_range",225.0),b,r,"void",0.15,1))
	return result

static func lane_progress(lane: Dictionary,u: float) -> float:
	return clampf((u-lane.t0)/(lane.t1-lane.t0),0,1)

static func lane_hits(lane: Dictionary,p: Vector2,prev: float,u: float) -> bool:
	if u<lane.t0 or (prev>=lane.t1 and lane.kind!="trail"):
		return false
	var a: Vector2 = lane.a
	var b: Vector2 = lane.b
	var lo := lane_progress(lane,prev)
	var hi := lane_progress(lane,u)
	if lane.kind=="wave":
		var dist := a.distance_to(p)
		var reach := a.distance_to(b)
		return dist>=reach*lo-lane.radius and dist<=reach*hi+lane.radius
	var start := a if lane.kind=="trail" else a.lerp(b,lo)
	var end := a.lerp(b,hi)
	var nearest := start if start==end else Geometry2D.get_closest_point_to_segment(p,start,end)
	return p.distance_to(nearest)<=lane.radius

func _strike(s: Dictionary):
	s.hit = true
	life = maxf(0,life-s.skill.damage)
	impact = 0.28
	if s.skill.has("status"):
		status = s.skill.status
		status_left = s.skill.status_time
		move_scale = s.skill.move_scale
	struck.emit()

func _attack(s: Dictionary, p: Vector2):
	match s.key:
		"雷火":
			s.pos = s.start.lerp(s.landing,lane_progress(s.lanes[0],s.progress))
		"梦幻":
			if s.progress>=0.5:
				s.pos = s.landing
		"金刚":
			s.pos = s.start.lerp(s.aim,s.progress)
	if not s.hit:
		for lane in s.lanes:
			if lane_hits(lane,p,s.swept,s.progress):
				_strike(s)
				break
	s.swept = s.progress
	if s.progress >= 1.0:
		_begin(s,"recover",s.skill.recovery)

func _combat(dt: float, p: Vector2):
	var s := target
	s.clock += dt
	s.progress = minf(1.0,s.clock/s.length)
	charge = 0.0
	match s.phase:
		"windup":
			charge = s.progress
			if s.progress>=1.0:
				_begin(s,"attack",s.skill.duration)
		"attack":
			_attack(s,p)
		"recover":
			if s.progress>=1.0:
				var wait: float = s.skill.cooldown-s.skill.windup-s.skill.duration-s.skill.recovery
				_begin(s,"walk",maxf(0.1,wait))
		"walk":
			var diff: Vector2 = p-s.pos
			var toward := diff.normalized() if diff.length()>0.1 else Vector2.DOWN
			s.facing = lerp_angle(s.facing,atan2(toward.x,toward.y),minf(1,dt*8))
			var spacing: float = STANDOFF.get(s.key,275.0)
			var step: Vector2 = toward*clampf(diff.length()-spacing,-s.speed*dt,s.speed*dt)
			s.pos = move(s.pos,step)
			if s.progress>=1.0 and diff.length()<=REACH:
				_windup(s,p)

func tick(dt: float, p: Vector2, shoot: bool):
	if life <= 0:
		return
	elapsed += dt
	impact = maxf(0, impact-dt)
	firing = false
	if status_left>0:
		status_left -= dt
		if status_left<=0:
			_clear_status()
	if not target.is_empty() and p.distance_to(target.at)>TERRITORY:
		_disengage()
	_wildlife(dt,p)
	if target.is_empty():
		var s := nearby(p)
		if not s.is_empty() and (s.aggressive or shoot) and p.distance_to(s.at)<=TERRITORY and p.distance_to(s.pos)<=REACH:
			target = s
			_windup(s,p)
		else:
			life = minf(100,life+dt*7)
			return
	firing = shoot and p.distance_to(target.pos)<=REACH
	if firing:
		var scale := 1.0
		if target.phase=="windup":
			var front := Vector2(sin(target.facing),cos(target.facing))
			if target.key!="金刚" or front.dot(target.pos.direction_to(p))>0.5:
				scale = target.skill.get("damage_scale",1.0)
		elif target.phase=="attack" and target.key=="梦幻":
			scale = 0.0
		target.hp = maxf(0,target.hp-dt*LASER_DPS*scale)
		if target.hp<=0:
			var caught := target
			caught.present = false
			caught.phase = "hidden"
			target = {}
			records[caught.id] = caught.species
			charge = 0.0
			firing = false
			_clear_status()
			captured.emit(caught)
			return
	_combat(dt,p)
