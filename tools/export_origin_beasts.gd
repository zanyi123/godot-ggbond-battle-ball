extends SceneTree
## 独立静态展示件，动态源兽由同一 MODEL_MAP 在场景中组装。
const Beast = preload("res://scripts/systems/origin/beasts.gd")
const OUTPUT := "res://建模素材库/3D模型素材/源地/"
const REPORT := "res://美术规划/源地实机/模型探针.md"

func _initialize():
	call_deferred("run")

func run():
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(REPORT.get_base_dir()))
	var report := FileAccess.open(REPORT,FileAccess.WRITE)
	report.store_line("# 源地 · GLB 导出与回读")
	report.store_line("\n模型目录 `"+OUTPUT+"`。脚本 `tools/export_origin_beasts.gd`。运行期注册表 `scripts/systems/origin/beasts.gd` 的 MODEL_MAP。")
	report.store_line("\n以下为无骨骼的静态展示件，保留材质和分件。场景中头、尾、四肢与光效由脚本实时驱动。")
	report.store_line("\n|源兽|原数据键|GLB|网格实例|回读实例|字节|")
	report.store_line("|---|---|---|---:|---:|---:|")
	var passed := 0
	for key in Beast.MODEL_MAP:
		var model = Beast.new(key)
		var title: String = Beast.MODEL_MAP[key][0]
		model.name = title
		root.add_child(model)
		model.animate(1.0,0.0)
		var path := OUTPUT+title+".glb"
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var count := model.find_children("*","MeshInstance3D",true,false).size()
		var err := doc.append_from_scene(model,state)
		if err==OK:
			err = doc.write_to_filesystem(state,path)
		model.free()
		var loader := GLTFDocument.new()
		var check := GLTFState.new()
		if err==OK:
			err = loader.append_from_file(path,check)
		if err!=OK:
			printerr(title,error_string(err))
			continue
		var rebuilt := loader.generate_scene(check)
		var parts := rebuilt.find_children("*","MeshInstance3D",true,false)
		var valid := parts.size()==count and count>0
		for mesh in parts:
			valid = valid and mesh.mesh!=null and mesh.get_active_material(0)!=null
		print(title," ",count," => ",parts.size()," material=",valid)
		report.store_line("|%s|%s|%s|%d|%d|%d|" % [title,key,path.get_file(),count,parts.size(),FileAccess.get_file_as_bytes(path).size()])
		passed += int(valid)
		rebuilt.free()
	report.store_line("\n网格数量一致且材质完整的模型共 %d / 6 只。美术效果待实机终验。" % passed)
	report.close()
	print("GLB ",passed," / 6")
	quit(int(passed != 6))
