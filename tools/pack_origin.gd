extends SceneTree
## Convert the local GLBs from rig_origin.py to portable Godot scenes.
func _initialize():
	var folder := "res://assets/origin/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	for i in range(1,6):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var src := "res://.godot/origin-skins/ranger_%d.glb" % i
		if doc.append_from_file(src,state)!=OK:
			quit(1)
			return
		var node := doc.generate_scene(state)
		var skel: Skeleton3D = node.find_children("*","Skeleton3D",true,false)[0]
		var mesh: MeshInstance3D = node.find_children("*","MeshInstance3D",true,false)[0]
		print(i," ",skel.get_bone_count()," ",mesh.mesh.get_aabb()," ",skel.get_bone_name(0))
		var scene := PackedScene.new()
		var path := folder+"ranger_%d.scn"%i
		if skel.get_bone_count()!=33 or scene.pack(node)!=OK or ResourceSaver.save(scene,path,ResourceSaver.FLAG_COMPRESS|ResourceSaver.FLAG_BUNDLE_RESOURCES)!=OK:
			quit(1)
			return
		node.free()
	quit()
