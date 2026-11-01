## 大厅→开赛→切场景全链测试 · 实现层（挂 root 幸存 change_scene）
extends Node

func _ready() -> void:
	_run()

func _run() -> void:
	var ui: Control = (load("res://scripts/ui/net_lobby_ui.gd") as GDScript).new()
	add_child(ui)
	await get_tree().process_frame
	await get_tree().process_frame
	var pass_n := 0
	var fail_n := 0

	if NetManager.create_room(NetSchema.MP_1V1, "房主", 19601): pass_n += 1
	else: fail_n += 1
	print(("✅" if fail_n == 0 else "❌"), " L1: 建房（MP_1V1）")
	var s: NetSession = NetManager.session
	s.t_match_wait = 2.0; s.t_pick = 0.2; s.t_load = 0.1; s.t_heartbeat = 0.2

	s._assign_slot(999, "客人")
	s._set_ready(1, true)
	s._set_ready(999, true)
	ui._refresh_slots(s._room_dict())
	await get_tree().process_frame
	if s._slots.size() == 2: pass_n += 1
	else: fail_n += 1
	print(("✅" if s._slots.size() == 2 else "❌"), " L2: 满员双就绪（slots=%d）" % s._slots.size())

	var btn: Button = ui._btn_start
	if btn != null and not btn.disabled: pass_n += 1
	else: fail_n += 1
	print(("✅" if btn != null and not btn.disabled else "❌"), " L3: 开始按钮 host 可点")
	s.lobby_start()
	await get_tree().process_frame
	if s.phase == NetSchema.PHASE_PICKING: pass_n += 1
	else: fail_n += 1
	print(("✅" if s.phase == NetSchema.PHASE_PICKING else "❌"), " L4: lobby_start 立即过门（phase=%s）" % s.phase)

	var deadline := 8.0
	while s.phase != NetSchema.PHASE_IN_MATCH and deadline > 0.0:
		await get_tree().create_timer(0.1).timeout
		deadline -= 0.1
	if s.phase == NetSchema.PHASE_IN_MATCH: pass_n += 1
	else: fail_n += 1
	print(("✅" if s.phase == NetSchema.PHASE_IN_MATCH else "❌"), " L5: 自动流转到 IN_MATCH")
	deadline = 5.0
	var cur := ""
	while deadline > 0.0:
		await get_tree().create_timer(0.2).timeout
		deadline -= 0.2
		var cs := get_tree().current_scene
		cur = cs.scene_file_path if cs != null else ""
		if cur == "res://scenes/battle/battle_arena.tscn":
			break
	if cur == "res://scenes/battle/battle_arena.tscn": pass_n += 1
	else: fail_n += 1
	print(("✅" if cur == "res://scenes/battle/battle_arena.tscn" else "❌"), " L6: deferred 切场景到战场（cur=%s）" % cur)
	await get_tree().create_timer(1.0).timeout

	# ══ L7（2026-10-31 断点B 验收）：开赛后大厅层必须退场 ══
	# 大厅层由战场 _ready 的 call_deferred 销毁 → 给两帧让它落地，否则读到"还没死"会误报
	await get_tree().process_frame
	await get_tree().process_frame
	var ui_alive: bool = is_instance_valid(ui) and ui.is_inside_tree()
	if not ui_alive: pass_n += 1
	else: fail_n += 1
	print(("✅" if not ui_alive else "❌"), " L7: 大厅层已退场（is_inside_tree=%s）" % str(ui_alive))

	print("
========== 结果：%d/%d PASS ==========" % [pass_n, pass_n + fail_n])
	get_tree().quit(0 if fail_n == 0 else 1)
