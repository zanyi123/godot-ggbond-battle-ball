extends SceneTree
## 独立构建，不加载玩家存档，不启动战斗。
var failures := 0
var checks := 0

func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		printerr("Habitat FAIL ",label)

func _initialize():
	call_deferred("run")

func run():
	var data = root.get_node("DataManager")
	var field = load("res://scripts/systems/origin/range.gd").new()
	field.setup(data.elements,data.spirits,{},-1)
	var land = load("res://scripts/systems/origin/landscape.gd").new()
	root.add_child(land)
	land.build(field)
	var traversal = load("res://scripts/systems/origin/traversal.gd").new()
	root.add_child(traversal)
	traversal.build(land,field)
	var types := {}
	var covered := {}
	for patch in land.habitats.patches:
		var p: Vector2 = patch.center
		check(land.surface(p)==patch.kind and field.walkable(p),str(p))
		types[patch.kind] = true
		covered[patch.site] = true
		for i in 16:
			var ray: Vector2 = Vector2.from_angle(i*TAU/16.0)*patch.axes
			var inner: Vector2 = p+(ray*0.8).rotated(patch.angle)
			check(land.surface(inner)==patch.kind and field.bank(inner)>0 and not field.bridge(inner),str(inner))
			check(land.surface(p+(ray*1.2).rotated(patch.angle))!=patch.kind,"outside "+str(p))
	for kind in ["lava","fire","ice","snow","mud","grass","magnet","void"]:
		check(types.has(kind),kind)
	for site in field.sites:
		check(covered.has(site.id) and land.surface(site.at)=="" and field.walkable(site.at),site.id)
	for item in traversal.items:
		check(land.surface(item.at)=="","traversal")
	for z in field.BRIDGES:
		check(land.surface(Vector2(field.river(z),z))=="","bridge")
	check(land.surface(field.START)=="","spawn")
	print("Habitat ",checks-failures,"/",checks," areas=",land.habitats.patches.size()," sites=",covered.size()," obstacles=",traversal.items.size())
	traversal.free()
	land.free()
	quit(0 if failures==0 else 1)
