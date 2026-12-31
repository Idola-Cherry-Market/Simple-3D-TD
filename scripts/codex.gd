extends Control
## 图鉴支持从关卡信息中嵌入打开。加成与研究均写入同一玩家档案。

signal closed

const GameData := preload("res://scripts/game_data.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const CodexIcon := preload("res://scripts/codex_icon.gd")
const TowerPattern := preload("res://scripts/tower_pattern.gd")
const TowerGrowth := preload("res://scripts/tower_growth.gd")
const BonusPanel := preload("res://scripts/bonus_panel.gd")
const UI := preload("res://scripts/briefing_ui.gd")
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"

var _detail_page: Control = null
var embedded := false
var return_text := "返回关卡信息"
var _bonus_panel: BonusPanel
var _catalog: ScrollContainer
var _switch: Button


func _ready() -> void:
	var data := SaveManager.load_data()
	DisplaySettings.apply(get_viewport(), data)
	var side_margin := maxi(36, int(get_viewport_rect().size.x * 0.04))
	var icon_size := clampf(floor((get_viewport_rect().size.x - float(side_margin) * 2.0 - 9.0 * 8.0) / 10.0), 64.0, 96.0)

	var outer_margin := MarginContainer.new()
	outer_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer_margin.add_theme_constant_override("margin_left", side_margin)
	outer_margin.add_theme_constant_override("margin_right", side_margin)
	outer_margin.add_theme_constant_override("margin_top", 24)
	outer_margin.add_theme_constant_override("margin_bottom", 24)
	add_child(outer_margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	outer_margin.add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "图鉴"
	title.add_theme_font_size_override("font_size", 42)
	title.add_theme_color_override("font_color", Color(0.94, 0.96, 1.0))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_switch = UI.button(header, "加成与研究", _toggle_bonus, 170, true)

	var back := Button.new()
	back.text = return_text if embedded else "返回主菜单"
	back.custom_minimum_size = Vector2(180, 46)
	back.pressed.connect(_back)
	header.add_child(back)

	var scroll := ScrollContainer.new()
	_catalog = scroll
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_bonus_panel = BonusPanel.new()
	_bonus_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_bonus_panel)
	_bonus_panel.hide()

	var center := CenterContainer.new()
	# ScrollContainer 默认按子节点最小尺寸布局；不水平扩展会让 CenterContainer 靠左，整页内容偏左。
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 18)
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	center.add_child(content)

	var towers: Dictionary = GameData.build_towers()
	_add_icon_grid(content, "塔", GameData.TOWER_ORDER, "tower", towers, data, icon_size)

	var enemies: Dictionary = GameData.build_enemies()
	_add_icon_grid(content, "敌人", GameData.ENEMY_ORDER, "enemy", enemies, data, icon_size)

	var tip := Label.new()
	tip.text = "点击图标查看详情"
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tip.add_theme_font_size_override("font_size", 14)
	tip.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	content.add_child(tip)
	if embedded:
		_toggle_bonus()


func _toggle_bonus() -> void:
	_catalog.visible = not _catalog.visible
	_bonus_panel.visible = not _catalog.visible
	_switch.text = "塔与敌人" if _bonus_panel.visible else "加成与研究"
	if _bonus_panel.visible:
		_bonus_panel.refresh()


func _back() -> void:
	if embedded:
		closed.emit()
	else:
		get_tree().change_scene_to_file(MAIN_MENU_SCENE)


func _add_icon_grid(
	parent: VBoxContainer,
	section_title: String,
	order: Array,
	kind: String,
	specs: Dictionary,
	data: Dictionary,
	icon_size: float
) -> void:
	var label := Label.new()
	label.text = section_title
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 24)
	label.add_theme_color_override("font_color", Color(0.95, 0.88, 0.55))
	parent.add_child(label)

	var grid := GridContainer.new()
	grid.columns = 10
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	parent.add_child(grid)

	for id in order:
		var spec: Dictionary = specs[id]
		var icon := CodexIcon.new()
		icon.setup(kind, id, spec, icon_size)
		if kind == "tower":
			icon.tooltip_text = "%s · %s（点击查看详情）" % [spec["name"],
				"已解锁" if data.get("unlocked_towers", []).has(id) else "未解锁"]
		else:
			var stat: Dictionary = data.get("codex_enemies", {}).get(id, {})
			icon.tooltip_text = "%s · 遭遇 %d / 击杀 %d（点击查看详情）" % [
				spec["name"], int(stat.get("seen", 0)), int(stat.get("killed", 0))]
		icon.pressed.connect(func(): _open_detail(kind, id))
		grid.add_child(icon)


func _open_detail(kind: String, id: String) -> void:
	if _detail_page != null:
		_detail_page.queue_free()
		_detail_page = null
	var data := SaveManager.load_data()
	var specs: Dictionary = GameData.build_towers() if kind == "tower" else GameData.build_enemies()
	var spec: Dictionary = specs.get(id, {})

	var page := Control.new()
	page.name = "CodexDetail"
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.03, 0.06, 0.98)
	page.add_child(bg)

	var side_margin := maxi(36, int(get_viewport_rect().size.x * 0.04))
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", side_margin)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_right", side_margin)
	margin.add_theme_constant_override("margin_bottom", 24)
	page.add_child(margin)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 14)
	margin.add_child(layout)

	var top := HBoxContainer.new()
	layout.add_child(top)
	var icon := CodexIcon.new()
	icon.setup(kind, id, spec, 128.0)
	icon.disabled = true
	top.add_child(icon)

	var title_box := VBoxContainer.new()
	title_box.add_theme_constant_override("separation", 6)
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title_box)
	var heading := Label.new()
	heading.text = str(spec["name"])
	heading.add_theme_font_size_override("font_size", 34)
	heading.add_theme_color_override("font_color", Color(0.96, 0.90, 0.62))
	title_box.add_child(heading)
	var subtitle := Label.new()
	subtitle.text = "塔详情" if kind == "tower" else "敌人详情"
	subtitle.add_theme_font_size_override("font_size", 16)
	subtitle.add_theme_color_override("font_color", Color(0.65, 0.72, 0.82))
	title_box.add_child(subtitle)

	var close_btn := Button.new()
	close_btn.text = "返回图鉴"
	close_btn.custom_minimum_size = Vector2(160, 46)
	close_btn.pressed.connect(func(): _close_detail())
	top.add_child(close_btn)

	var detail_scroll := ScrollContainer.new()
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(detail_scroll)

	var detail_box := VBoxContainer.new()
	detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_box.add_theme_constant_override("separation", 10)
	detail_scroll.add_child(detail_box)

	var lines := _detail_lines(kind, spec, data)
	for line in lines:
		var lbl := Label.new()
		lbl.text = line
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 16)
		lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96))
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail_box.add_child(lbl)

	add_child(page)
	_detail_page = page
	close_btn.grab_focus()


func _detail_lines(kind: String, spec: Dictionary, data: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	if kind == "tower":
		var ink: Color = _tower_pattern_color(spec)
		var d := float(spec["base_damage"])
		var unlocked: bool = (data.get("unlocked_towers", []) as Array).has(spec["id"])
		lines.append("解锁状态：%s" % ("已解锁" if unlocked else "未解锁 · " + MissionData.unlock_hint(spec["id"])))
		lines.append("专属被动  " + TowerGrowth.passive_text(spec.id))
		lines.append("初始颜色：%s ｜ 外观图案与轮廓色：%s" % [
			GameData.color_text(spec["color_weights"]), _color_name(ink)])
		lines.append("价格 %d ｜ 占格 %d×%dU ｜ 高度 %dU" % [
			int(spec["price"]), int(spec["footprint"][0]), int(spec["footprint"][1]), int(spec["height"])])
		lines.append("伤害 %.0f ｜ 攻速 %.2f/秒 ｜ 射程 %.1fU ｜ 弹速 %.1fU/秒" % [
			d, float(spec["fire_rate"]), float(spec["range"]), float(spec["projectile_speed"])])
		lines.append(_wrap_text(str(spec["desc"])))
		for r_index in spec["routes"].size():
			var route: Dictionary = spec["routes"][r_index]
			lines.append("路线%d %s" % [r_index + 1, route["name"]])
			for lv in route["levels"]:
				lines.append("  · %s" % str(lv["desc"]))
	else:
		var stat: Dictionary = data.get("codex_enemies", {}).get(spec["id"], {})
		var color_names: Array[String] = []
		for c in spec["colors"]:
			color_names.append(GameData.COLOR_INFO[c]["name"])
		lines.append("遭遇 %d ｜ 击杀 %d" % [int(stat.get("seen", 0)), int(stat.get("killed", 0))])
		lines.append("颜色：%s ｜ 形状：%s" % [
			" / ".join(color_names), GameData.SHAPE_INFO[spec["shape_type"]]["name"]])
		var enemy_traits: Array[String] = GameData.enemy_traits(spec)
		if not enemy_traits.is_empty():
			lines.append("特性：")
			for t in enemy_traits:
				lines.append("  · %s：%s" % [GameData.TRAIT_INFO[t]["name"], GameData.TRAIT_INFO[t]["desc"]])
		else:
			lines.append("特性：无")
		lines.append("生命 %.0f ｜ 护盾 %.0f ｜ 速度 %.2fU/秒 ｜ 赏金 %d" % [
			float(spec["max_health"]), float(spec.get("shield", 0.0)),
			float(spec["speed"]), int(spec["bounty"])])
		lines.append(_wrap_text(str(spec["desc"])))
	return lines


func _wrap_text(text: String, max_chars: int = 36) -> String:
	## 按中文标点与行宽显式分行，保证介绍文本正常换行。
	var out: Array[String] = []
	var line := ""
	for ch in text:
		line += ch
		if ch in ["。", "；", "！", "？", "\n"]:
			out.append(line.strip_edges())
			line = ""
		elif line.length() >= max_chars and ch in ["，", "、", " "]:
			out.append(line.strip_edges())
			line = ""
		elif line.length() >= max_chars + 8:
			out.append(line.strip_edges())
			line = ""
	if not line.strip_edges().is_empty():
		out.append(line.strip_edges())
	return "\n".join(out)


func _color_name(color: Color) -> String:
	for key in GameData.COLOR_INFO.keys():
		if GameData.COLOR_INFO[key]["rgb"] == color:
			return str(GameData.COLOR_INFO[key]["name"])
	return "自定义"


func _tower_pattern_color(spec: Dictionary) -> Color:
	return TowerPattern.initial_color(spec)


func _close_detail() -> void:
	if _detail_page != null:
		_detail_page.queue_free()
		_detail_page = null


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _detail_page != null:
			_close_detail()
		else:
			_back()
		get_viewport().set_input_as_handled()
