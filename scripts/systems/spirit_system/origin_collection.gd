extends RefCounted
## 仅存点位 ID -> 物种 ID，名称、外观和技能从 origin_catalog 读取。
## 旧档在首次捕捉时并入元灵系统，打开图鉴不改写玩家存档。
const FIELD := "origin_captures"
const GROUP := "spirit_system"

static func load_records(save: Node) -> Dictionary:
	var data: Dictionary = save.save_data
	var saved = data.get(GROUP,{})
	var entries = saved.get(FIELD,null) if saved is Dictionary else null
	if not entries is Dictionary:
		entries = data.get(FIELD,{})
	return entries.duplicate(true) if entries is Dictionary else {}

static func store_records(save: Node, records: Dictionary) -> void:
	var system = save.save_data.get(GROUP,{})
	if not system is Dictionary:
		system = {}
	system[FIELD] = records.duplicate(true)
	save.save_data[GROUP] = system
	save.save_slot()
