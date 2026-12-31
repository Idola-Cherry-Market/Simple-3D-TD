extends HBoxContainer
## 数值加成按属性控制，专属塔的正负效果成组调整。只改出战配置，永久解锁不受影响。

const UI := preload("res://scripts/briefing_ui.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const Career := preload("res://scripts/career.gd")

var _data: Dictionary
var _rows: VBoxContainer
var _sliders := {}
var _values := {}
var _summary: Label
var _career: Label
var _research: VBoxContainer
var _hint: Label
var _degree: HSlider


func _ready() -> void:
	add_theme_constant_override("separation", 16)
	var left := UI.column(self)
	UI.label(left, "出战加成", 21, UI.CYAN)
	_hint = UI.label(left, "", 14, UI.MUTED, true)
	_add_slider(left, "degree", "总开关", false)
	left.add_child(HSeparator.new())
	_rows = UI.scroll_list(left)
	for key in MissionData.ATTRIBUTES:
		_add_slider(_rows, key, MissionData.ATTRIBUTES[key], MissionData.REDUCIBLE.has(key))
	UI.label(_rows, "单塔专属奖励", 17, UI.GOLD)
	for tid in MissionData.FOCUS:
		_add_slider(_rows, tid, MissionData.tower_name(tid), false)
	UI.button(left, "恢复默认配置", _reset)
	var right := UI.column(self, 12)
	UI.label(right, "指挥官研究", 21, UI.CYAN)
	_career = UI.label(right, "", 17, UI.GOLD, true)
	UI.label(right, "各关各难度只计最佳经验，重复通关仍可采集材料。研究效果也受左侧开关控制。", 14, UI.MUTED, true)
	_research = VBoxContainer.new()
	_research.add_theme_constant_override("separation", 8)
	right.add_child(_research)
	right.add_child(HSeparator.new())
	UI.label(right, "当前实际效果", 18, UI.GOLD)
	_summary = UI.label(UI.scroll_list(right), "", 15, UI.TEXT, true)


func _add_slider(parent: Control, key: String, title: String, negative: bool) -> void:
	var row := UI.row(parent)
	var label := UI.label(row, title, 15)
	label.custom_minimum_size.x = 120
	var slider := HSlider.new()
	slider.custom_minimum_size.y = 32
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.min_value = -30 if negative else 0
	slider.max_value = 100
	slider.step = 10
	slider.tick_count = 14 if negative else 11
	slider.ticks_on_borders = true
	slider.value_changed.connect(_change.bind(key))
	row.add_child(slider)
	_sliders[key] = slider
	if key == "degree":
		_degree = slider
	var value := UI.label(row, "", 15)
	value.custom_minimum_size.x = 72
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_values[key] = value


func refresh() -> void:
	_data = SaveManager.load_data()
	var challenge: bool = _data.flow_line == FlowLines.CHALLENGE
	_hint.text = ("挑战禁用数值加成，配置保留至其他难度。" if challenge else "") + \
		"0% 关闭，正档按奖励比例启用。负档直接降低基础属性，仍受总开关缩放。专属奖励单独叠加。"
	for key in _sliders:
		var value: int = _data.bonus_config.degree if key == "degree" else _data.bonus_config.rates.get(key, 100)
		_sliders[key].set_value_no_signal(value)
		_display(key, value)
	_refresh_research()
	_update_summary()


func _display(key: String, value: int) -> void:
	_values[key].text = "%d%%" % value if value != 0 else "关"
	_values[key].add_theme_color_override("font_color", UI.GOLD if value < 0 else UI.CYAN)


func _change(value: float, key: String) -> void:
	if key == "degree":
		_data.bonus_config.degree = int(value)
	else:
		_data.bonus_config.rates[key] = int(value)
	_data.bonus_config = MissionData.normalize_config(_data.bonus_config)
	SaveManager.save_data(_data)
	_display(key, int(value))
	_update_summary()


func _reset() -> void:
	_data.bonus_config = MissionData.normalize_config({})
	SaveManager.save_data(_data)
	refresh()


func _update_summary() -> void:
	_summary.text = MissionData.describe_bonuses(SaveManager.get_effective_bonus(_data))


func _refresh_research() -> void:
	var career: Dictionary = _data.career
	_career.text = Career.summary(career)
	UI.clear(_research)
	for key in Career.RESEARCH:
		var row := UI.row(_research)
		var study: Dictionary = Career.RESEARCH[key]
		var rank := int(career.research[key])
		var price := Career.cost(career, key)
		var title := UI.label(row, "%s  %d/%d     每级%s" % [
			study.name, rank, Career.MAX_RANK, study.effect], 15, UI.TEXT, true)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var hint := "Lv.%d   合金 %d   晶体 %d" % [price.level, price.alloy, price.crystal]
		var btn := UI.button(row, "已满级" if rank == Career.MAX_RANK else "研究   " + hint,
			_upgrade.bind(key), 250)
		btn.add_theme_font_size_override("font_size", 14)
		btn.disabled = not price.allowed


func _upgrade(key: String) -> void:
	if Career.upgrade(_data.career, key):
		SaveManager.save_data(_data)
		_refresh_research()
		_update_summary()
