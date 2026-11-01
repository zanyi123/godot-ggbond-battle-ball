## 工单01 S0.3 NetManager（autoload）· 联机总开关 + 本端会话生命周期
## 纪律（R2 回退底线）：active=false 时一切联机路径不得触碰单机行为；
## 单机旧代码只允许通过 `NetManager.active` 判定走联机分支。
## UI/游戏层经本类拿 session（信号直连 NetSession），不在各处自建连接。
extends Node

## 会话引用变更（建房/入房/离开后发一次；UI 重绑信号用）
signal session_changed

var active: bool = false
var session: NetSession = null

func create_room(room_mode: String, player_name: String, port: int = NetSchema.PORT_GAME) -> bool:
	_end_session()
	var s := NetSession.new(true, player_name)
	if not s.create_room(room_mode, port):
		return false
	session = s
	active = true
	session_changed.emit()
	return true

func join_room(host_ip: String, player_name: String, port: int = NetSchema.PORT_GAME) -> bool:
	_end_session()
	var s := NetSession.new(false, player_name)
	if not s.join_room(host_ip, port, player_name):
		return false
	session = s
	active = true
	session_changed.emit()
	return true

func leave() -> void:
	_end_session()

func _end_session() -> void:
	if session != null:
		session.leave()
		session = null
	active = false
	session_changed.emit()

var _last_phase: String = ""

func _process(delta: float) -> void:
	if session != null:
		session.update(delta)
		# 工单01 主人实测反馈：比赛结束 30s 回 LOBBY 后双方仍停在战场——检测跃迁切回主菜单
		if session.phase != _last_phase:
			if _last_phase == NetSchema.PHASE_RESULTS and session.phase == NetSchema.PHASE_LOBBY:
				var cs := get_tree().current_scene
				if cs != null and cs.scene_file_path == "res://scenes/battle/battle_arena.tscn":
					print("[Net] 比赛结束回大厅：切回主菜单")
					get_tree().change_scene_to_file.call_deferred("res://scenes/main/main_menu.tscn")
			_last_phase = session.phase

# ── 便捷转发（UI 层用，勿在多处直捅 session 内部） ──
func local_peer_id() -> int:
	return session.local_peer_id() if session != null else 0

func local_slot() -> Dictionary:
	return session.local_slot() if session != null else {}

func room_dict() -> Dictionary:
	return session._room_dict() if session != null else {}
