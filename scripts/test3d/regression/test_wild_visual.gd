extends SceneTree
## --headless -s res://scripts/test3d/regression/test_wild_visual.gd
## 去掉 --headless 在 user:// 下另存每种兽的蓄力及攻击抓帧。
const Beast = preload("res://scripts/systems/origin/beasts.gd")
const F = preload("res://scripts/systems/origin/forms.gd")

class Field:
	var sites: Array[Dictionary] = []
	var target := {}
	var elapsed := 1.0
	var firing := false

class Slope:
	func level(p: Vector2) -> float:
		return p.y*0.08

var passes := 0
var failures := 0
var stage := Node3D.new()
var field := Field.new()
var land := Slope.new()
var fx
var units := {}
var graphics := false

func check(ok: bool, msg: String):
	if ok:
		passes += 1
	else:
		failures += 1
		printerr("FAIL ",msg)

func _initialize():
	call_deferred("run")

func advance(phase: String, u: float, count:=1):
	var site: Dictionary = field.sites[0]
	site.phase = phase
	site.progress = u
	if phase=="attack":
		if site.key in ["金刚","雷火"]:
			site.pos = site.start.lerp(site.aim,u)
		elif site.key=="梦幻" and u>=0.5:
			site.pos = site.aim
	for i in count:
		field.elapsed += 1.0/60
		fx.tick(1.0/60,field,land,site.aim,units)

func shot(file: String):
	if graphics:
		for i in 3:
			await process_frame
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png("user://"+file+".png")==OK,"截图")

func run():
	var script = load("res://scripts/systems/origin/wild_visual.gd")
	if not script:
		quit(1)
		return
	graphics = DisplayServer.get_name() != "headless"
	root.add_child(stage)
	fx = script.new()
	stage.add_child(fx)
	if graphics:
		var camera := Camera3D.new()
		stage.add_child(camera)
		camera.position = Vector3(258,225,446)
		camera.look_at(Vector3(0,50,140))
		camera.fov = 53
		camera.current = true
		var sun := DirectionalLight3D.new()
		sun.shadow_enabled = true
		sun.rotation_degrees = Vector3(-42,26,0)
		stage.add_child(sun)
		F.part(stage,"box",Vector3(0,-3,0),Vector3(3000,3,3000),"729478",Vector3(-rad_to_deg(atan(0.08)),0,0))
		print("Frames: ",OS.get_user_data_dir())
	for index in Beast.MODEL_MAP.size():
		var key: String = Beast.MODEL_MAP.keys()[index]
		var pet := Beast.new(key)
		units[key] = pet
		stage.add_child(pet)
		var site := {"id":key,"key":key,"present":true,"at":Vector2.ZERO,
			"pos":Vector2.ZERO,"facing":0.0,"start":Vector2.ZERO,"aim":Vector2(0,260),
			"hp":100.0,"max_hp":100.0,"color":pet.light,"skill":{"radius":86.0}}
		field.sites.assign([site])
		field.target = {}
		advance("idle",0.0,5)
		check(pet.visible and not fx.warning.visible,key+" 待机")
		var baseline: Vector3 = pet.head.position
		for i in 20:
			site.pos.y += 1.0
			advance("walk",0.1*i/2)
		check(pet.position.z==20.0 and pet.position.y>0.0,key+" 地面跟随")
		check(pet.legs[0].position != pet.legs[2].position,key+" 四足分离")
		field.target = site
		site.start = site.pos
		advance("windup",0.82,7)
		check(fx.warning.visible and fx.warning.mesh != null,key+" 范围预警")
		check(not pet.head.position.is_equal_approx(baseline),key+" 蓄力")
		await shot("warn"+str(index))
		advance("attack",0.48)
		check(fx.warning.visible,key+" 结算前持续预警")
		if key=="雷火":
			check(pet.contact_point().y > 120.0,key+" 扑击离地")
		await shot("attack"+str(index))
		advance("attack",1.0)
		advance("recover",0.19)
		check(not fx.warning.visible,key+" 判定结束收圈")
		await shot("impact"+str(index))
		field.firing = true
		site.hp -= 5
		advance("recover",0.8)
		check(pet.contact_point().is_finite(),key+" 受击")
		field.firing = false
		field.target = {}
		site.present = false
		advance("hidden",0.0)
		check(not pet.visible and not fx.warning.visible,key+" 退场清理")
		units.clear()
		pet.free()
	live_test()
	print("WILD VISUAL ",passes," passed / ",failures," failed")
	quit(int(failures>0))

func live_test():
	# 与真实野外控制器联动，预警采用判定字段，跨阶段不能滞留。
	var rules = load("res://scripts/systems/origin/range.gd").new()
	var data = root.get_node("DataManager")
	var seen := {}
	for key in Beast.MODEL_MAP:
		rules.setup(data.elements,data.spirits,{},-1)
		for site in rules.sites:
			if site.key!=key:
				continue
			var pet := Beast.new(key)
			units[site.id] = pet
			stage.add_child(pet)
			var p: Vector2 = site.at+Vector2(0,360)
			var lock := true
			var visible_frames := 0
			var hurt := false
			var hit := false
			for i in 180:
				rules.tick(1.0/60,p,i==0)
				fx.tick(1.0/60,rules,land,p,units)
				if site.phase in ["windup","attack"]:
					visible_frames += 1
					lock = lock and fx.warning.visible and fx.marker_end==site.aim and fx.marker_radius==site.skill.radius
				else:
					lock = lock and not fx.warning.visible
				hurt = hurt or pet.flinch>0
				hit = hit or rules.impact>0
				if site.phase=="recover":
					break
			check(hurt and hit,key+" 命中、受击")
			check(lock and visible_frames>55,key+" 判定同步")
			rules.tick(0.05,site.at+Vector2(0,1300),false)
			fx.tick(0.05,rules,land,p,units)
			check(rules.target.is_empty() and not fx.warning.visible and fx.used==0,key+" 脱战清场")
			pet.free()
			units.clear()
			seen[key] = true
			break
	check(seen.size()==6,"六种源兽均有数据")
