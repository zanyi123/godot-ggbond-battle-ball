extends SceneTree
## Five production skins in the same lighting. Test poses use fixed phases.
const Actor = preload("res://scripts/systems/origin/ranger.gd")
func _initialize():
	call_deferred("run")

func run():
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	stage.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 189
	camera.near = 1
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("233547")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dce9ff")
	env.ambient_light_energy = 0.81
	camera.environment = env
	for a in [-35,140]:
		var sun := DirectionalLight3D.new()
		stage.add_child(sun)
		sun.rotation_degrees = Vector3(-38,a,0)
		sun.light_energy = 1.25
	var roster := []
	for i in range(1,6):
		var hero := Actor.new(i)
		stage.add_child(hero)
		hero.position.x = (i-3)*99
		hero.rotation.y = PI
		roster.append(hero)
	camera.position = Vector3(0,79,385)
	for mode in ["idle","back","run","aim","vault","climb"]:
		camera.size = 320
		for hero in roster:
			hero.rotation.y = {"idle":PI,"back":0.0,"run":2.05,"aim":2.40,"vault":1.75,"climb":1.86}[mode]
			for f in 36:
				hero.phase = 0.30
				hero.action = mode if mode in ["vault","climb"] else ""
				hero.travel = 0.39
				hero.pose(1.0/60,float(mode=="run"),mode=="aim",Color.CYAN)
		for f in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("user://rig_"+mode+".png")
	quit()
