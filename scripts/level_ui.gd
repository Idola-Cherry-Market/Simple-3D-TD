extends Node
## 关卡 UI：HUD、塔列表、按钮、提示、射程显示与塔升级面板生命周期。

const LevelData := preload("res://scripts/level_data.gd")
const GameData := preload("res://scripts/game_data.gd")
const TowerIcon := preload("res://scripts/tower_icon.gd")
const TowerUpgradePanel := preload("res://scripts/tower_upgrade_panel.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")

const SPEED_OPTIONS := [1.0, 2.0, 3.0]
const LEVEL_SELECT_SCENE := "res://scenes/level_select.tscn"

var _host: Node
var _show_range := true
var _lives_label: Label
var _money_label: Label
var _wave_label: Label
var _notice_label: Label
var _notice_timer := 0.0
var _result_label: Label
var _reward_label: RichTextLabel
var _bonus_label: Label
var _hero_label: Label
var _hero_tower_label: Label
var _shared_xp_label: Label
var _hero_upgrade_button: Button
var _hero_tick := 0.0
var _hero_price := 0
var _restart_button: Button
var _next_level_button: Button
var _next_wave_button: Button
var _speed_button: Button
var _selected_tower_label: RichTextLabel
var _tower_icons: Dictionary = {}
var _upgrade_panel: Control = null
var _selected_placed_tower: Node3D
var _range_shape_node: MeshInstance3D


func setup(p_host: Node, p_show_range: bool) -> void:
	_host = p_host
	_show_range = p_show_range


func tick(delta: float) -> void:
	_hero_tick -= delta
	if _hero_tick <= 0.0:
		_hero_tick = 0.1
		_hero_label.text = _host._hero.describe()
	if _notice_timer > 0.0:
		_notice_timer -= delta
		if _notice_timer <= 0.0 and _notice_label != null:
			_notice_label.text = ""


func finish_game_ui(text: String, victory: bool, settlement: Dictionary = {}) -> void:
	_host._close_upgrade_panel()
	_host._clear_preview()
	_result_label.text = text
	_result_label.visible = true
	_restart_button.visible = true
	var ids: Array = LevelData.level_ids()
	var idx := ids.find(_host.level_id)
	_next_level_button.visible = victory and idx >= 0 and idx + 1 < ids.size()
	if _reward_label != null:
		var degree := int(settlement.get("degree", _host._bonus.get("degree", 100)))
		var flow_name := FlowLines.name_of(_host._flow_line)
		var lines: Array[String] = []
		if victory:
			var career_text := str(settlement.get("career_text", ""))
			if not career_text.is_empty():
				lines.append(career_text)
			var new_missions: Array = settlement.get("new_missions", [])
			if new_missions.is_empty():
				lines.append("流程线「%s」：本次未达成新任务；既有加成按 %d%% 生效" % [flow_name, degree])
			else:
				lines.append("「%s」新任务 · 原始奖励（本局启用 %d%%）" % [flow_name, degree])
				for m in new_missions:
					lines.append("  ✓ %s：%s" % [str(m["name"]),
						MissionData.describe_reward(m.get("reward", {}), 100)])
			var new_towers: Array = settlement.get("new_towers", [])
			if not new_towers.is_empty():
				var names: Array[String] = []
				for tid in new_towers:
					names.append(MissionData.tower_name(str(tid)))
				lines.append("新解锁塔：" + " / ".join(names))
		else:
			lines.append("流程线「%s」：任务在胜利后结算；已获得加成按 %d%% 生效" % [flow_name, degree])
		_reward_label.text = "\n".join(lines)
		_reward_label.visible = true
		_reward_label.scroll_to_line(0)
	update_hero_hud()


func clear_result() -> void:
	_result_label.visible = false
	_reward_label.visible = false
	_restart_button.visible = false
	_next_level_button.visible = false


func clear_tower_selection() -> void:
	for id in _tower_icons.keys():
		var icon: TowerIcon = _tower_icons[id]
		icon.set_selected(false)
	update_selected_tower_label()


func set_speed_button_text(index: int) -> void:
	if _speed_button != null:
		_speed_button.text = "倍速 ×%d" % int(SPEED_OPTIONS[index])

func _setup_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	_host.add_child(layer)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_bottom", 16)
	layer.add_child(margin)

	var root_layout := VBoxContainer.new()
	root_layout.name = "RootLayout"
	root_layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(root_layout)

	var layout := VBoxContainer.new()
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_layout.add_child(layout)

	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(top_row)

	var info := VBoxContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_theme_constant_override("separation", 6)
	top_row.add_child(info)

	var status_row := HBoxContainer.new()
	status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_row.add_theme_constant_override("separation", 20)
	info.add_child(status_row)

	_lives_label = _make_hud_label(20, Color(0.95, 0.45, 0.45))
	status_row.add_child(_lives_label)
	_money_label = _make_hud_label(20, Color(1.0, 0.84, 0.35))
	status_row.add_child(_money_label)
	_wave_label = _make_hud_label(20, Color(0.65, 0.85, 1.0))
	status_row.add_child(_wave_label)
	_bonus_label = _make_hud_label(20, Color(1.0, 0.86, 0.40))
	status_row.add_child(_bonus_label)
	update_flow_label()

	_hero_label = _make_hud_label(14, Color(1.0, 0.88, 0.55))
	info.add_child(_hero_label)
	_hero_price = _host._build_price(GameData.HERO_TOWER_ID)
	var hero_row := HBoxContainer.new()
	hero_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero_row.add_theme_constant_override("separation", 14)
	info.add_child(hero_row)
	_shared_xp_label = _make_hud_label(15, Color(0.65, 1.0, 0.78))
	_shared_xp_label.custom_minimum_size.x = 150
	hero_row.add_child(_shared_xp_label)
	_hero_upgrade_button = Button.new()
	_hero_upgrade_button.name = "HeroUpgradeButton"
	_hero_upgrade_button.custom_minimum_size = Vector2(172, 32)
	_hero_upgrade_button.add_theme_font_size_override("font_size", 14)
	_hero_upgrade_button.tooltip_text = "使用可分配经验升级英雄，每级提高基础伤害 4%。\n3 级解锁技能 1，10 级解锁技能 2，100 级满级。"
	_hero_upgrade_button.pressed.connect(_host._on_hero_upgrade_pressed)
	hero_row.add_child(_hero_upgrade_button)
	_hero_tower_label = _make_hud_label(14, Color(0.55, 0.92, 1.0))
	hero_row.add_child(_hero_tower_label)

	var title := _make_hud_label(26, Color(0.94, 0.96, 1.0))
	title.text = str(_host._level_cfg["name"])
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(title)

	var hint := _make_hud_label(14, Color(0.62, 0.68, 0.78))
	hint.text = "右键转头 · WASD 移动 · 空格升高 · Shift 降低 · R/M 旋转镜像 · 两次点击放塔 · 点击已建塔升级"
	info.add_child(hint)

	_notice_label = _make_hud_label(16, Color(1.0, 0.58, 0.42))
	info.add_child(_notice_label)

	var horizontal_spacer := Control.new()
	horizontal_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	horizontal_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(horizontal_spacer)

	var sidebar := PanelContainer.new()
	sidebar.name = "TowerSidebar"
	sidebar.custom_minimum_size = Vector2(260, 0)  ## 容纳每行 2 个 112px 宽塔图标
	sidebar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_row.add_child(sidebar)

	var sidebar_content := VBoxContainer.new()
	sidebar_content.add_theme_constant_override("separation", 8)
	sidebar.add_child(sidebar_content)

	_selected_tower_label = RichTextLabel.new()
	_selected_tower_label.name = "SelectedTowerLabel"
	_selected_tower_label.bbcode_enabled = true
	_selected_tower_label.fit_content = true
	_selected_tower_label.scroll_active = false
	_selected_tower_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_selected_tower_label.add_theme_font_size_override("normal_font_size", 13)
	## 固定留出 4 行高度（1 行塔名 + 3 行颜色占比），塔列表不随选中状态伸缩
	_selected_tower_label.custom_minimum_size = Vector2(0, 4 * 22)
	_selected_tower_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sidebar_content.add_child(_selected_tower_label)

	var tower_scroll := ScrollContainer.new()
	tower_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	## 不设固定最小高度，让滚动区吸收剩余空间，避免把屏幕底部按钮挤出画面
	tower_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tower_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tower_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	sidebar_content.add_child(tower_scroll)

	var scroll_content := CenterContainer.new()
	scroll_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tower_scroll.add_child(scroll_content)

	var tower_grid := GridContainer.new()
	tower_grid.columns = 2  ## 2×n 排列，每行两个塔
	tower_grid.add_theme_constant_override("h_separation", 8)
	tower_grid.add_theme_constant_override("v_separation", 6)
	tower_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll_content.add_child(tower_grid)

	var unlocked: Array = _host._save_data.get("unlocked_towers", [MissionData.DEFAULT_TOWER])
	for tower_id in GameData.TOWER_ORDER:
		var slot := _create_tower_slot(_host._tower_specs[tower_id], unlocked.has(tower_id))
		tower_grid.add_child(slot)
		_tower_icons[tower_id] = slot

	var click_tip := Label.new()
	click_tip.text = "放下塔后点击塔打开升级界面"
	click_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	click_tip.add_theme_font_size_override("font_size", 11)
	click_tip.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	click_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sidebar_content.add_child(click_tip)

	_result_label = Label.new()
	_result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_label.add_theme_font_size_override("font_size", 32)
	_result_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.4))
	_result_label.visible = false
	layout.add_child(_result_label)

	_reward_label = RichTextLabel.new()
	_reward_label.bbcode_enabled = false
	_reward_label.fit_content = false
	_reward_label.scroll_active = true
	_reward_label.custom_minimum_size = Vector2(0, 126)
	_reward_label.add_theme_font_size_override("normal_font_size", 15)
	_reward_label.add_theme_color_override("default_color", Color(0.95, 0.88, 0.65))
	_reward_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_reward_label.visible = false
	layout.add_child(_reward_label)

	var result_buttons := HBoxContainer.new()
	result_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	result_buttons.add_theme_constant_override("separation", 16)
	layout.add_child(result_buttons)

	_restart_button = Button.new()
	_restart_button.text = "重新开始"
	_restart_button.custom_minimum_size = Vector2(150, 44)
	_restart_button.add_theme_font_size_override("font_size", 18)
	_restart_button.pressed.connect(_on_restart_pressed)
	_restart_button.visible = false
	result_buttons.add_child(_restart_button)

	_next_level_button = Button.new()
	_next_level_button.text = "下一关"
	_next_level_button.custom_minimum_size = Vector2(150, 44)
	_next_level_button.add_theme_font_size_override("font_size", 18)
	_next_level_button.pressed.connect(_on_next_level_pressed)
	_next_level_button.visible = false
	result_buttons.add_child(_next_level_button)

	var bottom_row := HBoxContainer.new()
	bottom_row.name = "BottomRow"
	bottom_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	## 底部 6 个按钮独立固定高度，完全不随塔列表内容变化
	bottom_row.custom_minimum_size = Vector2(0, 88)
	bottom_row.size_flags_vertical = Control.SIZE_SHRINK_END
	root_layout.add_child(bottom_row)

	var back_button := Button.new()
	back_button.text = "返回关卡选择"
	back_button.custom_minimum_size = Vector2(170, 44)
	back_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back_button.add_theme_font_size_override("font_size", 17)
	back_button.pressed.connect(_on_back_pressed)
	bottom_row.add_child(back_button)

	var codex_button := Button.new()
	codex_button.text = "图鉴"
	codex_button.custom_minimum_size = Vector2(90, 44)
	codex_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	codex_button.add_theme_font_size_override("font_size", 17)
	codex_button.pressed.connect(_on_codex_pressed)
	bottom_row.add_child(codex_button)

	var save_btn := Button.new()
	save_btn.name = "SaveGameButton"
	save_btn.text = "保存"
	save_btn.custom_minimum_size = Vector2(80, 44)
	save_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	save_btn.add_theme_font_size_override("font_size", 16)
	save_btn.pressed.connect(func(): _host._save_game(true))
	bottom_row.add_child(save_btn)

	var load_btn := Button.new()
	load_btn.name = "LoadGameButton"
	load_btn.text = "读取"
	load_btn.custom_minimum_size = Vector2(80, 44)
	load_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	load_btn.add_theme_font_size_override("font_size", 16)
	load_btn.pressed.connect(_host._load_game)
	bottom_row.add_child(load_btn)

	var bottom_spacer := Control.new()
	bottom_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom_row.add_child(bottom_spacer)

	_speed_button = Button.new()
	_speed_button.text = "倍速 ×%d" % int(SPEED_OPTIONS[_host._speed_option_index])
	_speed_button.custom_minimum_size = Vector2(88, 88)
	_speed_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_speed_button.add_theme_font_size_override("font_size", 18)
	_speed_button.pressed.connect(_host._on_speed_pressed)
	bottom_row.add_child(_speed_button)

	_next_wave_button = Button.new()
	_next_wave_button.text = "下一波"
	_next_wave_button.custom_minimum_size = Vector2(88, 88)
	_next_wave_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_next_wave_button.add_theme_font_size_override("font_size", 18)
	_next_wave_button.pressed.connect(_host._on_next_wave_pressed)
	bottom_row.add_child(_next_wave_button)

	update_wave_button()
	update_selected_tower_label()
	update_hud()
	refresh_tower_panel()


func _make_hud_label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _create_tower_slot(tower_spec: Dictionary, unlocked: bool) -> Button:
	var id: String = tower_spec["id"]
	var price: int = _host._build_price(id)
	var icon := TowerIcon.new()
	icon.setup(tower_spec)
	icon.disabled = not unlocked
	if unlocked:
		var bonus := MissionData.tower_bonus(_host._bonus, id)
		icon.tooltip_text = "%s · %s\n伤害 %.1f / 攻速 %.2f / 射程 %.1fU\n价格 %d%s" % [
			tower_spec["name"], GameData.color_text(tower_spec["color_weights"]),
			float(tower_spec["base_damage"]) * (1.0 + float(bonus.get("damage_mul", 0))),
			float(tower_spec["fire_rate"]) * (1.0 + float(bonus.get("fire_rate_mul", 0))),
			float(tower_spec["range"]) * (1.0 + float(bonus.get("range_mul", 0))), price,
			("（已降价）" if price < int(tower_spec["price"]) else "")
		]
	else:
		icon.tooltip_text = "%s · 未解锁\n%s" % [
			tower_spec["name"], MissionData.unlock_hint(id)]
	icon.pressed.connect(func(): on_tower_icon_pressed(id))

	var price_label := Label.new()
	price_label.text = str(price) if unlocked else "未解锁"
	price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	price_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	price_label.add_theme_font_size_override("font_size", 14)
	price_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	price_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	price_label.offset_left = 0.0
	price_label.offset_right = 0.0
	price_label.offset_top = -22.0
	price_label.offset_bottom = -2.0
	icon.add_child(price_label)
	return icon


func on_tower_icon_pressed(tower_id: String) -> void:
	_host._play("ui")
	_host._clear_preview()
	if _host._selected_tower_id == tower_id:
		_host._selected_tower_id = ""
	else:
		_host._selected_tower_id = tower_id
		close_upgrade_panel()
	for id in _tower_icons.keys():
		var icon: TowerIcon = _tower_icons[id]
		icon.set_selected(id == _host._selected_tower_id)
	update_selected_tower_label()


func update_hud() -> void:
	if _lives_label != null:
		_lives_label.text = "生命 %d" % _host._lives
	if _money_label != null:
		_money_label.text = "金钱 %d" % _host._money
	if _wave_label != null:
		_wave_label.text = "波次 %d / %d" % [_host._wave_index, _host._level_cfg["waves"].size()]
	update_flow_label()
	update_hero_hud()


func update_flow_label() -> void:
	if _bonus_label == null:
		return
	var flow: String = str(_host._flow_line)
	var degree := int(_host._bonus.get("degree", 100))
	var text := "%s · 加成 %d%%" % [FlowLines.name_of(flow), degree]
	if not _host._is_custom_level:
		text += " · 压力 %d" % int(_host._save_data.get("pressure", 0))
	if flow == FlowLines.INCREMENTAL:
		text += " · 敌人 ×%.2f" % FlowLines.enemy_stat_multiplier(flow, _host._wave_index)
	_bonus_label.text = text


func refresh_upgrade_panel_affordability() -> void:
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.refresh_affordability()


func on_tower_experience_changed(tower: Node3D) -> void:
	## 塔经验变化：若升级面板正打开着这座塔，则刷新面板的经验显示。
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.on_tower_experience_changed(tower)


func update_hero_hud() -> void:
	if _hero_label == null or _host._hero == null:
		return
	_hero_label.text = _host._hero.describe()
	_hero_tower_label.text = "H 英雄塔 %d/%d · %d 金币 · 每 %d 波 +1" % [
		_host._hero_tower_charges, _host.HERO_TOWER_MAX_CHARGES,
		_hero_price, _host.HERO_TOWER_WAVE_INTERVAL]
	refresh_shared_xp()


func refresh_shared_xp() -> void:
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.refresh_shared_xp()
	_shared_xp_label.text = "可分配经验 %.1f" % _host._shared_xp
	var cost: int = _host._hero.level_cost()
	_hero_upgrade_button.text = "英雄已满级" if cost == 0 else "K 升级英雄 · %d 经验" % cost
	_hero_upgrade_button.disabled = _host._game_over or cost == 0 or _host._shared_xp < cost


func update_selected_tower_label() -> void:
	if _selected_tower_label == null:
		return
	if _host._selected_tower_id == GameData.HERO_TOWER_ID:
		_selected_tower_label.text = "[color=#ffe070]%s[/color]\n[color=#9eabbd]%d 金币 · 1 次部署[/color]" % [
			_host._tower_specs[GameData.HERO_TOWER_ID]["name"], _hero_price]
		return
	if _host._selected_tower_id != "":
		var spec: Dictionary = _host._tower_specs[_host._selected_tower_id]
		var weights: Dictionary = spec["color_weights"]
		_selected_tower_label.text = "%s\n%s" % [
			GameData.tower_name_rich_text(spec),
			GameData.color_rich_text(weights)
		]
	else:
		_selected_tower_label.text = "[color=#9eabbd]未选择建造塔[/color]"


func update_wave_button() -> void:
	if _next_wave_button == null:
		return
	if not _host._game_over and _host._wave_index < _host._level_cfg["waves"].size() and not _host._wave_active:
		_next_wave_button.disabled = false
		_next_wave_button.text = "下一波"
	else:
		_next_wave_button.disabled = true
		_next_wave_button.text = "进行中" if _host._wave_active else "已完成"


func show_notice(text: String) -> void:
	if _notice_label == null:
		return
	_notice_label.text = text
	_notice_timer = 2.2


func refresh_tower_panel() -> void:
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.refresh()
	else:
		select_placed_tower(null)


func open_upgrade_panel(tower: Node3D) -> void:
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.queue_free()
		_upgrade_panel = null
	var panel := TowerUpgradePanel.new()
	panel.name = "TowerUpgradePanel"
	_host.add_child(panel)
	panel.open(_host, tower, Callable(self, "close_upgrade_panel"))
	_upgrade_panel = panel
	select_placed_tower(tower)
	update_range_shape()


func close_upgrade_panel() -> void:
	if _upgrade_panel != null and is_instance_valid(_upgrade_panel):
		_upgrade_panel.queue_free()
		_upgrade_panel = null
	select_placed_tower(null)


func select_placed_tower(tower: Node3D) -> void:
	_selected_placed_tower = tower
	if tower == null or not _show_range:
		if _range_shape_node != null:
			_range_shape_node.visible = false
		return
	if _range_shape_node != null:
		_range_shape_node.queue_free()
		_range_shape_node = null
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.45, 0.85, 1.0, 0.12)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var node := MeshInstance3D.new()
	node.name = "RangeShape"
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(node)
	_range_shape_node = node
	update_range_shape()


func update_range_shape() -> void:
	if _range_shape_node == null or _selected_placed_tower == null or not is_instance_valid(_selected_placed_tower):
		return
	var tower = _selected_placed_tower
	if tower.range_shape == "cylinder":
		var cyl := CylinderMesh.new()
		cyl.radius = tower.range
		cyl.height = 400.0
		_range_shape_node.mesh = cyl
	else:
		var sphere := SphereMesh.new()
		sphere.radius = tower.range
		sphere.height = tower.range * 2.0
		_range_shape_node.mesh = sphere
	_range_shape_node.global_position = tower.get_center()
	_range_shape_node.visible = true


func _on_restart_pressed() -> void:
	get_tree().reload_current_scene()


func _on_next_level_pressed() -> void:
	var ids: Array = LevelData.level_ids()
	var idx := ids.find(_host.level_id)
	if idx >= 0 and idx + 1 < ids.size():
		get_tree().change_scene_to_file("res://scenes/level_%s.tscn" % str(ids[idx + 1]).replace(".", "_"))


func _on_codex_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/codex.tscn")


func _on_back_pressed() -> void:
	if _host._is_custom_level:
		await get_tree().process_frame
		get_tree().change_scene_to_file("res://scenes/level_editor.tscn")
		return
	get_tree().change_scene_to_file(LEVEL_SELECT_SCENE)
