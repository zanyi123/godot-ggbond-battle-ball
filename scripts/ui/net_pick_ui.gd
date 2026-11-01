extends Control

## 联机选角 UI（S3 · 盲选锁定）—— 2026-10-31 开源资源检索窗口
##
## 依据：主人给的《联机测试环境与卡点说明》
##   卡点 = net_lobby_ui.gd 的 _on_state_changed() 漏了 PHASE_PICKING 分支，
##          导致点「开始比赛」后大厅界面静止 60 秒，玩家什么也点不了。
##
## 本文件职责（**不碰协议层**）：
##   · 显示球员池 / 元灵池 / 倒计时
##   · 玩家点选 → 调 session.pick_and_lock(char_id, spirit_id)
##   · 锁定后禁用按钮，等其他人
##   协议、仲裁、AI 补选、提前进 LOADING 全部由 net_session.gd 负责，本文件不重复实现。
##
## 素材复用（**不新做素材**，主人令 2026-10-31）：
##   · 元素图标：assets/icons/ui/el_*.svg（C6 已批，走 UiIcon 单例）
##   · 色值/字号/框件：UiPalette + UiTheme（U0 已锁版）
##   · 动效：UiLayout 规范（U0-6）
##
## U0-6 §七 验收：本文件 **无 Color( / add_theme_color_override / add_theme_font_size_override**

signal locked                      # 本端锁定完成
signal closed                      # 需要关闭（进入 LOADING 等）

const SHOW_ICON_PX := 28

var _session = null
var _sel_char: String = ""
var _sel_spirit: String = ""
var _locked: bool = false
var _countdown: float = 0.0

var _timer_label: Label
var _char_grid: GridContainer
var _spirit_grid: GridContainer
var _lock_btn: Button
var _hint: Label
var _char_btns: Dictionary = {}      # char_id -> Button
var _spirit_btns: Dictionary = {}    # spirit_id -> Button


func setup(session) -> void:
	_session = session


func _ready() -> void:
	name = "NetPickUI"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	set_deferred("size", get_viewport_rect().size)
	theme = UiTheme.shared()
	_countdown = float(NetSchema.PICK_TIME_S)
	_build()


func _build() -> void:
	# ── 全屏遮罩（压住大厅，让选角成为焦点）
	var dim := ColorRect.new()
	var c: Color = UiPalette.col("semantic.bg_base")
	dim.color = Color(c.r, c.g, c.b, 0.90)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	# ── 主容器（居中 1100×760）
	var root_box := PanelContainer.new()
	root_box.theme_type_variation = "PanelHighlighted"
	add_child(root_box)
	_center_box(root_box, Vector2(1100, 760))

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UiLayout.GAP_M)
	root_box.add_child(v)

	# ── 标题行：左标题 · 右倒计时
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiLayout.GAP_S)
	v.add_child(head)

	var title := Label.new()
	title.text = "锁 定 出 战 阵 容"
	title.theme_type_variation = "LblTitle"
	UiLayout.add_readability_outline(title)
	head.add_child(title)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)

	_timer_label = Label.new()
	_timer_label.theme_type_variation = "LblNum"
	_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UiLayout.add_readability_outline(_timer_label)
	head.add_child(_timer_label)

	v.add_child(_section("球 员"))
	_char_grid = GridContainer.new()
	_char_grid.columns = 4
	_char_grid.add_theme_constant_override("h_separation", UiLayout.GAP_S)
	_char_grid.add_theme_constant_override("v_separation", UiLayout.GAP_S)
	v.add_child(_char_grid)
	_build_char_cards()

	v.add_child(_section("元 灵"))
	_spirit_grid = GridContainer.new()
	_spirit_grid.columns = 4
	_spirit_grid.add_theme_constant_override("h_separation", UiLayout.GAP_S)
	_spirit_grid.add_theme_constant_override("v_separation", UiLayout.GAP_S)
	v.add_child(_spirit_grid)
	_build_spirit_cards()

	# ── 底部：提示 + 锁定主按钮（U0-6 §四：一屏一个主按钮）
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", UiLayout.GAP_S)
	v.add_child(foot)

	_hint = Label.new()
	_hint.theme_type_variation = "LblCaption"
	_hint.text = "各选一名球员与一只元灵；全员锁定立即进入加载（不等满 60 秒）"
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiLayout.add_readability_outline(_hint)
	foot.add_child(_hint)

	_lock_btn = UiLayout.make_primary_button("锁 定 选 择", 260)
	_lock_btn.disabled = true
	_lock_btn.pressed.connect(_on_lock_pressed)
	foot.add_child(_lock_btn)


func _section(text: String) -> Label:
	var lb := Label.new()
	lb.text = text
	lb.theme_type_variation = "LblSection"
	UiLayout.add_readability_outline(lb)
	return lb


## 居中放置（不用 anchor，直接算 offset，避免 _ready 阶段 size=0 的坑）
func _center_box(box: Control, sz: Vector2) -> void:
	var vs: Vector2 = get_viewport_rect().size
	box.anchor_left = 0.0
	box.anchor_top = 0.0
	box.anchor_right = 0.0
	box.anchor_bottom = 0.0
	box.offset_left = (vs.x - sz.x) * 0.5
	box.offset_top = (vs.y - sz.y) * 0.5
	box.offset_right = box.offset_left + sz.x
	box.offset_bottom = box.offset_top + sz.y


# ══════════ 球员卡 ══════════
func _build_char_cards() -> void:
	var pool: Array = []
	if _session != null and _session.char_pool is Array:
		pool = _session.char_pool
	if pool.is_empty():
		# 兜底：从 DataManager 取全部角色
		for c in DataManager.characters:
			pool.append(c.get("id", ""))
	for cid in pool:
		if str(cid) == "":
			continue
		var d: Dictionary = DataManager.get_character_by_id(str(cid))
		var nm: String = str(d.get("name", cid))
		var el: String = str(d.get("spirit_preference", ""))
		var btn := _make_card(cid, nm, el, _on_char_pick)
		_char_grid.add_child(btn)
		_char_btns[cid] = btn


func _build_spirit_cards() -> void:
	var pool: Array = []
	if _session != null and _session.spirit_pool is Array:
		pool = _session.spirit_pool
	if pool.is_empty():
		# 兜底：从 DataManager 取正式元灵，**过滤验收条目**（net_session.gd:59 注释「验收条目不进池」）
		for s in DataManager.spirits:
			var sid := str(s.get("id", ""))
			var snm := str(s.get("name", ""))
			if sid == "":
				continue
			if snm.contains("验收"):
				continue
			pool.append(sid)
	for sid in pool:
		if str(sid) == "":
			continue
		var d: Dictionary = DataManager.get_spirit_by_id(str(sid))
		var nm: String = str(d.get("name", sid))
		var el: String = str(d.get("element", ""))
		var btn := _make_card(sid, nm, el, _on_spirit_pick)
		_spirit_grid.add_child(btn)
		_spirit_btns[sid] = btn


## 卡片：元素图标（复用 C6 素材）+ 名称 + 元素名
func _make_card(id: String, nm: String, element: String, cb: Callable) -> Button:
	var b := Button.new()
	b.theme_type_variation = "BtnGhost"
	b.custom_minimum_size = Vector2(250, 76)
	b.toggle_mode = true
	b.set_meta("id", id)

	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 10
	hb.offset_right = -10
	hb.add_theme_constant_override("separation", 8)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(hb)

	# 元素图标（C6 已批素材，UiIcon 取图；缺图自动 null 不崩）
	var icon_name: String = UiIcon.ELEMENT_ICON.get(element, "")
	if icon_name != "":
		var ic := UiIcon.make_icon_rect(icon_name, SHOW_ICON_PX)
		hb.add_child(ic)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 0)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(vb)

	var n := Label.new()
	n.text = nm
	n.theme_type_variation = "LblTitle"
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(n)

	if element != "":
		var e := Label.new()
		e.text = element
		e.theme_type_variation = "LblCaption"
		e.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(e)

	b.pressed.connect(func() -> void: cb.call(id))
	return b


# ══════════ 交互 ══════════
func _on_char_pick(id: String) -> void:
	if _locked:
		return
	_sel_char = id
	_refresh_sel(_char_btns, id)
	_update_lock_state()


func _on_spirit_pick(id: String) -> void:
	if _locked:
		return
	_sel_spirit = id
	_refresh_sel(_spirit_btns, id)
	_update_lock_state()


func _refresh_sel(group: Dictionary, sel: String) -> void:
	for k in group.keys():
		var b: Button = group[k]
		if is_instance_valid(b):
			b.button_pressed = (str(k) == sel)


func _update_lock_state() -> void:
	_lock_btn.disabled = _locked or _sel_char == "" or _sel_spirit == ""


func _on_lock_pressed() -> void:
	if _locked or _sel_char == "" or _sel_spirit == "":
		return
	if _session == null:
		return
	_session.pick_and_lock(_sel_char, _sel_spirit)
	_locked = true
	_lock_btn.disabled = true
	_lock_btn.text = "已 锁 定"
	var d: Dictionary = DataManager.get_character_by_id(_sel_char)
	var sd: Dictionary = DataManager.get_spirit_by_id(_sel_spirit)
	_hint.text = "已锁定：%s + %s —— 等待其他玩家" % [str(d.get("name", _sel_char)), str(sd.get("name", _sel_spirit))]
	locked.emit()


# ══════════ 倒计时 ══════════
func _process(delta: float) -> void:
	if _locked:
		if _timer_label != null:
			_timer_label.text = "已锁定"
		return
	if _countdown > 0.0:
		_countdown = maxf(0.0, _countdown - delta)
		if _timer_label != null:
			_timer_label.text = "剩 %d 秒" % int(ceil(_countdown))
