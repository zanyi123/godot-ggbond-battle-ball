extends SceneTree
## 仅在隔离工程运行。不实例化大厅或探索主场景。
const Ranger = preload("res://scripts/systems/origin/ranger.gd")
const Traversal = preload("res://scripts/systems/origin/traversal.gd")
var failures := 0
var checks := 0

class FlatField:
	var move_scale := 1.0
	func walkable(_p): return true
	func level(_p): return 0.0
	func move_player(p, delta): return p+delta

func _initialize():
	call_deferred("run")

func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)

func run():
	var tr := Traversal.new()
	tr.field = FlatField.new()
	tr.land = tr.field
	tr.items.append({"at":Vector2.ZERO,"top":138.0,"high":true})
	for i in range(1,6):
		var hero := Ranger.new(i)
		root.add_child(hero)
		var h: float = Ranger.HEIGHTS[i-1]
		for gait in [158.0/520.0,1.0]:
			var min_gap := INF
			var low := INF
			var high := -INF
			for frame in 100:
				hero.pose(1.0/60,gait,false,Color.WHITE)
				var shoulder := hero.rig.get_bone_global_pose(hero.indices.LeftShoulder)
				var elbow := hero.rig.get_bone_global_pose(hero.indices.LeftForeArm).origin
				min_gap = minf(min_gap,hero.offsets.LeftArm.x-(shoulder.affine_inverse()*elbow).x)
				var foot := hero.rig.get_bone_global_pose(hero.indices.LeftFoot).origin
				low = minf(low,foot.y)
				high = maxf(high,foot.y)
			check(min_gap>1.0 and high-low>5.0,"sleeve / step %d" % i)
		for frame in 45:
			hero.pose(1.0/60,0,false,Color.WHITE)
		var p := Vector2.DOWN*198.0
		tr.ledge = {}
		check(tr.begin(p,Vector2.UP),"climb %d" % i)
		for frame in range(1,69):
			p = tr.advance(p,Vector2.ZERO,1.0/60)
			hero.action = tr.action
			hero.travel = tr.progress
			hero.grip = Vector3(0,138-tr.floor_y,130-p.y)
			hero.pose(1.0/60,0,false,Color.WHITE)
			if frame == 20:
				for side in [-1,1]:
					var hand := hero.rig.get_bone_global_pose(hero.indices.LeftHand if side<0 else hero.indices.RightHand).origin
					check(hand.distance_to(hero.grip+Vector3(side*18,2,0))<5,"grip %d %d" % [i,side])
			if p.y < 145:
				check(tr.floor_y>=137.9,"climb clearance %d" % i)
		check(tr.begin(p,Vector2.UP),"drop %d" % i)
		for frame in 48:
			p = tr.advance(p,Vector2.ZERO,1.0/60)
			if p.length()<145:
				check(tr.floor_y>=137.9,"drop clearance %d" % i)
		check(tr.action.is_empty() and tr.floor_y==0,"drop landed")
		for speed in [0.0,158.0/520,1.0]:
			for frame in 90:
				hero.swim = smoothstep(0,30,frame)
				hero.pose(1.0/60,speed,frame>=60,Color.WHITE)
				if frame>=30:
					var head := hero.rig.get_bone_global_pose(hero.indices.Head).origin
					check(head.y>0.71*h and head.y<0.82*h and hero.emitter().is_finite(),"waterline %d" % i)
			hero.swim = 0.0
			hero.pose(1.0/60,speed,false,Color.WHITE)
			check(hero.rig.get_bone_global_pose(hero.indices.Hips).origin.y<h*0.52,"land reset %d" % i)
		hero.free()
	tr.items.clear()
	tr.items.append({"at":Vector2.ZERO,"top":55.0,"high":false})
	for d in [49,104,155,-49,-104,-155]:
		var p := Vector2(96,d)
		check(tr.begin(p,Vector2.UP),"vault %d" % d)
		for frame in 48:
			p = tr.advance(p,Vector2.ZERO,1.0/60)
			if absf(p.y)<36:
				check(tr.floor_y>77,"branch clearance %d" % d)
		check(p.y*d<0 and tr.action.is_empty(),"vault landed")
	tr.free()
	print("MOTION2 checks ",checks," failures ",failures)
	quit(int(failures>0))
