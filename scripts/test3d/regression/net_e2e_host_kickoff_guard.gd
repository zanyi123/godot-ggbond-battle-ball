## 终局 e2e 的"开赛节拍器"（测试脚手架，只服务 headless 正式路径测试）
## 背景：正式路径（非 sim）没有人点备战面板的「开始比赛」——现有 host 分支那次自动开赛发生在
##       __init 阶段（_match_config 还没被 configure_match 灌入），随后被判为无效；整局因此 0-0。
## 本节点在战场 _ready 之后按固定节拍补一次 _on_prep_match_started（等价真人点开始），
## 再在进入 HALF_TIME 时补一次（等价真人点「继续比赛」），让上下半场都真跑到。
extends Node

const KICKOFF_DELAY := 1.0
const HALF_RESUME_DELAY := 0.6

var _arena: Node = null
var _kicked := false
var _resumed_half := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	GameManager.phase_changed.connect(_on_phase)

func _process(_d: float) -> void:
	if _arena == null or not is_instance_valid(_arena):
		# 战场进场后自动认领（本节点挂在 worker 根，同父下的 BattleArena 之子）
		var p := get_parent()
		if p != null:
			for c in p.get_children():
				if c != null and is_instance_valid(c) and str(c.name).begins_with("BattleArena"):
					_arena = c
					break
		return
	if not _kicked and GameManager.match_phase == GameManager.MatchPhase.PREP:
		_kicked = true
		print("[EMGuard] 补开赛（等价真人点开始）")
		_arena.call("_on_prep_match_started")

func _on_phase(p: int) -> void:
	if p == GameManager.MatchPhase.HALF_TIME:
		call_deferred("_resume_half")

func _resume_half() -> void:
	await get_tree().create_timer(HALF_RESUME_DELAY).timeout
	if _resumed_half:
		return
	_resumed_half = true
	if _arena != null and is_instance_valid(_arena):
		print("[EMGuard] 补中场继续（等价真人点继续比赛）")
		_arena.call("_on_prep_match_started")
