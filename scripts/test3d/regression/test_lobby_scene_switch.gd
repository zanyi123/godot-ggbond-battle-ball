## 大厅→开赛→切场景全链测试 · 引导层（当前场景会被 change_scene 释放，
## 测试逻辑必须挂 root 才能幸存——10-31 实测教训）
extends Node

func _ready() -> void:
	var probe := Node.new()
	probe.name = "LobbySwitchProbe"
	probe.set_script(load("res://scripts/test3d/regression/test_lobby_scene_switch_impl.gd"))
	get_tree().root.add_child.call_deferred(probe)
