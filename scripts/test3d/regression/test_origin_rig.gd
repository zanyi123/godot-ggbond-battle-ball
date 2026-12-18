extends SceneTree
## --headless -s res://scripts/test3d/regression/test_origin_rig.gd
var failed := 0
var checks := 0

func _initialize():
	call_deferred("run")

func check(ok: bool, msg: String):
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL ",msg)

func run():
	var actor = load("res://scripts/systems/origin/ranger.gd")
	for i in range(1,6):
		var path := "res://assets/origin/ranger_%d.scn" % i
		check(ResourceLoader.exists(path), path)
		if not ResourceLoader.exists(path):
			continue
		var hero = actor.new(i)
		root.add_child(hero)
		await process_frame
		check(hero.rig.get_bone_count()==33, "骨架 %d" % i)
		var model = hero.rig.find_children("*","MeshInstance3D",true,false).filter(func(n):return n.skin!=null)[0]
		var arrays = model.mesh.surface_get_arrays(0)
		var n: int = arrays[Mesh.ARRAY_VERTEX].size()
		var weights = arrays[Mesh.ARRAY_WEIGHTS]
		check(n>30000 and weights.size()==4*n, "高模及蒙皮")
		var ok := true
		for j in n:
			var sum := 0.0
			for k in 4:
				sum += weights[j*4+k]
			if absf(sum-1.0)>0.001:
				ok=false
				break
		check(ok, "权重归一")
		var before: Vector3 = hero.wrist.global_position
		for f in 36:
			hero.pose(1.0/60,0.0,true,Color.CYAN)
		await process_frame
		await process_frame
		check(hero.wrist.global_position.z < before.z-15, "释放点前移 "+str(i))
		print("RIG ",i," ",n," ",before," -> ",hero.wrist.global_position)
		hero.free()
	print("RIG checks ", checks, " failures ",failed)
	quit(int(failed>0))
