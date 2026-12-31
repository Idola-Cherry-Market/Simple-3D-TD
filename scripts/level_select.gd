extends Control
## 战役地图与关卡情报分屏。图鉴作为子页面打开，返回时保留缩放、页码和所选关卡。

const LevelData := preload("res://scripts/level_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const LevelPreview := preload("res://scripts/level_preview.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")
const HeroRoster := preload("res://scripts/hero_roster.gd")
const Career := preload("res://scripts/career.gd")
const CampaignMap := preload("res://scripts/campaign_map.gd")
const UI := preload("res://scripts/briefing_ui.gd")
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"

var _save_data: Dictionary
var _levels: Dictionary
var _selected_id := ""
var _body := MarginContainer.new()
var _map: CampaignMap
var _map_page: HBoxContainer
var _info: HBoxContainer
var _codex: Control
var _back: Button
var _title: Label
var _career: Label
var _page: Label
var _previous: Button
var _next: Button
var _zoom: Button
var _preview: LevelPreview
var _stats_label: Label
var _mission_list: VBoxContainer
var _mission_count: Label
var _flow_buttons := {}
var _hero_buttons := {}
var _flow_hint: Label
var _hero_hint: Label
var _pressure: HSlider
var _pressure_label: Label
var _bonus_summary_label: Label
var _enter_button: Button
var _restore: Button
var _confirm: ConfirmationDialog


func _ready() -> void:
	_save_data = SaveManager.load_data()
	DisplaySettings.apply(get_viewport(), _save_data)
	_levels = LevelData.build_levels()
	_body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		_body.add_theme_constant_override("margin_" + side, 22)
	add_child(_body)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 18)
	_body.add_child(layout)
	var header := UI.row(layout, 20)
	_back = UI.button(header, "返回主菜单", _go_back, 132)
	_title = UI.label(header, "战役地图", 27)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_career = UI.label(header, Career.summary(_save_data.career), 16, UI.GOLD)
	UI.button(header, "图鉴与加成", _open_codex, 148)
	_build_map(layout)
	_build_info(layout)
	_info.hide()
	_confirm = ConfirmationDialog.new()
	_confirm.title = "重新开局"
	_confirm.dialog_text = "本关已有其他配置的进度，重新开局会覆盖它。继续吗？"
	_confirm.ok_button_text = "重新开局"
	_confirm.cancel_button_text = "取消"
	_confirm.confirmed.connect(_start.bind(false))
	add_child(_confirm)


func _build_map(layout: VBoxContainer) -> void:
	_map_page = UI.row(layout, 24)
	_map_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var frame := AspectRatioContainer.new()
	frame.ratio = 1.0
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_stretch_ratio = 1.8
	_map_page.add_child(frame)
	_map = CampaignMap.new()
	frame.add_child(_map)
	_map.setup(LevelData.level_ids(), _save_data.cleared_levels, _save_data.game_states)
	_map.level_selected.connect(_select_level)
	var box := UI.column(_map_page, 16)
	UI.label(box, "区域导航", 22, UI.CYAN)
	var navigation := UI.row(box)
	_previous = UI.button(navigation, "上一页", _turn.bind(-1))
	_page = UI.label(navigation, "", 17)
	_next = UI.button(navigation, "下一页", _turn.bind(1))
	var zoom_row := UI.row(box)
	UI.button(zoom_row, "缩小", _scale_map.bind(-0.25))
	_zoom = UI.button(zoom_row, "", _reset_view, 135)
	UI.button(zoom_row, "放大", _scale_map.bind(0.25))
	UI.label(box, "滚轮缩放，拖动空白处平移。点击编号查看关卡。", 15, UI.MUTED, true)
	box.add_child(HSeparator.new())
	UI.label(box, "战役进度", 20, UI.GOLD)
	var tasks := MissionData.missions()
	for flow in FlowLines.ORDER:
		var done := 0
		var count := 0
		for task in tasks:
			if task.flow == flow:
				count += 1
				if _save_data.completed_missions.has(task.id):
					done += 1
		UI.label(box, "%s     %d / %d 项任务" % [FlowLines.name_of(flow), done, count])
	UI.label(box, "通关获得研究材料。各难度的最佳成绩累积为指挥官经验。", 15, UI.MUTED, true)
	_map.view_changed.connect(_refresh_navigation)
	_refresh_navigation()


func _refresh_navigation() -> void:
	_page.text = "  %02d / %02d  " % [_map.page + 1, CampaignMap.PAGE_COUNT]
	_previous.disabled = _map.page == 0
	_next.disabled = _map.page == CampaignMap.PAGE_COUNT - 1
	_zoom.text = "%d%% · 复位" % roundi(_map.zoom * 100)


func _turn(delta: int) -> void:
	_map.set_page(_map.page + delta)


func _scale_map(delta: float) -> void:
	_map.set_zoom(_map.zoom + delta, _map.size * 0.5)


func _reset_view() -> void:
	_map.set_zoom(1.0, _map.size * 0.5, true)


func _build_info(layout: VBoxContainer) -> void:
	_info = UI.row(layout, 14)
	_info.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := UI.column(_info, 12)
	UI.label(left, "战场预览", 20, UI.CYAN)
	_preview = LevelPreview.new()
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.resized.connect(_preview._resized)
	left.add_child(_preview)
	_stats_label = UI.label(left, "", 18, UI.TEXT, true)
	_restore = UI.button(left, "恢复存档的出战配置", _restore_config)
	_enter_button = UI.button(left, "进入关卡", _on_enter_pressed, 0, true)
	_enter_button.custom_minimum_size.y = 54

	var center := UI.column(_info, 12)
	UI.label(center, "难度", 20, UI.CYAN)
	var modes := UI.row(center)
	for flow in FlowLines.ORDER:
		var btn := UI.button(modes, FlowLines.name_of(flow), _set_choice.bind("flow_line", flow))
		btn.toggle_mode = true
		_flow_buttons[flow] = btn
	_flow_hint = UI.label(center, "", 15, UI.MUTED, true)
	_flow_hint.custom_minimum_size.y = 42
	_pressure_label = UI.label(center, "", 17, UI.GOLD)
	_pressure = HSlider.new()
	_pressure.max_value = FlowLines.MAX_PRESSURE
	_pressure.step = 1
	_pressure.tick_count = FlowLines.MAX_PRESSURE + 1
	_pressure.ticks_on_borders = true
	_pressure.custom_minimum_size.y = 26
	_pressure.value_changed.connect(func(value): _set_choice("pressure", int(value)))
	center.add_child(_pressure)
	center.add_child(HSeparator.new())
	UI.label(center, "英雄塔", 20, UI.CYAN)
	var heroes := UI.row(center)
	for id in HeroRoster.IDS:
		var btn := UI.button(heroes, HeroRoster.name_of(id), _set_choice.bind("hero_id", id))
		btn.toggle_mode = true
		_hero_buttons[id] = btn
	_hero_hint = UI.label(center, "", 15, UI.MUTED, true)
	center.add_child(HSeparator.new())
	UI.label(center, "生效加成", 18, UI.GOLD)
	_bonus_summary_label = UI.label(UI.scroll_list(center), "", 15, UI.TEXT, true)
	var right := UI.column(_info, 12)
	right.get_parent().size_flags_stretch_ratio = 1.14
	_mission_count = UI.label(right, "", 20, UI.CYAN)
	UI.label(right, "胜利时结算 · 显示原始奖励", 14, UI.MUTED)
	_mission_list = UI.scroll_list(right)


func _select_level(level_id: String) -> void:
	if not _levels.has(level_id):
		return
	_selected_id = level_id
	_map_page.hide()
	_info.show()
	_title.text = _levels[level_id].name + "   /   关卡信息"
	_back.text = "返回地图"
	_preview.setup(_levels[level_id])
	_refresh_info()


func _set_choice(key: String, value: Variant) -> void:
	_save_data[key] = value
	SaveManager.save_data(_save_data)
	_refresh_info()


func _restore_config() -> void:
	var state: Dictionary = _save_data.game_states[_selected_id]
	for key in ["hero_id", "flow_line", "pressure", "bonus_config"]:
		_save_data[key] = state[key]
	SaveManager.save_data(_save_data)
	_refresh_info()


func _refresh_info() -> void:
	var flow: String = _save_data.flow_line
	var hero: String = _save_data.hero_id
	for id in _flow_buttons:
		_flow_buttons[id].set_pressed_no_signal(id == flow)
	for id in _hero_buttons:
		_hero_buttons[id].set_pressed_no_signal(id == hero)
	_hero_hint.text = HeroRoster.description(hero)
	_flow_hint.text = FlowLines.desc_of(flow)
	_pressure.set_value_no_signal(_save_data.pressure)
	_pressure_label.text = "压力 %d / %d    ·    额外增兵 +%d%%" % [
		_save_data.pressure, FlowLines.MAX_PRESSURE, int(_save_data.pressure) * 20]
	var cfg := RoundGroups.apply_to_cfg(_levels[_selected_id])
	FlowLines.configure_waves(cfg, flow, _save_data.pressure)
	var count := 0
	for wave in cfg.waves:
		for group in wave.groups:
			count += int(group.count)
	_stats_label.text = "%d 波     ·     %d 名敌人" % [cfg.waves.size(), count]
	var bonus := SaveManager.get_effective_bonus(_save_data)
	_bonus_summary_label.text = "挑战模式禁用所有数值加成" if flow == FlowLines.CHALLENGE else MissionData.describe_bonuses(bonus)
	var can_resume := SaveManager.has_game_state(_selected_id, _save_data)
	_restore.visible = not can_resume and _save_data.game_states.has(_selected_id)
	_enter_button.text = "继续关卡" if can_resume else "重新开局" if _restore.visible else "进入关卡"
	_refresh_missions(flow)


func _refresh_missions(flow: String) -> void:
	UI.clear(_mission_list)
	var tasks := MissionData.missions_for_level(_selected_id, flow)
	var completed := 0
	for task in tasks:
		var done: bool = _save_data.completed_missions.has(task.id)
		if done:
			completed += 1
		var card := UI.column(_mission_list, 4, Color("113336") if done else UI.INSET, 10)
		UI.label(card, ("已完成  ·  " if done else "") + task.name, 16, UI.CYAN if done else UI.TEXT, true)
		UI.label(card, task.desc, 14, UI.MUTED, true)
		UI.label(card, MissionData.describe_reward(task.reward, 100), 14, UI.GOLD, true)
	_mission_count.text = "%s任务     %d / %d" % [FlowLines.name_of(flow), completed, tasks.size()]


func _open_codex() -> void:
	if _codex != null:
		return
	_codex = load("res://scenes/codex.tscn").instantiate()
	_codex.embedded = true
	_codex.return_text = "返回关卡信息" if _info.visible else "返回地图"
	_codex.closed.connect(_close_codex)
	_body.hide()
	add_child(_codex)


func _close_codex() -> void:
	_codex.queue_free()
	_codex = null
	_body.show()
	_save_data = SaveManager.load_data()
	_career.text = Career.summary(_save_data.career)
	if _info.visible:
		_refresh_info()


func _on_enter_pressed() -> void:
	if _restore.visible:
		_confirm.popup_centered()
	else:
		_start(SaveManager.has_game_state(_selected_id, _save_data))


func _start(resume: bool) -> void:
	if resume:
		SaveManager.request_load(_selected_id)
	else:
		SaveManager.clear_game_state(_selected_id)
	get_tree().change_scene_to_file("res://scenes/level_%s.tscn" % _selected_id.replace(".", "_"))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _codex == null:
		_go_back()
		get_viewport().set_input_as_handled()


func _go_back() -> void:
	if _info.visible:
		_info.hide()
		_map_page.show()
		_title.text = "战役地图"
		_back.text = "返回主菜单"
	else:
		get_tree().change_scene_to_file(MAIN_MENU_SCENE)
