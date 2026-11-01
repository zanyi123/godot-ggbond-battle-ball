## 工单03 · 账号真机链路套件（需 PocketBase 已跑于 PB_BASE_URL；否则输出连接错误非套件错）
## 全链：大厅实例化→开账号面板→真实按钮 pressed→注册→自动登录→登出→回游客。
## 运行：godot --headless --path . res://scenes/test/test_account_ui_live.tscn（exit 0=全绿）
extends Node

var _results: Dictionary = {}

func _ready() -> void:
	_run()

func _poll_until(cond: Callable, timeout_s: float) -> bool:
	var t := 0.0
	while t < timeout_s:
		await get_tree().create_timer(0.2).timeout
		t += 0.2
		if cond.call():
			return true
	return cond.call()

func _run() -> void:
	var ui: Control = (load("res://scripts/ui/net_lobby_ui.gd") as GDScript).new()
	add_child(ui)
	await get_tree().process_frame
	ui._on_open_account()
	await get_tree().process_frame
	var pass_n := 0
	var fail_n := 0

	# U1 面板与字段在位
	var title_text: String = ""
	for c in ui._account_panel.get_children():
		title_text = _first_label_text(c)
		if title_text != "":
			break
	var ok_panel: bool = ui._account_panel != null and ui._account_panel.visible and ui._acc_em != null and ui._acc_pw != null and ui._acc_nk != null and ui._acc_msg != null and title_text.contains("v2")
	if ok_panel: pass_n += 1
	else: fail_n += 1
	print("✅" if ok_panel else "❌", " U1: 面板装配+版本戳 v2（title=%s）" % title_text)

	# U2 真实按钮信号触发注册（唯一性邮箱防重）
	var reg_btn := _find_button(ui._account_panel, "注册")
	var login_btn := _find_button(ui._account_panel, "登录")
	var logout_btn := _find_button(ui._account_panel, "登出")
	if reg_btn != null: pass_n += 1
	else: fail_n += 1
	print("✅" if reg_btn != null else "❌", " U2: 三按钮装配在位（注册=%s 登录=%s 登出=%s）" % [str(reg_btn != null), str(login_btn != null), str(logout_btn != null)])

	ui._acc_em.text = "live_%d@test.local" % Time.get_ticks_msec()
	ui._acc_pw.text = "test12345"
	ui._acc_nk.text = "实测员"
	var before_state: String = AccountManager.state
	reg_btn.pressed.emit()
	var got := await _poll_until(func(): return ui._acc_msg.text != "注册中…", 15.0)
	var reg_msg: String = ui._acc_msg.text
	if got and reg_msg.contains("登录成功"): pass_n += 1
	else: fail_n += 1
	print(("✅" if got and reg_msg.contains("登录成功") else "❌"), " U3: 注册→自动登录（msg=%s | state=%s→%s | last_http=%s）" % [reg_msg, before_state, AccountManager.state, str(AccountManager.last_http)])

	# U4 登录态：非游客+昵称=注册昵称
	if not AccountManager.is_guest() and AccountManager.get_nickname() == "实测员": pass_n += 1
	else: fail_n += 1
	print(("✅" if not AccountManager.is_guest() else "❌"), " U4: 登录态身份（nickname=%s is_guest=%s）" % [AccountManager.get_nickname(), str(AccountManager.is_guest())])

	# U5 登出回游客
	logout_btn.pressed.emit()
	await get_tree().process_frame
	if AccountManager.is_guest(): pass_n += 1
	else: fail_n += 1
	print(("✅" if AccountManager.is_guest() else "❌"), " U5: 登出回游客")

	print("\n========== 结果：%d/%d PASS ==========" % [pass_n, pass_n + fail_n])
	var f := FileAccess.open("res://sim_results/account_live.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"pass": pass_n, "fail": fail_n, "reg_msg": reg_msg}))
	f.close()
	get_tree().quit(0 if fail_n == 0 else 1)

func _first_label_text(n: Node) -> String:
	if n is Label:
		return str((n as Label).text)
	for c in n.get_children():
		var r := _first_label_text(c)
		if r != "":
			return r
	return ""

func _find_button(root: Node, text: String) -> Button:
	for c in root.get_children():
		if c is Button and str((c as Button).text) == text:
			return c
		var deep := _find_button(c, text)
		if deep != null:
			return deep
	return null
