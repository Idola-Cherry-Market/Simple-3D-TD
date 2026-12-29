extends Control
## 关卡选择：进关前展示关卡俯视预览、任务列表、加成启用程度与生效加成，再进入关卡。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const LevelPreview := preload("res://scripts/level_preview.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"

var _save_data: Dictionary = {}
var _levels: Dictionary = {}
var _selected_id := ""
var _level_buttons: Dictionary = {}

var _level_list: VBoxContainer
var _preview: Control
var _title_label: Label
var _desc_label: Label
var _stats_label: Label
var _mission_list: VBoxContainer
var _degree_slider: HSlider
var _degree_label: Label
var _flow_buttons: Dictionary = {}
var _flow_desc_label: Label
var _bonus_summary_label: Label
var _unlocked_label: Label
var _enter_button: Button


func _ready() -> void:
	_save_data = SaveManager.load_data()
	DisplaySettings.apply(get_viewport(), _save_data)
	_levels = LevelData.build_levels()
	var ids: Array = LevelData.level_ids()
	_selected_id = str(ids[0]) if not ids.is_empty() else ""
	_build_ui()
	_refresh_level_buttons()
	_select_level(_selected_id)


func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_bottom", 18)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	margin.add_child(root)

	var title := _make_label("关卡选择 · 预览与任务", 34, Color(0.94, 0.96, 1.0))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(title)

	var main_row := HBoxContainer.new()
	main_row.add_theme_constant_override("separation", 18)
	main_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(main_row)

	# 左栏：关卡列表
	var left := PanelContainer.new()
	left.custom_minimum_size = Vector2(340, 0)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.07, 0.12, 0.95)))
	main_row.add_child(left)
	var left_box := VBoxContainer.new()
	left_box.add_theme_constant_override("separation", 10)
	left.add_child(left_box)
	left_box.add_child(_make_label("关卡", 22, Color(0.45, 0.78, 1.0)))
	var level_scroll := ScrollContainer.new()
	level_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	level_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_box.add_child(level_scroll)
	_level_list = VBoxContainer.new()
	_level_list.add_theme_constant_override("separation", 8)
	level_scroll.add_child(_level_list)
	left_box.add_child(_make_label("点选关卡查看地形、任务与加成", 12, Color(0.62, 0.68, 0.80)))
	var back_button := _make_button("返回主菜单", 300, 46, 19)
	back_button.pressed.connect(_go_back)
	left_box.add_child(back_button)

	# 右栏：预览 + 任务 + 加成启用程度
	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.07, 0.12, 0.95)))
	main_row.add_child(right)
	var right_box := VBoxContainer.new()
	right_box.add_theme_constant_override("separation", 6)
	right.add_child(right_box)

	_title_label = _make_label("", 24, Color(0.96, 0.97, 1.0))
	right_box.add_child(_title_label)
	_desc_label = _make_label("", 13, Color(0.70, 0.78, 0.90))
	_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right_box.add_child(_desc_label)
	_stats_label = _make_label("", 13, Color(0.62, 0.72, 0.86))
	right_box.add_child(_stats_label)

	# 中部双栏：左侧俯视关卡预览，右侧任务列表（均有充足高度）
	var middle := HBoxContainer.new()
	middle.add_theme_constant_override("separation", 12)
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_box.add_child(middle)

	var preview_panel := PanelContainer.new()
	preview_panel.custom_minimum_size = Vector2(340, 0)
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.03, 0.05, 0.09, 1.0)))
	middle.add_child(preview_panel)
	_preview = LevelPreview.new()
	_preview.name = "LevelPreview"
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.add_child(_preview)

	var mission_col := VBoxContainer.new()
	mission_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mission_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mission_col.add_theme_constant_override("separation", 6)
	middle.add_child(mission_col)
	mission_col.add_child(_make_label("任务列表（胜利后结算奖励）", 17, Color(0.45, 0.78, 1.0)))
	var mission_scroll := ScrollContainer.new()
	mission_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mission_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mission_col.add_child(mission_scroll)
	_mission_list = VBoxContainer.new()
	_mission_list.add_theme_constant_override("separation", 6)
	mission_scroll.add_child(_mission_list)

	# 底部：加成启用程度 + 生效总览 + 进入关卡
	var bonus_row := HBoxContainer.new()
	bonus_row.add_theme_constant_override("separation", 12)
	right_box.add_child(bonus_row)
	var bonus_panel := PanelContainer.new()
	bonus_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bonus_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var bonus_style := _panel_style(Color(0.09, 0.12, 0.19, 0.95))
	bonus_style.set_content_margin_all(9)
	bonus_panel.add_theme_stylebox_override("panel", bonus_style)
	bonus_row.add_child(bonus_panel)
	var bonus_box := VBoxContainer.new()
	bonus_box.add_theme_constant_override("separation", 3)
	bonus_panel.add_child(bonus_box)

	# 三条流程线选择：挑战禁用加成，普通无特殊要求，增量按回合加强敌人
	var flow_row := HBoxContainer.new()
	flow_row.add_theme_constant_override("separation", 10)
	bonus_box.add_child(flow_row)
	flow_row.add_child(_make_label("流程线", 16, Color(0.45, 0.78, 1.0)))
	for fid in FlowLines.ORDER:
		var btn := _make_button(FlowLines.name_of(fid), 96, 32, 15)
		btn.tooltip_text = FlowLines.desc_of(fid)
		var flow_id := str(fid)
		btn.pressed.connect(func(): _on_flow_selected(flow_id))
		flow_row.add_child(btn)
		_flow_buttons[flow_id] = btn
	_flow_desc_label = _make_label("", 11, Color(0.68, 0.80, 0.92))
	_flow_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bonus_box.add_child(_flow_desc_label)

	var degree_row := HBoxContainer.new()
	degree_row.add_theme_constant_override("separation", 10)
	bonus_box.add_child(degree_row)
	var degree_title := _make_label("加成启用程度", 16, Color(1.0, 0.86, 0.40))
	degree_title.tooltip_text = "0% = 纯原难度；数值加成随程度缩放，已解锁的塔永久保留；挑战线固定禁用加成"
	degree_row.add_child(degree_title)
	_degree_slider = HSlider.new()
	_degree_slider.min_value = MissionData.DEGREE_MIN
	_degree_slider.max_value = MissionData.DEGREE_MAX
	_degree_slider.step = MissionData.DEGREE_STEP
	_degree_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_degree_slider.custom_minimum_size = Vector2(160, 26)
	_degree_slider.tooltip_text = degree_title.tooltip_text
	degree_row.add_child(_degree_slider)
	_degree_label = _make_label("100%", 18, Color(1.0, 0.86, 0.40))
	_degree_label.custom_minimum_size = Vector2(58, 0)
	_degree_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	degree_row.add_child(_degree_label)

	_bonus_summary_label = _make_label("", 12, Color(0.88, 0.93, 1.0))
	_bonus_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bonus_box.add_child(_bonus_summary_label)
	_unlocked_label = _make_label("", 11, Color(0.68, 0.80, 0.92))
	_unlocked_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bonus_box.add_child(_unlocked_label)

	_enter_button = _make_button("进入关卡", 190, 52, 20)
	_enter_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_enter_button.pressed.connect(_on_enter_pressed)
	bonus_row.add_child(_enter_button)

	_degree_slider.value_changed.connect(_on_degree_changed)
	_degree_slider.set_value_no_signal(SaveManager.get_bonus_degree(_save_data))


func _panel_style(bg: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_content_margin_all(12)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.18, 0.24, 0.36, 0.9)
	return style


func _make_label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_button(text: String, width: int, height: int, size: int) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(width, height)
	btn.add_theme_font_size_override("font_size", size)
	return btn


func _refresh_level_buttons() -> void:
	for child in _level_list.get_children():
		child.queue_free()
	_level_buttons.clear()
	var cleared: Array = _save_data.get("cleared_levels", [])
	var completed: Array = _save_data.get("completed_missions", [])
	var flow_id := SaveManager.get_flow_line(_save_data)
	for id in LevelData.level_ids():
		var cfg: Dictionary = _levels[id]
		var total := MissionData.missions_for_level(str(id)).size()
		var done := 0
		for m in MissionData.missions_for_level(str(id)):
			if completed.has(str(m["id"])):
				done += 1
		var suffix := "   ✓ 已通关" if cleared.has(id) else ""
		var state := SaveManager.load_game_state(str(id))
		if not state.is_empty() and str(state.get("flow_line", FlowLines.DEFAULT_ID)) == flow_id:
			suffix += "   ● 有存档"
		suffix += "   任务 %d/%d" % [done, total]
		var btn := _make_button(str(cfg["name"]) + suffix, 300, 52, 18)
		btn.tooltip_text = str(cfg["desc"])
		var level_id := str(id)
		btn.pressed.connect(func(): _select_level(level_id))
		_level_list.add_child(btn)
		_level_buttons[level_id] = btn


func _select_level(level_id: String) -> void:
	if not _levels.has(level_id):
		return
	_selected_id = level_id
	var cfg: Dictionary = _levels[level_id]
	_title_label.text = str(cfg["name"])
	_desc_label.text = str(cfg["desc"])
	for id in _level_buttons.keys():
		var btn: Button = _level_buttons[id]
		btn.set_pressed(id == level_id)
	_preview.setup(cfg)

	var ground_count: int = LevelData.ground_voxels(cfg).size()
	var route: Array[Vector3] = PathMarkers.build_enemy_polyline(cfg.get("markers", []))
	var route_len := 0.0
	for i in range(route.size() - 1):
		route_len += route[i].distance_to(route[i + 1])
	var source_cfg := cfg.duplicate(true)
	var group_id := RoundGroups.spawn_group_id(source_cfg)
	var waves: Array = RoundGroups.apply_to_cfg(source_cfg)["waves"]
	var enemy_count := 0
	for wave in waves:
		for group in wave.get("groups", []):
			enemy_count += int(group.get("count", 0))
	var stats := "地形 %d 格 · 路线 %.1f 格 · %d 波 · 共 %d 名敌人" % [
		ground_count, route_len / LevelData.U, waves.size(), enemy_count]
	if not group_id.is_empty() and RoundGroups.has(group_id):
		var r := RoundGroups.range_of(group_id, source_cfg)
		stats += "\n波次取自「%s」第 %d–%d 回合" % [
			str(RoundGroups.get_group(group_id).get("name", group_id)), r[0], r[1]]
	_stats_label.text = stats
	_refresh_missions()
	_refresh_bonus()


func _refresh_missions() -> void:
	for child in _mission_list.get_children():
		child.queue_free()
	var completed: Array = _save_data.get("completed_missions", [])
	var degree := SaveManager.get_effective_degree(_save_data)
	for m in MissionData.missions_for_level(_selected_id):
		var done := completed.has(str(m["id"]))
		var row := PanelContainer.new()
		var row_style := _panel_style(
			Color(0.08, 0.16, 0.12, 0.95) if done else Color(0.08, 0.10, 0.16, 0.95))
		row_style.set_content_margin_all(8)
		row.add_theme_stylebox_override("panel", row_style)
		_mission_list.add_child(row)
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 8)
		row.add_child(hbox)
		var check := CheckBox.new()
		check.button_pressed = done
		check.disabled = true
		hbox.add_child(check)
		var body := VBoxContainer.new()
		body.add_theme_constant_override("separation", 1)
		hbox.add_child(body)
		body.add_child(_make_label("%s%s" % [str(m["name"]), "   ✓ 已完成" if done else ""],
			14, Color(0.92, 0.96, 1.0) if done else Color(0.84, 0.88, 0.96)))
		body.add_child(_make_label(str(m["desc"]), 11, Color(0.62, 0.70, 0.84)))
		body.add_child(_make_label("奖励：" + MissionData.describe_reward(m["reward"], degree),
			11, Color(1.0, 0.82, 0.42)))


func _refresh_bonus() -> void:
	var flow_id := SaveManager.get_flow_line(_save_data)
	var stored_degree := SaveManager.get_bonus_degree(_save_data)
	for fid in _flow_buttons.keys():
		(_flow_buttons[fid] as Button).set_pressed(str(fid) == flow_id)
	_flow_desc_label.text = "当前：%s — %s" % [FlowLines.name_of(flow_id), FlowLines.desc_of(flow_id)]
	_degree_slider.editable = flow_id != FlowLines.CHALLENGE
	_degree_slider.set_value_no_signal(stored_degree)
	_degree_label.text = "0%（挑战禁用）" if flow_id == FlowLines.CHALLENGE else "%d%%" % stored_degree
	var bonus := SaveManager.get_effective_bonus(_save_data)
	_bonus_summary_label.text = ("挑战线已禁用加成：" if flow_id == FlowLines.CHALLENGE else "") \
		+ MissionData.describe_bonuses(bonus)
	var unlocked_names: Array[String] = []
	for tid in bonus.get("unlock_towers", [MissionData.DEFAULT_TOWER]):
		unlocked_names.append(MissionData.tower_name(str(tid)))
	_unlocked_label.text = "已解锁：" + " / ".join(unlocked_names)
	_refresh_level_buttons()
	_refresh_missions()


func _on_flow_selected(flow_id: String) -> void:
	SaveManager.set_flow_line(flow_id)
	_save_data = SaveManager.load_data()
	_refresh_bonus()


func _on_degree_changed(value: float) -> void:
	SaveManager.set_bonus_degree(int(round(value)))
	_save_data = SaveManager.load_data()
	_refresh_bonus()


func _on_enter_pressed() -> void:
	if _selected_id.is_empty():
		return
	var state := SaveManager.load_game_state(_selected_id)
	if not state.is_empty() and str(state.get("flow_line", FlowLines.DEFAULT_ID)) == SaveManager.get_flow_line(_save_data):
		SaveManager.request_load(_selected_id)
	get_tree().change_scene_to_file("res://scenes/level_%s.tscn" % _selected_id.replace(".", "_"))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_go_back()
		get_viewport().set_input_as_handled()


func _go_back() -> void:
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)
