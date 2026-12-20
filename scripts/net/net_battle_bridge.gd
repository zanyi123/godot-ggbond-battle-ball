## 工单01 S5-1 · 战斗↔会话桥（host 权威出向 / guest 侧应用）
## host：20Hz 采集比分/阶段/时间/球员与球位置 → session.push_snapshot（ch1 unreliable）；
##        比赛结束由 battle_manager._on_sim_match_ended 调 session.end_match（桥只管快照）。
## guest：本类提供 apply_guest(gm, snap) 把快照写进 game_manager（阶段/计时/比分）；
##        guest 的 game_manager._process 已被 S5-3 门禁禁本地推进。
## 单机零影响：attach 仅在 NetManager.active 且 host 侧被 battle_manager 调用。
class_name NetBattleBridge
extends RefCounted

const SNAP_INTERVAL_S := 0.05   # 20Hz（S0.1 快照下行 ≥20Hz）

var session: NetSession = null
var bm: Node = null             # battle_manager（鸭子类型，避免循环引用）
var _acc: float = 0.0
var _frame: int = 0

func attach(battle_manager: Node, net_session: NetSession) -> void:
	bm = battle_manager
	session = net_session
	_acc = 0.0

## host 每帧驱动（battle_manager._process 调用）
func tick(delta: float) -> void:
	if session == null or bm == null:
		return
	_acc += delta
	if _acc < SNAP_INTERVAL_S:
		return
	_acc = 0.0
	session.push_snapshot(gather())

## 采集权威快照（最小集：比分/阶段/时间/球员位/球位；控制状态与事件=下一批）
func gather() -> Dictionary:
	var gm := GameManager
	var players: Array = []
	for p in (bm.team_a_players + bm.team_b_players):
		if p != null and is_instance_valid(p):
			players.append({
				"id": p.get_instance_id(),
				"pos": [p.global_position.x, p.global_position.y],
				"facing": [p.facing_direction.x, p.facing_direction.y],
				"energy": float(p.get("spirit_energy")) if p.get("spirit_energy") != null else 0.0,
				"energy_max": float(p.get("max_spirit_energy")) if p.get("max_spirit_energy") != null else 0.0,
			})
	var ball: Dictionary = {}
	var b: Node2D = bm.ball_node
	if b != null and is_instance_valid(b):
		ball = {"pos": [b.global_position.x, b.global_position.y]}
	_frame += 1
	var phase_names: Array = gm.MatchPhase.keys()
	return NetSchema.make_snapshot(_frame, str(phase_names[int(gm.match_phase)]), gm.match_time, {"A": gm.score_team_a, "B": gm.score_team_b}, players, ball, [])

## guest 侧：把快照写进本端 game_manager（阶段/计时/比分跟随 host；本地推进已被门禁禁用）
static func apply_guest(gm: Node, snap: Dictionary) -> void:
	var names: Array = gm.MatchPhase.keys()
	var idx: int = names.find(str(snap.get("phase", "")))
	# ★ 2026-11-01 修（主人实测：AB 双号进房都准备后 "双方不同步"）：
	#   原实现直接 `gm.match_phase = idx`，**绕过了 GameManager._set_phase()**，
	#   而全项目只有 _set_phase() 会 phase_changed.emit（game_manager.gd:112-115）→
	#   探针实测 phase 写进去了(0→2→4)但 phase_changed 计数 = 0
	#   → guest 端所有"只在 _on_phase_changed 里做的事"（中场/结算/输入锁/UI 切换）一件都不执行，
	#     而 host 端照常执行 = 两端流程与画面各走各的。
	#   修法：只在阶段**变化**时调 GameManager 自己的切换入口，让信号由它统一发；
	#         不动协议、不新增信号、不碰 host 路径（单次切换=单次 emit，无重复触发）。
	if idx >= 0 and idx != int(gm.match_phase):
		gm.call("_set_phase", idx)
	# ★ 2026-11-01 修（真双开实测：guest 计分板不走秒，卡在 05:00）：
	#   guest 的 GameManager._process 被 S5-3 门禁禁了（game_manager.gd:70-72），
	#   而 battle_hud 的计时/比分只监听 match_time_updated / score_updated 两个信号——
	#   这两个信号只有 _process 里才会 emit → guest 端 HUD 数值永远停在初始值。
	#   修法：由快照写入时补发信号（只在值变化时发，避免每帧无意义广播）。
	var new_time := float(snap.get("match_time", 0.0))
	if not is_equal_approx(new_time, float(gm.match_time)):
		gm.match_time = new_time
		gm.match_time_updated.emit(new_time)
	var score: Dictionary = snap.get("score", {})
	var sa := int(score.get("A", 0))
	var sb := int(score.get("B", 0))
	if sa != int(gm.score_team_a):
		gm.score_team_a = sa
		gm.score_updated.emit("a", sa)
	if sb != int(gm.score_team_b):
		gm.score_team_b = sb
		gm.score_updated.emit("b", sb)

## ── S5-2 host 远端指令驱动 ──
var _latest_cmd: Dictionary = {}   # peer_id -> {move, skill_slot}

func bind_commands() -> void:
	if session != null:
		session.input_command_received.connect(_on_cmd)

var cmd_rx_count: int = 0
var last_cmd_peer: int = 0
var last_cmd_move: String = ""
var last_cmd_raw: String = ""
var last_lookup_peer: int = 0

func _on_cmd(cmd: Dictionary) -> void:
	cmd_rx_count += 1
	last_cmd_peer = int(cmd.get("peer_id", 0))
	last_cmd_move = str(cmd.get("move", "MISSING"))
	last_cmd_raw = str(cmd)
	_latest_cmd[int(cmd.get("peer_id", 0))] = {
		"move": cmd.get("move", Vector2.ZERO),
		"skill_slot": int(cmd.get("skill_slot", -1)),
		"target_id": int(cmd.get("target_id", -1)),
		"aim_dir": cmd.get("aim_dir", null),
		"throw_power": float(cmd.get("throw_power", 0.0)),
		"ts": Time.get_ticks_msec(),
	}

## host 每帧：按 config roster 的 peer→球员映射应用远端移动指令（AI 接口同构=直接设 velocity）
var apply_writes: int = 0
var guest_player_x0: float = -1.0
var guest_player_dx: float = 0.0
var remote_throws: int = 0      # guest 上报的投球次数（host 侧执行计数）

func apply_remote(delta: float) -> void:
	if bm == null or session == null:
		return
	# 队列轮询消费（信号连接在 arena 树内静默失效已实证——快照同款，直读直喂）
	while not session.cmd_queue.is_empty():
		_on_cmd(session.cmd_queue.pop_front())
	var cfg: Dictionary = bm._match_config
	for roster_key in ["roster_a", "roster_b"]:
		var team_players: Array = bm.team_a_players if roster_key == "roster_a" else bm.team_b_players
		var roster: Array = cfg.get(roster_key, [])
		for i in team_players.size():
			if i >= roster.size():
				break
			var pid := int((roster[i] as Dictionary).get("peer_id", 0))
			last_lookup_peer = pid
			if pid == 1:
				continue   # host 本机球员走本地输入，不抢占
			var pl: Node2D = team_players[i]
			if pl == null or not is_instance_valid(pl):
				continue
			var cmd: Dictionary = _latest_cmd.get(pid, {})
			var mv: Vector2 = cmd.get("move", Vector2.ZERO)
			# 指令保活超时 0.5s=松键（guest 侧变化触发式不发包，靠超时归零停走）
			if cmd.has("ts") and Time.get_ticks_msec() - int(cmd.get("ts", 0)) > 500:
				mv = Vector2.ZERO
			pl.velocity = mv * float(pl.get("speed") if pl.get("speed") != null else 300.0)
			# W2 鼠标引导朝向：guest 上行 aim_dir（下方既有投球/瞄准消费段统一处理，不在此重复）
			if mv != Vector2.ZERO:
				apply_writes += 1
				if guest_player_x0 < 0.0:
					guest_player_x0 = pl.global_position.x
				guest_player_dx = pl.global_position.x - guest_player_x0
			# ★ 2026-11-01 扩（主人实机：guest 投球/瞄准/切人全部失效）：
			#   把 guest 上报的投球意图在 host 权威端执行（球物理只在 host 跑，guest 只报意图）。
			if cmd.has("aim_dir") and cmd.get("aim_dir") != null:
				var aim: Vector2 = cmd.get("aim_dir")
				# W2 鼠标引导朝向：持续语义（每次上行都更新 facing，与单机 update_aim_from_mouse 同字段）
				if aim.length() > 0.01:
					pl.facing_direction = aim.normalized()
				var pw: float = float(cmd.get("throw_power", 0.0))
				if float(pw) > 0.0 and bm != null:
					bm.call("apply_remote_throw", pl, aim.normalized(), pw)
					remote_throws += 1
				cmd.erase("aim_dir")   # 投球意图只触发一次；朝向随每包持续更新

## ── S5-2 guest 快照驱动渲染（副本模式：本地节点被快照按序钉位）──
var latest_snap: Dictionary = {}
var _snap_dirty := false

## 直接喂入（worker/宿主收到快照即转发，绕开跨对象信号连接玄学）
func on_snap(snap: Dictionary) -> void:
	latest_snap = snap
	last_snap_frame = int(snap.get("frame", -1))
	_snap_dirty = true
	_bind_rx += 1

func bind_snapshots() -> void:
	if session != null:
		session.snapshot_received.connect(func(snap: Dictionary):
			latest_snap = snap
			last_snap_frame = int(snap.get("frame", -1))
			_snap_dirty = true
			_bind_rx += 1)

## guest 每帧：把最新快照按序写进本端场景节点（位置+球），并喂 game_manager（阶段/比分）
var apply_calls: int = 0
var _bind_rx: int = 0
var last_snap_frame: int = -1
var last_b0_pos: String = ""

func apply_snapshot_to_scene(delta: float) -> void:
	apply_calls += 1
	# 惰性绑定：arena 就绪时 NetManager.session 可能瞬时不可见（双实例/时序疑点），每帧查到即绑
	if session == null and NetManager.session != null:
		session = NetManager.session
		bind_snapshots()
	if bm == null or latest_snap.is_empty():
		return
	last_snap_frame = int(latest_snap.get("frame", -1))
	var players: Array = latest_snap.get("players", [])
	var all: Array = bm.team_a_players + bm.team_b_players
	for i in mini(players.size(), all.size()):
		var rec: Dictionary = players[i]
		var pos: Array = rec.get("pos", [0, 0])
		var pl: Node2D = all[i]
		if pl != null and is_instance_valid(pl):
			pl.global_position = Vector2(float(pos[0]), float(pos[1]))
			pl.velocity = Vector2.ZERO
			var fc: Array = rec.get("facing", [])
			if fc.size() == 2:
				pl.facing_direction = Vector2(float(fc[0]), float(fc[1]))
			var en: float = float(rec.get("energy", -1.0))
			if en >= 0.0:
				pl.set("spirit_energy", en)
	apply_guest(GameManager, latest_snap)   # 工单01 主人实测反馈：guest 比分/阶段/计时跟随 host 快照
	var all2: Array = bm.team_a_players + bm.team_b_players
	if all2.size() > 1 and players.size() > 1:
		var b0: Node2D = all2[players.size() - 1]
		if b0 != null and is_instance_valid(b0):
			last_b0_pos = "%.1f,%.1f" % [b0.global_position.x, b0.global_position.y]
	var b: Dictionary = latest_snap.get("ball", {})
	var bpos: Array = b.get("pos", [])
	var ball: Node2D = bm.ball_node
	if bpos.size() == 2 and ball != null and is_instance_valid(ball):
		ball.global_position = Vector2(float(bpos[0]), float(bpos[1]))
		if ball.get("is_active") != null:
			ball.set("is_active", false)   # guest 端球不被本地物理带走（纯渲染）
	_snap_dirty = false
