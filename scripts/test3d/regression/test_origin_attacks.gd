extends SceneTree
## 只操作独立规则实例，不加载或写入玩家档。
const Rules = preload("res://scripts/systems/origin/range.gd")
const Visual = preload("res://scripts/systems/origin/wild_visual.gd")
var passed := 0
var failed := 0

class Flat:
	func level(_p: Vector2) -> float:
		return 12.0

func _initialize():
	call_deferred("run")

func check(ok: bool, label: String):
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL ",label)

func run():
	var f := Rules.new()
	var water := Vector2(f.river(1000),1000)
	check(f.traversable(water) and not f.walkable(water),"水陆分离")
	check(f.move_player(water,Vector2.RIGHT*90)==water+Vector2.RIGHT*90 and f.move(water,Vector2.RIGHT*90)==water,"水中移动")
	f.block(water+Vector2.RIGHT*60,30)
	check(f.move_player(water,Vector2.RIGHT*120).x<=water.x+30 and not f.traversable(Vector2(30000,0)),"水中实体与边界")
	var data = root.get_node("DataManager")
	var counts := {"草木":2,"大地":2,"冰雪":5,"雷火":3,"金刚":1,"梦幻":4}
	for key in counts:
		f = Rules.new()
		f.setup(data.elements,data.spirits,{},-1)
		var s := f.nearby(Rules.PLACES[key][0])
		var p: Vector2 = s.at+Vector2(0,400)
		f.tick(0.01,p,true)
		check(s.key==key and s.lanes.size()==counts[key],key+" 预警形状")
		var fx := Visual.new()
		fx._circle_mesh(s,Flat.new())
		var bounds := fx.warning.mesh.get_aabb()
		for lane in s.lanes:
			for q in [lane.a,lane.b]:
				check(bounds.grow(1).has_point(Vector3(q.x,16,q.y)),key+" 路径在预警内")
		fx.free()
		var sample: Vector2 = s.start.lerp(p,0.5)
		match key:
			"草木": sample = p+Vector2.RIGHT*140
			"大地": sample = s.start+Vector2.LEFT*210
			"冰雪":
				sample = s.lanes[0].b
				var gap: Vector2 = s.start+Vector2.DOWN.rotated(deg_to_rad(7.5))*400
				var clear := true
				for lane in s.lanes:
					clear = clear and not Rules.lane_hits(lane,gap,0,1)
				check(clear,"冰刺之间保留安全间隙")
			"金刚":
				var hp: float = s.hp
				f.tick(0.1,p,true)
				var guarded: float = hp-s.hp
				hp = s.hp
				f.tick(0.1,s.at-Vector2.DOWN*300,true)
				check(is_equal_approx(guarded,(hp-s.hp)*0.45),"铁金正面防护和背面破绽")
			"雷火": sample = s.lanes[2].b
			"梦幻":
				sample = p+Vector2.RIGHT*110
				check(f.pull_velocity(sample).x<0 and f.pull_velocity(p+Vector2.RIGHT*390)==Vector2.ZERO,"牵引边界")
		f.tick(s.length,p,false)
		f.tick(s.length,sample,false)
		check(f.life==100-s.skill.damage and s.phase=="recover",key+" 低帧扫掠且只命中一次")
		check(f.pull_velocity(sample)==Vector2.ZERO,key+" 收招无牵引")
		f.tick(0.02,s.at+Vector2.RIGHT*1200,false)
		check(f.target.is_empty() and f.move_scale==1.0,key+" 脱战")
		f.target = s
		s.pos = s.at
		f._windup(s,p)
		f.life = 100
		f.tick(s.length,p,false)
		for i in 50:
			f.tick(s.skill.duration/48.0,p+Vector2(390,0),false)
		check(f.life==100,key+" 横向闪避")
	print("ORIGIN ATTACKS ",passed," passed / ",failed," failed")
	quit(int(failed>0))
