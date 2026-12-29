extends Control
## 设置界面：音量、音效、射程显示、网格显示、抗锯齿、默认倍速；需点击「保存设置」写入存档。

const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"

var _volume_slider: HSlider
var _sfx_check: CheckButton
var _range_check: CheckButton
var _grid_check: CheckButton
var _antialiasing_check: CheckButton
var _speed_option: OptionButton
var _status_label: Label


func _ready() -> void:
	var side_margin := maxi(36, int(get_viewport_rect().size.x * 0.04))
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", side_margin)
	margin.add_theme_constant_override("margin_right", side_margin)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 24)
	add_child(margin)

	var center := CenterContainer.new()
	margin.add_child(center)

	var root := VBoxContainer.new()
	root.custom_minimum_size = Vector2(720, 0)
	root.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	root.add_theme_constant_override("separation", 12)
	center.add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "设置"
	title.add_theme_font_size_override("font_size", 42)
	title.add_theme_color_override("font_color", Color(0.94, 0.96, 1.0))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_status_label = Label.new()
	_status_label.text = ""
	_status_label.add_theme_font_size_override("font_size", 16)
	_status_label.add_theme_color_override("font_color", Color(0.95, 0.86, 0.45))
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_status_label)

	var data := SaveManager.load_data()
	var settings: Dictionary = data["settings"]

	var volume_row := HBoxContainer.new()
	root.add_child(volume_row)
	var volume_label := Label.new()
	volume_label.text = "主音量"
	volume_label.custom_minimum_size = Vector2(160, 0)
	volume_row.add_child(volume_label)
	_volume_slider = HSlider.new()
	_volume_slider.min_value = 0.0
	_volume_slider.max_value = 1.0
	_volume_slider.step = 0.05
	_volume_slider.value = float(settings.get("master_volume", 0.7))
	_volume_slider.custom_minimum_size = Vector2(320, 32)
	volume_row.add_child(_volume_slider)
	var volume_value := Label.new()
	volume_value.text = "%d%%" % roundi(float(settings.get("master_volume", 0.7)) * 100.0)
	_volume_slider.value_changed.connect(func(v):
		volume_value.text = "%d%%" % roundi(v * 100.0)
		_mark_dirty()
	)
	volume_row.add_child(volume_value)

	_sfx_check = _check_row(root, "启用音效", bool(settings.get("sfx_enabled", true)))
	_range_check = _check_row(root, "选中塔时显示射程", bool(settings.get("show_range", true)))
	_grid_check = _check_row(root, "显示平台黄色轮廓", bool(settings.get("show_grid", true)))
	_antialiasing_check = _check_row(
		root,
		"启用抗锯齿（MSAA 4×）",
		bool(settings.get("antialiasing", SaveManager.DEFAULT_SETTINGS["antialiasing"]))
	)

	var speed_row := HBoxContainer.new()
	root.add_child(speed_row)
	var speed_label := Label.new()
	speed_label.text = "默认倍速"
	speed_label.custom_minimum_size = Vector2(160, 0)
	speed_row.add_child(speed_label)
	_speed_option = OptionButton.new()
	for s in [1, 2, 3]:
		_speed_option.add_item("×%d" % s)
	_speed_option.selected = clampi(int(settings.get("default_speed", 1)) - 1, 0, 2)
	speed_row.add_child(_speed_option)
	_speed_option.item_selected.connect(func(_idx): _mark_dirty())

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 14)
	root.add_child(buttons)

	var save_btn := Button.new()
	save_btn.name = "SaveSettingsButton"
	save_btn.text = "保存设置"
	save_btn.custom_minimum_size = Vector2(180, 46)
	save_btn.add_theme_font_size_override("font_size", 16)
	save_btn.add_theme_color_override("font_color", Color(1.0, 0.86, 0.36))
	save_btn.pressed.connect(_on_save_pressed)
	buttons.add_child(save_btn)

	var reset_btn := Button.new()
	reset_btn.text = "重置存档与图鉴"
	reset_btn.custom_minimum_size = Vector2(220, 46)
	reset_btn.pressed.connect(_on_reset_pressed)
	buttons.add_child(reset_btn)

	var back_btn := Button.new()
	back_btn.text = "返回主菜单"
	back_btn.custom_minimum_size = Vector2(200, 46)
	back_btn.pressed.connect(func(): get_tree().change_scene_to_file(MAIN_MENU_SCENE))
	buttons.add_child(back_btn)


func _check_row(parent: VBoxContainer, label_text: String, initial: bool) -> CheckButton:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(160, 0)
	row.add_child(label)
	var check := CheckButton.new()
	check.button_pressed = initial
	check.toggled.connect(func(_v): _mark_dirty())
	row.add_child(check)
	return check


func _mark_dirty() -> void:
	if _status_label != null:
		_status_label.text = "有未保存的更改"
		_status_label.add_theme_color_override("font_color", Color(1.0, 0.70, 0.42))


func _on_save_pressed() -> void:
	var data := SaveManager.load_data()
	data["settings"]["master_volume"] = _volume_slider.value
	data["settings"]["sfx_enabled"] = _sfx_check.button_pressed
	data["settings"]["show_range"] = _range_check.button_pressed
	data["settings"]["show_grid"] = _grid_check.button_pressed
	data["settings"]["antialiasing"] = _antialiasing_check.button_pressed
	data["settings"]["default_speed"] = _speed_option.selected + 1
	SaveManager.save_data(data)
	DisplaySettings.apply(get_viewport(), data)
	_status_label.text = "设置已保存"
	_status_label.add_theme_color_override("font_color", Color(0.45, 0.95, 0.55))


func _on_reset_pressed() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "确认重置"
	dialog.dialog_text = "将清空通关记录、图鉴统计与设置，确定吗？"
	dialog.confirmed.connect(func():
		SaveManager.reset_all()
		get_tree().reload_current_scene()
	)
	add_child(dialog)
	dialog.popup_centered(Vector2i(420, 160))
