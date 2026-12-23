extends Node

## 离屏截图夹具（仅用于自动验收；不把窗口放到桌面上）
## 2026-12-22

func _ready() -> void:
	# 把窗口挪到屏幕外并取消聚焦，避免占用桌面/抢焦点
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	DisplayServer.window_set_position(Vector2i(-6000, -6000))
	DisplayServer.window_set_size(Vector2i(1440, 900))
	var venue = load("res://scenes/venue/arena_venue.tscn").instantiate()
	venue.name = "Venue"
	add_child(venue)
