extends RefCounted
## 元灵系统中源地条目的共享数据源。沿用原有物种 ID，不向比赛技能池注入野外招式。
const PATH := "res://data/spirits/origin_beasts.json"

static func all() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	var elements = JSON.parse_string(FileAccess.get_file_as_string("res://data/spirits/elements.json"))
	if not data is Dictionary or not elements is Dictionary:
		push_error("源兽或元素数据无法解析")
		return result
	for entry in data.beasts:
		entry.total = 2 * int(elements.element_encounter_rate.get(entry.key,0))
		result.append(entry)
	return result

static func counts(records: Dictionary) -> Dictionary:
	var result := {}
	for entry in all():
		var count := 0
		for index in entry.total:
			if records.get(entry.id+"_"+str(index))==entry.id:
				count += 1
		result[entry.id] = count
	return result
