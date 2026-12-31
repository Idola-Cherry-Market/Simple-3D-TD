extends Control
## 塔升级界面：固定在屏幕右侧、塔列表左边，标题为塔名称，深色金边圆角面板。
## 四条升级轨道为下方 2×2 整块按钮（可升级时使用塔颜色轮廓/文字）+ 每格下方 5 个小格等级指示。
## 标题栏信息按钮（i）切换左侧的塔当前数据面板；悬浮升级按钮时在左侧显示下一级效果。

const GameData := preload("res://scripts/game_data.gd")
const TowerPattern := preload("res://scripts/tower_pattern.gd")
const Tower := preload("res://scripts/tower.gd")
const CodexIcon := preload("res://scripts/codex_icon.gd")

const PANEL_SIZE := Vector2(300.0, 600.0)
const STATS_WIDTH := 260.0
const TOOLTIP_WIDTH := 280.0
const SIDE_GAP := 10.0

const PANEL_BG := Color(0.07, 0.09, 0.14, 0.96)
const FRAME := Color(0.92, 0.72, 0.28)
const ACCENT := Color(1.0, 0.86, 0.36)
const TEXT_MAIN := Color(0.98, 0.86, 0.42)
const TEXT_MUTED := Color(0.72, 0.78, 0.86)
const TILE_BG := Color(0.11, 0.14, 0.20)
const SIDE_BG := Color(0.14, 0.11, 0.06, 0.92)
const SIDE_BORDER := Color(0.58, 0.47, 0.20, 0.85)
const STAT_LABEL := Color(0.95, 0.78, 0.25)
const STAT_VALUE := Color(0.96, 0.97, 1.0)

var _level: Node
var _tower: Node
var _on_close: Callable
var _panel: PanelContainer
var _vbox: VBoxContainer
var _title_label: Label
var _info_button: Button
var _stats_panel: PanelContainer
var _stats_rows: VBoxContainer
var _tooltip_panel: PanelContainer
var _tooltip_title: Label
var _tooltip_desc: Label
var _dir_row: HBoxContainer
var _accent_color := ACCENT
var _xp_label: Label
var _xp_bar: ProgressBar
var _allocate: Button
var _displayed_level := 0


func open(p_level: Node, p_tower: Node, p_on_close: Callable) -> void:
	_level = p_level
	_tower = p_tower
	_on_close = p_on_close
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_panel = PanelContainer.new()
	_panel.name = "UpgradePanel"
	_panel.custom_minimum_size = PANEL_SIZE
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.add_theme_stylebox_override("panel", _tech_panel_style(PANEL_BG, FRAME, 8, 8))
	add_child(_panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	_panel.add_child(outer)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	outer.add_child(header)

	var icon := CodexIcon.new()
	icon.name = "TowerIcon"
	icon.setup("tower", p_tower.tower_id, p_tower.spec, 46.0, true, false)
	icon.disabled = true
	header.add_child(icon)

	_title_label = Label.new()
	_title_label.name = "TowerTitle"
	_title_label.text = p_tower.display_name
	_title_label.add_theme_font_size_override("font_size", 20)
	_title_label.add_theme_color_override("font_color", TEXT_MAIN)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_title_label)

	_info_button = _make_info_button()
	_info_button.pressed.connect(_toggle_stats_panel)
	header.add_child(_info_button)

	var close_btn := _tech_button("×", Vector2(32, 32), 20, FRAME, TEXT_MAIN)
	close_btn.pressed.connect(func(): _on_close.call())
	header.add_child(close_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	_vbox = VBoxContainer.new()
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(_vbox)

	_build_stats_panel()
	_build_tooltip_panel()
	refresh()
	_reposition()


func refresh_affordability() -> void:
	## 金币变化后刷新升级按钮的可购买状态（不重建面板，避免打断悬停提示与滚动位置）。
	if _vbox == null or _tower == null or not is_instance_valid(_tower):
		return
	refresh_shared_xp()
	var grid := _vbox.get_node_or_null("UpgradeGrid")
	if grid == null:
		return
	var routes: Array = _tower.spec["routes"]
	for r_index in routes.size():
		var track := grid.get_node_or_null("UpgradeTrack%d" % r_index)
		if track == null:
			continue
		var btn := track.get_node_or_null("UpgradeButton%d" % r_index) as Button
		if btn == null:
			continue
		var lv: int = _tower.route_levels[r_index]
		var cost := GameData.upgrade_cost(_tower.price, lv + 1)
		var can_up: bool = _tower.can_upgrade_route(r_index)
		var affordable: bool = can_up and _level._money >= cost
		btn.disabled = not affordable
		btn.add_theme_color_override("font_color", _accent_color if affordable else TEXT_MUTED)
		var style := btn.get_theme_stylebox("normal") as StyleBoxFlat
		if style != null:
			style.border_color = _accent_color if affordable else Color(0.25, 0.30, 0.40)
			var bw := 3 if affordable else 1
			style.border_width_left = bw
			style.border_width_top = bw
			style.border_width_right = bw
			style.border_width_bottom = bw


func on_tower_experience_changed(tower: Node) -> void:
	## 只在升级时重算面板属性和被动，不打断玩家在下方的操作。
	if tower != _tower:
		return
	_refresh_exp_row()
	if _displayed_level != tower.get_exp_level():
		_displayed_level = tower.get_exp_level()
		var row := _vbox.get_node("StatsRow")
		var index := row.get_index()
		_vbox.remove_child(row)
		row.queue_free()
		row = _make_stats_row(tower)
		_vbox.add_child(row)
		_vbox.move_child(row, index)
		_populate_stats_panel(tower)
	elif _stats_panel.visible:
		_populate_stats_panel(tower)


func refresh_shared_xp() -> void:
	if _allocate == null or not is_instance_valid(_tower):
		return
	var needed: float = _tower.get_xp_needed()
	var available: float = _level._shared_xp
	_allocate.disabled = needed <= 0.0 or available <= 0.0 or _level._game_over
	if needed <= 0.0:
		_allocate.text = "已满级 · 经验全部转入共享池"
	elif available <= 0.0:
		_allocate.text = "暂无可分配经验"
	else:
		_allocate.text = "分配 %.1f XP · 共有 %.1f" % [minf(available, needed), available]


func _on_allocate_pressed() -> void:
	if not is_instance_valid(_tower) or _tower.is_queued_for_deletion() or _level._game_over:
		return
	var cost: float = _tower.allocate_experience(_level._shared_xp)
	if cost > 0.0:
		_level._add_shared_xp(-cost)
		_level._play("upgrade")
		_level._save_game()


func _refresh_exp_row() -> void:
	if _xp_label == null or not is_instance_valid(_tower):
		return
	var needed: float = _tower.get_xp_needed()
	var hint := "已满级" if needed <= 0.0 else "还需 %.1f XP" % needed
	_xp_label.text = "Lv.%d · 路线 %d · %s" % [_tower.get_exp_level(), _total_route_levels(_tower), hint]
	_xp_bar.value = _tower.get_exp_progress()
	refresh_shared_xp()


func refresh() -> void:
	if _vbox == null or _tower == null or not is_instance_valid(_tower):
		return
	for child in _vbox.get_children():
		_vbox.remove_child(child)
		child.queue_free()

	var tower = _tower
	_accent_color = TowerPattern.initial_color(tower.spec)
	if _title_label != null:
		_title_label.text = tower.display_name

	_vbox.add_child(_make_exp_row(tower))
	_refresh_exp_row()
	_vbox.add_child(_make_stats_row(tower))
	_vbox.add_child(_make_config_row(tower))

	var grid := GridContainer.new()
	grid.name = "UpgradeGrid"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	_vbox.add_child(grid)

	var routes: Array = tower.spec["routes"]
	for r_index in routes.size():
		grid.add_child(_make_upgrade_track(tower, routes[r_index], r_index))

	var sell_btn := _tech_button("出售  返还 %d" % tower.get_refund_value(),
		Vector2(0, 42), 15, Color(0.35, 0.25, 0.28), Color(1.0, 0.55, 0.50))
	sell_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sell_btn.pressed.connect(func(): _level._on_sell_pressed(tower))
	_vbox.add_child(sell_btn)

	_hide_upgrade_tooltip()
	_populate_stats_panel(tower)
	_reposition()


func _make_exp_row(tower) -> Control:
	var row := VBoxContainer.new()
	row.name = "ExpRow"
	row.add_theme_constant_override("separation", 3)
	_displayed_level = tower.get_exp_level()
	_xp_label = Label.new()
	_xp_label.name = "ExpLevelLabel"
	_xp_label.add_theme_font_size_override("font_size", 14)
	_xp_label.add_theme_color_override("font_color", ACCENT)
	row.add_child(_xp_label)
	_xp_bar = ProgressBar.new()
	_xp_bar.name = "ExpProgressBar"
	_xp_bar.max_value = 1.0
	_xp_bar.step = 0.001
	_xp_bar.show_percentage = false
	_xp_bar.custom_minimum_size = Vector2(0, 10)
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.12, 0.15, 0.21)
	_xp_bar.add_theme_stylebox_override("background", bg_style)
	var fill_style := StyleBoxFlat.new()
	fill_style.bg_color = Color(0.30, 0.95, 0.45)
	_xp_bar.add_theme_stylebox_override("fill", fill_style)
	row.add_child(_xp_bar)
	_allocate = _tech_button("", Vector2(0, 34), 14, FRAME, TEXT_MAIN)
	_allocate.name = "AllocateExperience"
	_allocate.tooltip_text = "每次最多补到下一级。每级提升 5% 伤害和 2% 攻速，并强化被动。"
	_allocate.pressed.connect(_on_allocate_pressed)
	row.add_child(_allocate)
	return row


func _make_stats_row(tower) -> Control:
	## 塔具体数值与当前锁定/发弹配置直接显示在面板上。
	var box := PanelContainer.new()
	box.name = "StatsRow"
	box.add_theme_stylebox_override("panel", _tech_panel_style(Color(0.09, 0.12, 0.18), Color(0.25, 0.30, 0.40), 5, 6))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	box.add_child(col)
	var passive := Label.new()
	passive.name = "Passive"
	passive.text = tower.get_passive_text()
	passive.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	passive.add_theme_font_size_override("font_size", 13)
	passive.add_theme_color_override("font_color", Color(0.54, 0.92, 0.82))
	col.add_child(passive)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 3)
	col.add_child(grid)
	var lines := [
		"伤害 %.0f" % tower.get_damage(),
		"攻速 %.2f/秒" % tower.fire_rate,
		"射程 %.1fU" % (tower.range / float(GameData.U)),
		"弹速 %.1fU/秒" % (tower.projectile_speed / float(GameData.U))
	]
	for line in lines:
		var lbl := Label.new()
		lbl.text = line
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", Color(0.86, 0.91, 0.97))
		grid.add_child(lbl)
	var summary := Label.new()
	summary.name = "ConfigSummary"
	summary.text = _config_summary(tower)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.add_theme_font_size_override("font_size", 12)
	summary.add_theme_color_override("font_color", TEXT_MUTED)
	col.add_child(summary)
	return box


func _config_summary(tower) -> String:
	var text := "锁定 %s" % tower.get_target_strategy_name()
	if int(tower.target_strategy) == Tower.TARGET_FIXED_DIR:
		text += " %s" % tower.get_fixed_dir_name()
	var muzzle: String = tower.get_muzzle_name()
	if int(tower.muzzle_point_index) >= 0:
		muzzle += " #%d" % (int(tower.muzzle_point_index) + 1)
	return text + " · 发弹 " + muzzle + " · " + tower.get_projectile_name()


func _config_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", STAT_LABEL)
	lbl.custom_minimum_size = Vector2(64, 0)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return lbl


func _make_config_row(tower) -> Control:
	## 锁定目标策略（5 种）+ 固定方向指定 + 发弹点候选（5 种），切换即时生效。
	var box := PanelContainer.new()
	box.name = "ConfigRow"
	box.add_theme_stylebox_override("panel", _tech_panel_style(Color(0.09, 0.12, 0.18), Color(0.25, 0.30, 0.40), 5, 6))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	box.add_child(col)

	var target_row := HBoxContainer.new()
	target_row.add_theme_constant_override("separation", 6)
	col.add_child(target_row)
	target_row.add_child(_config_label("锁定目标"))
	var target_opt := OptionButton.new()
	target_opt.name = "TargetStrategyOption"
	target_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in Tower.TARGET_NAMES.size():
		target_opt.add_item(Tower.TARGET_NAMES[i], i)
	target_opt.select(clampi(int(tower.target_strategy), 0, Tower.TARGET_NAMES.size() - 1))
	target_opt.item_selected.connect(func(idx: int):
		tower.set_target_strategy(idx)
		if _dir_row != null:
			_dir_row.visible = idx == Tower.TARGET_FIXED_DIR
		_refresh_config_display(tower)
	)
	target_row.add_child(target_opt)

	_dir_row = HBoxContainer.new()
	_dir_row.name = "FixedDirRow"
	_dir_row.add_theme_constant_override("separation", 6)
	_dir_row.visible = int(tower.target_strategy) == Tower.TARGET_FIXED_DIR
	col.add_child(_dir_row)
	_dir_row.add_child(_config_label("攻击方向"))
	var dir_opt := OptionButton.new()
	dir_opt.name = "FixedDirOption"
	dir_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in Tower.FIXED_DIR_NAMES.size():
		dir_opt.add_item(Tower.FIXED_DIR_NAMES[i], i)
	dir_opt.select(clampi(int(tower.fixed_dir_index), 0, Tower.FIXED_DIR_NAMES.size() - 1))
	dir_opt.item_selected.connect(func(idx: int):
		tower.set_fixed_dir_index(idx)
		_refresh_config_display(tower)
	)
	_dir_row.add_child(dir_opt)

	var muzzle_row := HBoxContainer.new()
	muzzle_row.add_theme_constant_override("separation", 6)
	col.add_child(muzzle_row)
	muzzle_row.add_child(_config_label("发弹点"))
	var muzzle_opt := OptionButton.new()
	muzzle_opt.name = "MuzzleOption"
	muzzle_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in Tower.MUZZLE_NAMES.size():
		muzzle_opt.add_item(Tower.MUZZLE_NAMES[i], i)
	muzzle_opt.select(clampi(int(tower.muzzle_kind), 0, Tower.MUZZLE_NAMES.size() - 1))
	muzzle_opt.item_selected.connect(func(idx: int):
		tower.set_muzzle_kind(idx)
		_refresh_config_display(tower)
		if idx != Tower.MUZZLE_CENTER and tower.begin_muzzle_pick():
			_level._ui.show_notice("点击塔上的发光点指定具体发弹点（右键/Esc 取消）")
	)
	muzzle_row.add_child(muzzle_opt)

	var proj_row := HBoxContainer.new()
	proj_row.add_theme_constant_override("separation", 6)
	col.add_child(proj_row)
	proj_row.add_child(_config_label("弹道类型"))
	var proj_opt := OptionButton.new()
	proj_opt.name = "ProjectileTypeOption"
	proj_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in Tower.PROJ_NAMES.size():
		proj_opt.add_item(Tower.PROJ_NAMES[i], i)
	proj_opt.select(clampi(int(tower.projectile_type), 0, Tower.PROJ_NAMES.size() - 1))
	proj_opt.item_selected.connect(func(idx: int):
		tower.set_projectile_type(idx)
		_refresh_config_display(tower)
	)
	proj_row.add_child(proj_opt)
	return box


func _refresh_config_display(tower) -> void:
	if _vbox != null:
		var row := _vbox.get_node_or_null("StatsRow")
		if row != null:
			var lbl := row.find_child("ConfigSummary", true, false) as Label
			if lbl != null:
				lbl.text = _config_summary(tower)
	_populate_stats_panel(tower)


func _make_upgrade_track(tower, route: Dictionary, r_index: int) -> Control:
	## 整块按钮即升级按钮（可升级时使用塔颜色轮廓），标题直接为下一级升级名称，价格无符号；
	## 按钮下方 5 个小格表示金钱升级进度，每升一级亮一个。
	var lv: int = tower.route_levels[r_index]
	var cost := GameData.upgrade_cost(tower.price, lv + 1)
	var can_up: bool = tower.can_upgrade_route(r_index)
	var affordable: bool = can_up and _level._money >= cost

	var track := VBoxContainer.new()
	track.name = "UpgradeTrack%d" % r_index
	track.add_theme_constant_override("separation", 3)

	var tip_title := ""
	var tip_desc := ""
	var btn := Button.new()
	btn.name = "UpgradeButton%d" % r_index
	btn.custom_minimum_size = Vector2(128, 112)
	btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	btn.clip_text = true
	if can_up:
		var next_name := GameData.route_level_name(r_index, lv)
		var next_desc := str(route["levels"][lv]["desc"])
		btn.text = "%s\n%s\n%d" % [next_name, next_desc, cost]
		tip_title = next_name
		tip_desc = next_desc
	else:
		var max_name := GameData.route_level_name(r_index, 4)
		btn.text = "%s\n已满级" % max_name
		tip_title = max_name
		tip_desc = "已满级"
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", _accent_color if affordable else TEXT_MUTED)
	btn.disabled = not affordable
	btn.mouse_entered.connect(_show_upgrade_tooltip.bind(tip_title, tip_desc))
	btn.mouse_exited.connect(_hide_upgrade_tooltip)

	var style := StyleBoxFlat.new()
	style.bg_color = TILE_BG
	style.border_color = _accent_color if affordable else Color(0.25, 0.30, 0.40)
	var bw := 3 if affordable else 1
	style.border_width_left = bw
	style.border_width_top = bw
	style.border_width_right = bw
	style.border_width_bottom = bw
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	for state in ["normal", "hover", "pressed", "disabled"]:
		btn.add_theme_stylebox_override(state, style)
	btn.pressed.connect(func(): _level._on_upgrade_pressed(tower, r_index))
	track.add_child(btn)

	var pips := HBoxContainer.new()
	pips.name = "LevelPips%d" % r_index
	pips.add_theme_constant_override("separation", 4)
	for i in 5:
		var pip := ColorRect.new()
		pip.name = "Pip%d" % i
		pip.color = _accent_color if i < lv else Color(0.18, 0.21, 0.27)
		pip.custom_minimum_size = Vector2(0, 9)
		pip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pips.add_child(pip)
	track.add_child(pips)
	return track


func _make_info_button() -> Button:
	## 圆形范围感的信息按钮，沿用面板深色底、金边与金色文字风格。
	var btn := _tech_button("i", Vector2(30, 30), 16, FRAME, TEXT_MAIN)
	btn.name = "InfoButton"
	btn.tooltip_text = "查看当前数据"
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.add_theme_color_override("font_hover_color", TEXT_MAIN)
	btn.add_theme_color_override("font_pressed_color", TEXT_MAIN)
	return btn


func _build_stats_panel() -> void:
	_stats_panel = PanelContainer.new()
	_stats_panel.name = "TowerStatsPanel"
	_stats_panel.custom_minimum_size = Vector2(STATS_WIDTH, 0)
	_stats_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_stats_panel.add_theme_stylebox_override("panel", _tech_panel_style(SIDE_BG, SIDE_BORDER, 8, 10))
	_stats_panel.visible = false
	add_child(_stats_panel)
	_stats_rows = VBoxContainer.new()
	_stats_rows.add_theme_constant_override("separation", 6)
	_stats_panel.add_child(_stats_rows)


func _build_tooltip_panel() -> void:
	_tooltip_panel = PanelContainer.new()
	_tooltip_panel.name = "UpgradeTooltip"
	_tooltip_panel.custom_minimum_size = Vector2(TOOLTIP_WIDTH, 0)
	_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip_panel.add_theme_stylebox_override("panel", _tech_panel_style(SIDE_BG, SIDE_BORDER, 8, 10))
	_tooltip_panel.visible = false
	add_child(_tooltip_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	_tooltip_panel.add_child(box)
	_tooltip_title = Label.new()
	_tooltip_title.add_theme_font_size_override("font_size", 18)
	_tooltip_title.add_theme_color_override("font_color", ACCENT)
	_tooltip_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_tooltip_title)
	_tooltip_desc = Label.new()
	_tooltip_desc.add_theme_font_size_override("font_size", 15)
	_tooltip_desc.add_theme_color_override("font_color", STAT_VALUE)
	_tooltip_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tooltip_desc.custom_minimum_size = Vector2(TOOLTIP_WIDTH - 20.0, 0)
	box.add_child(_tooltip_desc)


func _toggle_stats_panel() -> void:
	if _stats_panel == null:
		return
	_stats_panel.visible = not _stats_panel.visible
	if _stats_panel.visible and _tower != null and is_instance_valid(_tower):
		_populate_stats_panel(_tower)
	_reposition()


func _populate_stats_panel(tower) -> void:
	if _stats_rows == null:
		return
	for child in _stats_rows.get_children():
		_stats_rows.remove_child(child)
		child.queue_free()
	var fp: Array = tower.spec["footprint"]
	var rows := [
		["伤害", "%.0f" % tower.get_damage()],
		["攻速", "%.2f / 秒" % tower.fire_rate],
		["射程", "%.1f U" % (tower.range / float(GameData.U))],
		["弹速", "%.1f U / 秒" % (tower.projectile_speed / float(GameData.U))],
		["当前颜色", GameData.color_text(tower.color_weights)],
		["形状增伤", _shape_bonus_text(tower.shape_bonus)],
		["占格 / 高度", "%d×%d U / %d U" % [int(fp[0]), int(fp[1]), int(tower.spec["height"])]],
		["建造价格", str(tower.get_build_price())],
		["已投入", str(int(tower.total_invested))],
		["经验", "%.1f（等级 %d）" % [tower.experience, tower.get_exp_level()]],
		["出售返还", str(tower.get_refund_value())],
		["路线等级", " / ".join(_int_array_to_strings(tower.route_levels))],
		["锁定目标", tower.get_target_strategy_name()
			+ (" " + tower.get_fixed_dir_name() if int(tower.target_strategy) == Tower.TARGET_FIXED_DIR else "")],
		["发弹点", tower.get_muzzle_name()],
		["弹道类型", tower.get_projectile_name()]
	]
	for row in rows:
		_stats_rows.add_child(_make_stat_row(str(row[0]), str(row[1])))


func _make_stat_row(label_text: String, value_text: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", STAT_LABEL)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var value := Label.new()
	value.text = value_text
	value.add_theme_font_size_override("font_size", 14)
	value.add_theme_color_override("font_color", STAT_VALUE)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(value)
	return row


func _shape_bonus_text(bonuses: Dictionary) -> String:
	var keys: Array = GameData.SHAPE_INFO.keys()
	if keys.is_empty():
		return "无"
	var first := float(bonuses.get(keys[0], 0.0))
	var all_equal := first > 0.001
	for key in keys:
		if absf(float(bonuses.get(key, 0.0)) - first) > 0.0001:
			all_equal = false
			break
	if all_equal:
		return "全形状 +%d%%" % roundi(first * 100.0)
	var parts: Array[String] = []
	for key in keys:
		var value := float(bonuses.get(key, 0.0))
		if value > 0.001:
			parts.append("%s +%d%%" % [GameData.SHAPE_INFO[key]["name"], roundi(value * 100.0)])
	return "无" if parts.is_empty() else " / ".join(parts)


func _show_upgrade_tooltip(title: String, desc: String) -> void:
	if _tooltip_panel == null:
		return
	_tooltip_title.text = title
	_tooltip_desc.text = desc
	_tooltip_title.add_theme_color_override("font_color", _accent_color)
	_tooltip_panel.visible = true
	_tooltip_panel.reset_size()
	_reposition()


func _hide_upgrade_tooltip() -> void:
	if _tooltip_panel != null:
		_tooltip_panel.visible = false


func _tech_panel_style(bg: Color, border: Color, radius: int, margin: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.corner_radius_top_left = radius
	style.corner_radius_top_right = radius
	style.corner_radius_bottom_left = radius
	style.corner_radius_bottom_right = radius
	style.content_margin_left = margin
	style.content_margin_right = margin
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style


func _tech_button(text: String, min_size: Vector2, font_size: int, border: Color, font_color: Color) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = min_size
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", font_color)
	var style := _tech_panel_style(Color(0.11, 0.14, 0.20), border, 6, 4)
	btn.add_theme_stylebox_override("normal", style)
	btn.add_theme_stylebox_override("hover", style)
	btn.add_theme_stylebox_override("pressed", style)
	btn.add_theme_stylebox_override("disabled", style)
	return btn


func _int_array_to_strings(values) -> Array[String]:
	var out: Array[String] = []
	for v in values:
		out.append(str(v))
	return out


func _find_sidebar(node: Node) -> Control:
	if node == null:
		return null
	if node.name == "TowerSidebar" and node is Control:
		return node as Control
	for child in node.get_children():
		var found := _find_sidebar(child)
		if found != null:
			return found
	return null


func _reposition() -> void:
	## 固定在屏幕右侧、塔列表左边，不随被点击塔的屏幕位置浮动。
	if _panel == null or _level == null:
		return
	var vp := get_viewport_rect()
	var right_edge := vp.size.x - 16.0
	var sidebar := _find_sidebar(_level)
	if sidebar != null:
		right_edge = sidebar.get_global_rect().position.x - SIDE_GAP
	var x := clampf(right_edge - PANEL_SIZE.x, 16.0, maxf(16.0, vp.size.x - PANEL_SIZE.x - 16.0))
	var y := clampf((vp.size.y - PANEL_SIZE.y) * 0.5, 16.0, maxf(16.0, vp.size.y - PANEL_SIZE.y - 16.0))
	_panel.position = Vector2(x, y)
	_position_side_panels(Vector2(x, y), vp)


func _position_side_panels(panel_pos: Vector2, vp: Rect2) -> void:
	## 当前数据与下一级效果浮层统一放在主面板左侧，避免遮挡右侧塔列表。
	var main_rect := Rect2(panel_pos, PANEL_SIZE)
	var stats_rect := Rect2()
	if _stats_panel != null and _stats_panel.visible:
		_stats_panel.reset_size()
		var stats_size := _stats_panel.size
		var sx := clampf(main_rect.position.x - stats_size.x - SIDE_GAP,
			16.0, maxf(16.0, vp.size.x - stats_size.x - 16.0))
		var sy := clampf(main_rect.position.y, 16.0, maxf(16.0, vp.size.y - stats_size.y - 16.0))
		_stats_panel.position = Vector2(sx, sy)
		stats_rect = Rect2(Vector2(sx, sy), stats_size)
	if _tooltip_panel != null and _tooltip_panel.visible:
		_tooltip_panel.reset_size()
		var tip_size := _tooltip_panel.size
		var tx := main_rect.position.x - tip_size.x - SIDE_GAP
		if stats_rect.size.x > 0.0:
			tx = stats_rect.position.x - tip_size.x - SIDE_GAP
		tx = clampf(tx, 16.0, maxf(16.0, vp.size.x - tip_size.x - 16.0))
		var ty := clampf(main_rect.position.y, 16.0, maxf(16.0, vp.size.y - tip_size.y - 16.0))
		_tooltip_panel.position = Vector2(tx, ty)


func _total_route_levels(tower) -> int:
	var total := 0
	for lv in tower.route_levels:
		total += int(lv)
	return total
