extends Node
## 关卡编辑器 UI：左侧仅保留「选择 / 放置 / 删除」三种模式；
## 地面/支撑方块与全部方向物件按钮统一放在屏幕下方的方块栏；
## 按 E 打开的文件与地图信息菜单（编辑 ID/名称/简介及导入/导出/模板/存档管理，不含体素与路径编辑）。

const LevelData := preload("res://scripts/level_data.gd")
const VoxelOps := preload("res://scripts/voxel_ops.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")

const U := LevelData.U
const TEXT_COLOR := Color(0.92, 0.95, 1.0)
const MUTED_COLOR := Color(0.62, 0.68, 0.8)
const ACCENT_COLOR := Color(0.35, 0.75, 1.0)
const ERROR_COLOR := Color(1.0, 0.45, 0.45)
const BG_COLOR := Color(0.04, 0.06, 0.11, 0.90)

var _host: Node
var cfg: Dictionary = {}
var _menu_open := false

var _menu_root: Control
var _hud_root: Control
var _axes_gizmo: Control
var _status_label: Label
var _validation_label: Label
var _menu_status_label: Label
var _file_path_label: Label
var _target_label: Label
var _mode_label: Label
var _mode_buttons: Array[Button] = []
var _kind_buttons: Array[Button] = []
var _marker_buttons: Array[Button] = []
var _air_controls: HBoxContainer
var _air_height_label: Label
var _extend_panel: Panel
var _builtin_option: OptionButton
var _saved_option: OptionButton
var _round_group_option: OptionButton
var _round_group_desc: Label
var _round_start_spin: SpinBox
var _round_count_spin: SpinBox
var _updating_round_controls := false
var _file_dialog: FileDialog
var _name_edit: LineEdit
var _id_edit: LineEdit
var _desc_edit: LineEdit
var _updating_meta := false
var _ground_count_cache := 0
var _load_serial := 0
var _confirm_dialog: ConfirmationDialog
var _pending_confirmed_action: Callable = Callable()
var _unsaved_guard_enabled := true
var _opened_file_id := ""


func setup(p_host: Node) -> void:
	_host = p_host
	_build_ui()
	refresh_saved_levels()


func load_cfg(p_cfg: Dictionary, opened_file_id: String = "") -> void:
	cfg = p_cfg.duplicate(true)
	_load_serial += 1
	# 文件来源与编辑中的地图 ID 独立，模板和新建地图尚无来源文件。
	_opened_file_id = opened_file_id
	_ground_count_cache = VoxelOps.voxel_count(cfg)
	_refresh_all()


func get_opened_file_id() -> String:
	return _opened_file_id


func get_load_serial() -> int:
	## 每次 load_cfg 自增；编辑器据此识别外部整体换图并刷新地面体素缓存。
	return _load_serial


func set_ground_count(count: int) -> void:
	_ground_count_cache = count


func get_cfg() -> Dictionary:
	return cfg


func is_menu_open() -> bool:
	return _menu_open


func toggle_menu() -> void:
	_menu_open = not _menu_open
	_menu_root.visible = _menu_open
	# 打开 E 菜单时隐藏 HUD（左侧模式栏/回合组栏、左上信息、热键栏等），
	# 避免左侧 UI 遮挡菜单，同时把菜单提到最上层保证按钮可点。
	if _hud_root != null:
		_hud_root.visible = not _menu_open
	if _menu_open:
		var layer := _menu_root.get_parent()
		if layer is CanvasLayer:
			(layer as CanvasLayer).move_child(_menu_root, -1)
		_update_file_path()
		refresh_saved_levels()
		refresh_meta_fields()
	elif get_viewport() != null:
		get_viewport().gui_release_focus()


func show_extend_panel(screen_pos: Vector2, show: bool) -> void:
	if _extend_panel == null:
		return
	_extend_panel.visible = show
	if not show:
		return
	var vp := get_viewport().get_visible_rect().size
	var sz := _extend_panel.size
	if sz.x < 10.0 or sz.y < 10.0:
		sz = Vector2(260.0, 160.0)
	var p := screen_pos + Vector2(18.0, -80.0)
	p.x = clampf(p.x, 8.0, maxf(8.0, vp.x - sz.x - 8.0))
	p.y = clampf(p.y, 52.0, maxf(52.0, vp.y - sz.y - 96.0))
	_extend_panel.position = p


func update_target_info(voxel: Variant, normal: Vector3i,
		previewing: bool = false, support_hit: bool = false, valid: bool = true) -> void:
	if _target_label == null:
		return
	var info := "指向：%s" % ("方向物件预览" if previewing else "方块选择")
	if previewing:
		info += "\n【预览中】再次单击同一位置放置"
	elif voxel is Vector3i:
		info += "\n%s方块：(%d, %d, %d)  面：(%d, %d, %d)" % [
			"支撑" if support_hit else "地面", voxel.x, voxel.y, voxel.z,
			normal.x, normal.y, normal.z]
		if not valid:
			info += "\n需贴合已有方块才能放置"
	var group_id := RoundGroups.spawn_group_id(cfg)
	var wave_info := "波次 %d" % (cfg.get("waves", []) as Array).size()
	if not group_id.is_empty():
		var r := RoundGroups.range_of(group_id, cfg)
		wave_info = "回合组 %s 第 %d–%d 回合" % [
			str(RoundGroups.get_group(group_id).get("name", group_id)), r[0], r[1]]
	info += "\n地面 %d 格 · 路径 %d 点 · %s" % [
		_ground_count_cache, cfg.get("path", []).size(), wave_info]
	if _target_label.text != info:
		_target_label.text = info


func set_air_height(height: int, enabled: bool) -> void:
	_air_controls.visible = enabled
	_air_height_label.text = "空中 Y %d" % height


func update_air_target(cell: Variant, start: Variant = null) -> void:
	var info := "空中网格  [ 降低 · ] 升高"
	info += "\n指向 %s" % cell if cell != null else "\n请将镜头转向当前高度平面"
	if start != null:
		info += "\n航段起点 %s" % start
	_target_label.text = info


func set_status(text: String, is_error: bool = false) -> void:
	var color := ERROR_COLOR if is_error else ACCENT_COLOR
	if _status_label != null:
		if _status_label.text != text:
			_status_label.text = text
		_status_label.add_theme_color_override("font_color", color)
	if _menu_status_label != null:
		if _menu_status_label.text != text:
			_menu_status_label.text = text
		_menu_status_label.add_theme_color_override("font_color", color)


func set_validation(text: String, is_error: bool = false) -> void:
	## 常驻校验状态行：与一次性操作反馈分开，互不覆盖。
	if _validation_label == null:
		return
	if _validation_label.text != text:
		_validation_label.text = text
	_validation_label.add_theme_color_override(
		"font_color", ERROR_COLOR if is_error else Color(0.72, 0.82, 0.9))


func play_current() -> void:
	_on_test_pressed()


func refresh_lists() -> void:
	_update_file_path()
	refresh_saved_levels()


func set_mode(mode: int) -> void:
	for i in _mode_buttons.size():
		_mode_buttons[i].set_pressed(i == mode)
	_mode_label.text = "两次点击框选区域" if mode != 1 else "先选种类，再框选区域"


func set_mode_info(text: String) -> void:
	if _mode_label != null:
		_mode_label.text = text


func set_place_kind(kind: int) -> void:
	for i in _kind_buttons.size():
		_kind_buttons[i].set_pressed(i == kind)
	if kind >= 0:
		for i in _marker_buttons.size():
			_marker_buttons[i].set_pressed(false)


func set_marker_kind(kind: int) -> void:
	## kind=-1 表示不在方向物件模式；其余高亮对应按钮。
	for i in _marker_buttons.size():
		_marker_buttons[i].set_pressed(i == kind)
	if kind >= 0:
		for i in _kind_buttons.size():
			_kind_buttons[i].set_pressed(false)


func set_round_group_option(group_id: String, max_rounds: int = 0) -> void:
	if _round_group_option == null:
		return
	var idx := 0
	for i in _round_group_option.item_count:
		if str(_round_group_option.get_item_metadata(i)) == group_id:
			idx = i
			break
	if _round_group_option.selected != idx:
		_round_group_option.select(idx)
	if max_rounds <= 0:
		max_rounds = (RoundGroups.get_group(group_id).get("waves", []) as Array).size()
	_apply_round_spin_limits(maxi(1, max_rounds))
	_refresh_round_group_desc(group_id)


func set_round_range(start: int, count: int, max_rounds: int = 0) -> void:
	if _round_start_spin == null or _round_count_spin == null:
		return
	_updating_round_controls = true
	if max_rounds <= 0:
		max_rounds = int(_round_start_spin.max_value)
	_apply_round_spin_limits(maxi(1, max_rounds))
	_round_start_spin.value = clampi(start, 1, int(_round_start_spin.max_value))
	_round_count_spin.value = clampi(count if count > 0 else max_rounds,
		1, int(_round_count_spin.max_value))
	_updating_round_controls = false
	_refresh_round_group_desc(str(_round_group_option.get_item_metadata(
		_round_group_option.selected)) if _round_group_option != null and _round_group_option.selected >= 0 else "")


func _apply_round_spin_limits(max_rounds: int) -> void:
	for spin in [_round_start_spin, _round_count_spin]:
		if spin != null:
			spin.max_value = max_rounds


func _on_round_range_spin_changed(_value: float) -> void:
	if _updating_round_controls or _host == null:
		return
	_host.on_round_range_selected(int(_round_start_spin.value), int(_round_count_spin.value))


func _refresh_round_group_desc(group_id: String) -> void:
	if _round_group_desc == null or _round_start_spin == null:
		return
	var group: Dictionary = RoundGroups.get_group(group_id)
	if group.is_empty():
		_round_group_desc.text = "使用关卡自身波次"
		return
	var total := (group.get("waves", []) as Array).size()
	var start := clampi(int(_round_start_spin.value), 1, maxi(1, total))
	var count := clampi(int(_round_count_spin.value), 1, maxi(1, total))
	var end := mini(total, start + count - 1)
	_round_group_desc.text = "第 %d–%d 回合（共 %d）· %s" % [
		start, end, total, str(group.get("name", group_id))]


func selected_builtin_id() -> String:
	return str(_builtin_option.get_item_metadata(_builtin_option.selected)) if _builtin_option.selected >= 0 else "0.0"


func selected_saved_id() -> String:
	return str(_saved_option.get_item_metadata(_saved_option.selected)) if _saved_option.selected >= 0 else ""


func refresh_saved_levels() -> void:
	if _saved_option == null:
		return
	var previous := selected_saved_id()
	_saved_option.clear()
	var ids := CustomLevelStore.list_ids()
	if ids.is_empty():
		_saved_option.add_item("（暂无自定义关卡）")
		_saved_option.set_item_metadata(0, "")
		return
	for id in ids:
		_saved_option.add_item(id)
		_saved_option.set_item_metadata(_saved_option.item_count - 1, id)
	var idx := ids.find(previous)
	_saved_option.select(idx if idx >= 0 else 0)


func _notify_changed() -> void:
	_host.on_cfg_changed()


func _refresh_all() -> void:
	_update_file_path()
	refresh_saved_levels()
	refresh_meta_fields()


func _update_file_path() -> void:
	if _file_path_label != null:
		_file_path_label.text = "当前地图文件：\n" + CustomLevelStore.id_to_file(str(cfg.get("id", "")))


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "EditorCanvas"
	_host.add_child(layer)

	_menu_root = Control.new()
	_menu_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_menu_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_root.visible = false
	layer.add_child(_menu_root)
	_build_menu_panel(_menu_root)
	_init_builtin_options()

	_hud_root = Control.new()
	_hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_hud_root)
	_build_hud()
	layer.move_child(_menu_root, -1)

	_confirm_dialog = ConfirmationDialog.new()
	_confirm_dialog.name = "EditorConfirmDialog"
	_confirm_dialog.ok_button_text = "确定"
	_confirm_dialog.cancel_button_text = "取消"
	_confirm_dialog.confirmed.connect(confirm_pending)
	_confirm_dialog.canceled.connect(cancel_pending)
	_host.add_child(_confirm_dialog)


func _anchor(ctrl: Control, al: float, at: float, ar: float, ab: float,
		ol: float, ot: float, or_: float, ob: float) -> void:
	ctrl.anchor_left = al
	ctrl.anchor_top = at
	ctrl.anchor_right = ar
	ctrl.anchor_bottom = ab
	ctrl.offset_left = ol
	ctrl.offset_top = ot
	ctrl.offset_right = or_
	ctrl.offset_bottom = ob


func _build_hud() -> void:
	# 右下关卡 XYZ 坐标轴（替代准星，随相机朝向投影世界轴向，置于底部方块栏上方）
	_axes_gizmo = AxesGizmo.new()
	_axes_gizmo.name = "LevelAxesGizmo"
	_axes_gizmo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_anchor(_axes_gizmo, 1.0, 1.0, 1.0, 1.0, -152.0, -326.0, -18.0, -202.0)
	_hud_root.add_child(_axes_gizmo)

	# 左上坐标与统计
	var info_panel := PanelContainer.new()
	var info_style := StyleBoxFlat.new()
	info_style.bg_color = BG_COLOR
	info_style.set_content_margin_all(8)
	info_panel.add_theme_stylebox_override("panel", info_style)
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_anchor(info_panel, 0.0, 0.0, 0.0, 0.0, 14.0, 14.0, 408.0, 152.0)
	_hud_root.add_child(info_panel)
	_target_label = _make_label("", 14, TEXT_COLOR)
	info_panel.add_child(_target_label)

	_build_mode_panel(_hud_root)
	_build_bottom_bar(_hud_root)
	_build_extend_panel(_hud_root)

	# 顶部操作反馈 + 其下常驻校验状态（分开两行，避免提交反馈被校验结果覆盖）
	_status_label = _make_label("", 16, ACCENT_COLOR)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_anchor(_status_label, 0.0, 0.0, 1.0, 0.0, 0.0, 8.0, 0.0, 36.0)
	_hud_root.add_child(_status_label)
	_validation_label = _make_label("", 13, Color(0.72, 0.82, 0.9))
	_validation_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_anchor(_validation_label, 0.0, 0.0, 1.0, 0.0, 0.0, 36.0, 0.0, 64.0)
	_hud_root.add_child(_validation_label)


func _apply_toggle_style(btn: Button) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.12, 0.17, 0.94)
	normal.border_color = Color(0.38, 0.42, 0.52)
	normal.border_width_left = 2
	normal.border_width_top = 2
	normal.border_width_right = 2
	normal.border_width_bottom = 2
	normal.set_content_margin_all(6)
	var pressed := StyleBoxFlat.new()
	pressed.bg_color = Color(0.28, 0.24, 0.12, 0.98)
	pressed.border_color = Color(1.0, 0.86, 0.32)
	pressed.border_width_left = 2
	pressed.border_width_top = 2
	pressed.border_width_right = 2
	pressed.border_width_bottom = 2
	pressed.set_content_margin_all(6)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("pressed", pressed)


func _build_mode_panel(root: Control) -> void:
	## 左侧仅保留三种模式：选择 / 放置 / 删除；放置与删除均需先选种类，且只对所选种类生效。
	var panel := PanelContainer.new()
	panel.name = "BlockModePanel"
	var st := StyleBoxFlat.new()
	st.bg_color = BG_COLOR
	st.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", st)
	_anchor(panel, 0.0, 0.0, 0.0, 0.0, 14.0, 168.0, 140.0, 350.0)
	root.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	panel.add_child(body)
	var title := _make_label("模式", 16, ACCENT_COLOR)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(title)
	var names := ["选择", "放置", "删除"]
	for i in names.size():
		var btn := _make_button(names[i], 96, 38)
		btn.toggle_mode = true
		_apply_toggle_style(btn)
		var idx := i
		btn.pressed.connect(func(): _host.on_mode_pressed(idx))
		body.add_child(btn)
		_mode_buttons.append(btn)
	_mode_label = _make_label("两次点击框选区域", 12, MUTED_COLOR)
	_mode_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mode_label.custom_minimum_size = Vector2(104, 48)
	body.add_child(_mode_label)
	_mode_buttons[0].button_pressed = true


func _build_bottom_bar(root: Control) -> void:
	## 屏幕下方统一放置全部方块与方向物件按钮；不再保留旧热键栏中的无用工具。
	var panel := PanelContainer.new()
	panel.name = "BottomBlockBar"
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.03, 0.04, 0.07, 0.90)
	st.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", st)
	_anchor(panel, 0.0, 1.0, 1.0, 1.0, 0.0, -116.0, 0.0, 0.0)
	root.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	panel.add_child(body)

	var block_row := HBoxContainer.new()
	block_row.alignment = BoxContainer.ALIGNMENT_CENTER
	block_row.add_theme_constant_override("separation", 8)
	body.add_child(block_row)
	block_row.add_child(_make_label("方块 / 方向物件", 13, MUTED_COLOR))
	var kinds := ["地面方块", "支撑方块"]
	for i in kinds.size():
		var btn := _make_button(kinds[i], 94, 40)
		btn.toggle_mode = true
		_apply_toggle_style(btn)
		var idx := i
		btn.pressed.connect(func(): _host.on_kind_pressed(idx))
		btn.tooltip_text = "选中种类「%s」；放置/删除均只作用于当前选中种类" % kinds[idx]
		block_row.add_child(btn)
		_kind_buttons.append(btn)
	var marker_names := PathMarkers.KIND_NAMES
	for i in marker_names.size():
		var btn := _make_button(marker_names[i], 98, 40)
		btn.toggle_mode = true
		_apply_toggle_style(btn)
		btn.tooltip_text = "选中种类「%s」；放置/删除均只作用于当前选中种类" % marker_names[i]
		var idx := i + 2
		btn.pressed.connect(func(): _host.on_kind_pressed(idx))
		block_row.add_child(btn)
		_marker_buttons.append(btn)
	_kind_buttons[0].button_pressed = true

	# 第二行：固定回合组选择与操作提示（左侧只保留模式栏）
	var sub_row := HBoxContainer.new()
	sub_row.alignment = BoxContainer.ALIGNMENT_CENTER
	sub_row.add_theme_constant_override("separation", 10)
	body.add_child(sub_row)
	sub_row.add_child(_make_label("出怪口固定回合组", 13, ACCENT_COLOR))
	_round_group_option = OptionButton.new()
	_round_group_option.custom_minimum_size = Vector2(150, 28)
	_round_group_option.add_theme_font_size_override("font_size", 13)
	for id in RoundGroups.ids():
		_round_group_option.add_item(str(RoundGroups.get_group(id).get("name", id)))
		_round_group_option.set_item_metadata(_round_group_option.item_count - 1, id)
	var on_selected := func(idx: int):
		if idx >= 0:
			_host.on_round_group_selected(str(_round_group_option.get_item_metadata(idx)))
	_round_group_option.item_selected.connect(on_selected)
	sub_row.add_child(_round_group_option)
	sub_row.add_child(_make_label("起始", 12, MUTED_COLOR))
	_round_start_spin = _make_round_spin()
	_round_start_spin.value_changed.connect(_on_round_range_spin_changed)
	sub_row.add_child(_round_start_spin)
	sub_row.add_child(_make_label("回合数", 12, MUTED_COLOR))
	_round_count_spin = _make_round_spin()
	_round_count_spin.value_changed.connect(_on_round_range_spin_changed)
	sub_row.add_child(_round_count_spin)
	_round_group_desc = _make_label("", 12, MUTED_COLOR)
	_round_group_desc.custom_minimum_size = Vector2(200, 24)
	sub_row.add_child(_round_group_desc)
	_air_controls = HBoxContainer.new()
	_air_controls.visible = false
	sub_row.add_child(_air_controls)
	_air_height_label = _make_label("", 14, ACCENT_COLOR)
	_air_controls.add_child(_air_height_label)
	for amount in [-1, 1]:
		var button := _make_button("−" if amount < 0 else "+", 32, 30)
		button.tooltip_text = "切换空中编辑层（[ 降低，] 升高），可在选择航段起点后切换"
		button.pressed.connect(_host.shift_air_height.bind(amount))
		_air_controls.add_child(button)
	var help := _make_label("E 菜单 · Ctrl+S 保存 · Ctrl+Z 撤销", 12, MUTED_COLOR)
	help.clip_text = true
	help.tooltip_text = "左栏切换选择/放置/删除；底部栏选种类；R 旋转 90°、Q 对称；E 文件菜单；Ctrl+S 保存、Ctrl+Z/Ctrl+Y 撤销重做；Esc 先取消选区/预览，再按返回主菜单（未保存会询问）"
	help.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sub_row.add_child(help)
	set_round_group_option(RoundGroups.DEFAULT_ID)
	set_round_range(1, RoundGroups.default_count(RoundGroups.DEFAULT_ID))


func _make_round_spin() -> SpinBox:
	var spin := SpinBox.new()
	spin.custom_minimum_size = Vector2(66, 28)
	spin.min_value = 1
	spin.max_value = 100
	spin.step = 1
	spin.value = 1
	spin.add_theme_font_size_override("font_size", 13)
	return spin


func _build_extend_panel(root: Control) -> void:
	_extend_panel = Panel.new()
	_extend_panel.name = "ExtendPanel"
	_extend_panel.custom_minimum_size = Vector2(260, 160)
	_extend_panel.size = Vector2(260, 160)
	_extend_panel.visible = false
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.05, 0.06, 0.10, 0.96)
	st.border_color = Color(1.0, 0.86, 0.32)
	st.border_width_left = 2
	st.border_width_top = 2
	st.border_width_right = 2
	st.border_width_bottom = 2
	st.set_content_margin_all(8)
	_extend_panel.add_theme_stylebox_override("panel", st)
	root.add_child(_extend_panel)
	# 显式定位按钮：确定在正中，X/Y/Z 延长与取消分别在四角。
	var body := Control.new()
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_extend_panel.add_child(body)
	var corners := [
		["X 延长", Vector2(8.0, 8.0)],
		["Y 延长", Vector2(180.0, 8.0)],
		["Z 延长", Vector2(8.0, 120.0)],
		["取消", Vector2(180.0, 120.0)]
	]
	for i in corners.size():
		var btn := _make_button(str(corners[i][0]), 72, 32)
		btn.position = corners[i][1]
		if i < 3:
			var ax := i
			btn.tooltip_text = "左键沿 %s 轴正向延长，右键沿 %s 轴反向延长；随后移动鼠标实时调整长度，单击结束调整" % ["XYZ"[ax], "XYZ"[ax]]
			btn.pressed.connect(func(): _host.on_extend_pressed(ax, false))
			btn.gui_input.connect(func(ev):
				if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_RIGHT and ev.pressed:
					_host.on_extend_pressed(ax, true)
					get_viewport().set_input_as_handled()
			)
		else:
			btn.pressed.connect(func(): _host.on_region_cancel())
		body.add_child(btn)
	var ok := _make_button("确定", 80, 36)
	ok.position = Vector2(90.0, 62.0)
	ok.pressed.connect(func(): _host.on_region_confirm())
	body.add_child(ok)


func _build_menu_panel(root: Control) -> void:
	## 左右悬浮面板，中间视野完全留空；仅含文件与关卡管理，不含地图内容编辑。
	var margin_x := 16.0
	var margin_y := 48.0
	var panel_w := 356.0
	var left := _make_scroll_panel("关卡编辑器 · 背包菜单（E 关闭）",
		0.0, 0.0, 0.0, 1.0, margin_x, margin_y, margin_x + panel_w, -margin_y)
	var left_root: VBoxContainer = left.get_meta("root")
	_menu_status_label = _make_label("", 13, ACCENT_COLOR)
	_menu_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_menu_status_label.custom_minimum_size = Vector2(280, 36)
	left_root.add_child(_menu_status_label)
	var left_body: VBoxContainer = left.get_meta("body")
	_build_template_section(left_body)
	_build_saved_section(left_body)
	root.add_child(left)

	var right := _make_scroll_panel("地图文件",
		1.0, 0.0, 1.0, 1.0, -(margin_x + panel_w), margin_y, -margin_x, -margin_y)
	var right_root: VBoxContainer = right.get_meta("root")
	_file_path_label = _make_label("", 13, MUTED_COLOR)
	_file_path_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_file_path_label.custom_minimum_size = Vector2(280, 44)
	right_root.add_child(_file_path_label)
	var right_body: VBoxContainer = right.get_meta("body")
	_build_meta_section(right_body)
	_section_title(right_body, "导入 / 导出")
	var io_row := HBoxContainer.new()
	io_row.add_theme_constant_override("separation", 8)
	var export_btn := _make_button("导出地图文件", 140, 34)
	export_btn.pressed.connect(_on_export_pressed)
	io_row.add_child(export_btn)
	var import_btn := _make_button("导入地图文件", 140, 34)
	import_btn.pressed.connect(_on_import_pressed)
	io_row.add_child(import_btn)
	right_body.add_child(io_row)
	var file_actions := HBoxContainer.new()
	file_actions.add_theme_constant_override("separation", 6)
	var save_btn := _make_button("保存关卡", 96, 34)
	save_btn.pressed.connect(_on_save_pressed)
	file_actions.add_child(save_btn)
	var test_btn := _make_button("试玩关卡", 96, 34)
	test_btn.pressed.connect(_on_test_pressed)
	file_actions.add_child(test_btn)
	var back_btn := _make_button("返回主菜单", 116, 34)
	back_btn.pressed.connect(_on_back_pressed)
	file_actions.add_child(back_btn)
	right_root.add_child(file_actions)
	root.add_child(right)


func _build_template_section(body: VBoxContainer) -> void:
	_section_title(body, "内置模板")
	body.add_child(_make_label("从内置关卡复制为模板", 14, MUTED_COLOR))
	_builtin_option = OptionButton.new()
	_builtin_option.add_theme_font_size_override("font_size", 14)
	body.add_child(_builtin_option)
	var from_builtin := _make_button("载入内置模板", 160, 32)
	from_builtin.pressed.connect(func():
		guard_unsaved("载入内置模板", func():
			var template := CustomLevelStore.from_builtin(selected_builtin_id())
			if _host != null and _host.has_method("load_editor_cfg"):
				_host.load_editor_cfg(template)
			else:
				load_cfg(template)
				_notify_changed()
			set_status("已载入内置关卡模板副本（ID 可在右侧「地图信息」中修改）")
		)
	)
	body.add_child(from_builtin)


func _build_saved_section(body: VBoxContainer) -> void:
	_section_title(body, "已保存地图文件")
	body.add_child(_make_label("选择并打开 / 删除自定义关卡", 14, MUTED_COLOR))
	_saved_option = OptionButton.new()
	_saved_option.custom_minimum_size = Vector2(0, 32)
	_saved_option.add_theme_font_size_override("font_size", 14)
	body.add_child(_saved_option)
	var saved_actions := HBoxContainer.new()
	var open_btn := _make_button("打开", 90, 32)
	open_btn.pressed.connect(_on_open_pressed)
	saved_actions.add_child(open_btn)
	var del_btn := _make_button("删除", 90, 32)
	del_btn.pressed.connect(_on_delete_pressed)
	saved_actions.add_child(del_btn)
	body.add_child(saved_actions)
	var new_btn := _make_button("新建默认关卡", 160, 32)
	new_btn.pressed.connect(func():
		guard_unsaved("新建默认关卡", func():
			if _host != null and _host.has_method("load_editor_cfg"):
				_host.load_editor_cfg(CustomLevelStore.default_cfg())
			else:
				load_cfg(CustomLevelStore.default_cfg())
				_notify_changed()
			set_status("已新建关卡模板")
		)
	)
	body.add_child(new_btn)


func _make_scroll_panel(title: String, al: float, at: float, ar: float, ab: float,
		ol: float, ot: float, or_: float, ob: float) -> PanelContainer:
	var panel := PanelContainer.new()
	_anchor(panel, al, at, ar, ab, ol, ot, or_, ob)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = BG_COLOR
	style.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", style)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(root)
	var title_label := _make_label(title, 16, ACCENT_COLOR)
	title_label.custom_minimum_size = Vector2(280, 0)
	root.add_child(title_label)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(body)
	panel.set_meta("root", root)
	panel.set_meta("body", body)
	return panel


func _make_label(text: String, size: int = 15, color: Color = TEXT_COLOR) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_button(text: String, width: int = -1, height: int = 34) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.add_theme_font_size_override("font_size", 15)
	if width > 0:
		btn.custom_minimum_size = Vector2(width, height)
	return btn


func _make_separator() -> Control:
	## 垂直容器中的细横线分隔条：宽撑满、高 2px。
	var sep := ColorRect.new()
	sep.color = Color(0.25, 0.32, 0.45, 0.85)
	sep.custom_minimum_size = Vector2(0, 2)
	sep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


func _section_title(body: VBoxContainer, text: String) -> void:
	body.add_child(_make_separator())
	body.add_child(_make_label(text, 17, ACCENT_COLOR))


func _build_meta_section(body: VBoxContainer) -> void:
	_section_title(body, "地图信息")
	var rows := [
		["名称", "地图名称（不能为空）"],
		["地图 ID", "字母/数字/点/下划线/连字符，且不能与内置关卡重复"],
		["简介", "地图简介描述"]
	]
	var edits: Array[LineEdit] = []
	for entry in rows:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := _make_label(str(entry[0]), 13, MUTED_COLOR)
		lbl.custom_minimum_size = Vector2(52, 28)
		row.add_child(lbl)
		var le := LineEdit.new()
		le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		le.custom_minimum_size = Vector2(0, 30)
		le.placeholder_text = str(entry[1])
		le.tooltip_text = str(entry[1])
		le.text_changed.connect(_on_meta_text_changed)
		row.add_child(le)
		body.add_child(row)
		edits.append(le)
	_name_edit = edits[0]
	_id_edit = edits[1]
	_desc_edit = edits[2]


func refresh_meta_fields() -> void:
	if _name_edit == null:
		return
	_updating_meta = true
	_name_edit.text = str(cfg.get("name", ""))
	_id_edit.text = str(cfg.get("id", ""))
	_desc_edit.text = str(cfg.get("desc", ""))
	_updating_meta = false


func _on_meta_text_changed(_new_text: String) -> void:
	if _updating_meta or _name_edit == null:
		return
	cfg["name"] = _name_edit.text
	cfg["id"] = _id_edit.text
	cfg["desc"] = _desc_edit.text
	_update_file_path()
	if _host != null and _host.has_method("on_meta_edited"):
		_host.on_meta_edited()


func request_confirmation(message: String, on_confirm: Callable) -> void:
	if _confirm_dialog == null:
		on_confirm.call()
		return
	_pending_confirmed_action = on_confirm
	_confirm_dialog.dialog_text = message
	_confirm_dialog.popup_centered(Vector2i(500, 220))


func confirm_pending() -> void:
	if _confirm_dialog != null:
		_confirm_dialog.hide()
	var action := _pending_confirmed_action
	_pending_confirmed_action = Callable()
	if action.is_valid():
		action.call()


func cancel_pending() -> void:
	if _confirm_dialog != null:
		_confirm_dialog.hide()
	_pending_confirmed_action = Callable()


func is_confirmation_open() -> bool:
	return _confirm_dialog != null and _confirm_dialog.visible


func set_unsaved_guard_enabled(enabled: bool) -> void:
	_unsaved_guard_enabled = enabled


func guard_unsaved(action_desc: String, next: Callable) -> void:
	## 有未保存修改时弹确认框，确认后执行 next；否则直接执行。
	if not _unsaved_guard_enabled or _host == null \
			or not _host.has_method("has_unsaved_changes") or not _host.has_unsaved_changes():
		next.call()
		return
	request_confirmation("当前地图有未保存的修改，确定%s吗？\n未保存的修改将会丢失。" % action_desc, next)


func _init_builtin_options() -> void:
	_builtin_option.clear()
	for id in LevelData.level_ids():
		var name := str(LevelData.get_level(id).get("name", id))
		_builtin_option.add_item(name)
		_builtin_option.set_item_metadata(_builtin_option.item_count - 1, id)


func _on_open_pressed() -> void:
	var id := selected_saved_id()
	if id.is_empty():
		set_status("没有可打开的自定义关卡", true)
		return
	guard_unsaved("打开地图 " + id, func(): _open_saved_now(id))


func _open_saved_now(id: String) -> void:
	var loaded := CustomLevelStore.load_cfg(id)
	if loaded.is_empty():
		set_status("读取关卡失败：" + id, true)
		return
	if _host != null and _host.has_method("load_editor_cfg"):
		_host.load_editor_cfg(loaded, id)
	else:
		load_cfg(loaded, id)
		_notify_changed()
	set_status("已打开：" + id)


func _on_delete_pressed() -> void:
	var id := selected_saved_id()
	if id.is_empty():
		set_status("没有可删除的自定义关卡", true)
		return
	request_confirmation("确定删除地图文件「%s」吗？\n此操作会删除磁盘上的 JSON，不可恢复。" % id,
		func(): _delete_saved_now(id))


func _delete_saved_now(id: String) -> void:
	if not CustomLevelStore.delete_level(id):
		set_status("删除失败：" + id, true)
		return
	if id == _opened_file_id:
		_opened_file_id = ""
	refresh_saved_levels()
	set_status("已删除：" + id)


func _on_export_pressed() -> void:
	save_current(true)


func _ensure_file_dialog() -> FileDialog:
	## 原生文件对话框不可用时的回退：Godot 文件选择窗口。
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.name = "ImportMapDialog"
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.filters = PackedStringArray(["*.json ; JSON 地图文件", "* ; 所有文件"])
		_file_dialog.file_selected.connect(_import_from_path)
		_host.add_child(_file_dialog)
	_file_dialog.current_dir = CustomLevelStore.levels_abs_dir()
	return _file_dialog


func _open_windows_file_dialog() -> String:
	## 优先使用 Godot 4 原生系统文件对话框（Windows/macOS/Linux 原生窗口，无需 PowerShell 子进程）；
	## 原生不可用时回退到 Godot 内置 FileDialog。选中结果经回调异步返回。
	if DisplayServer.get_name() == "headless":
		return ""
	if DisplayServer.has_method("file_dialog_show"):
		var err := DisplayServer.file_dialog_show(
			"选择要导入的关卡地图", CustomLevelStore.levels_abs_dir(), "",
			false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			PackedStringArray(["*.json ; JSON 地图文件", "* ; 所有文件"]),
			_on_native_file_dialog_done)
		if err == OK:
			return "__native_pending"
	_ensure_file_dialog().popup_centered(Vector2i(780, 520))
	return ""


func _on_native_file_dialog_done(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if status and not paths.is_empty():
		_import_from_path(str(paths[0]))
	else:
		set_status("已取消导入或未选择文件")


func _on_import_pressed() -> void:
	guard_unsaved("导入其他地图", _run_import_dialog)


func _run_import_dialog() -> void:
	set_status("请在弹出的窗口中选择要导入的地图文件…")
	var chosen := _open_windows_file_dialog()
	if chosen == "__native_pending":
		return  # 原生系统对话框异步回调处理
	if chosen.is_empty():
		if _file_dialog != null and _file_dialog.visible:
			return  # 已回退到 Godot 文件窗口，等待 file_selected 信号
		set_status("已取消导入或未选择文件")
		return
	_import_from_path(chosen)


func _import_from_path(path: String) -> void:
	var loaded := CustomLevelStore.import_from_file(path)
	if loaded.is_empty():
		set_status("导入失败：文件无效或校验未通过 " + path.get_file(), true)
		return
	var id := str(loaded["id"])
	if _host != null and _host.has_method("load_editor_cfg"):
		_host.load_editor_cfg(loaded, id)
	else:
		load_cfg(loaded, id)
		_notify_changed()
	refresh_lists()
	set_status("已导入地图文件：" + CustomLevelStore.id_to_file(str(cfg["id"])))


func save_current(as_export: bool = false) -> bool:
	## 保存和导出写入同一目标，共用校验与覆盖确认。
	var errors := CustomLevelStore.validate(cfg, LevelData.MAX_GROUND_DISTANCE_CELLS)
	if not errors.is_empty():
		set_status(("导出失败：" if as_export else "保存失败：") + errors[0], true)
		return false
	var id := str(cfg.get("id", ""))
	if id != _opened_file_id and FileAccess.file_exists(CustomLevelStore.id_to_file(id)):
		request_confirmation("已存在同名地图「%s」，确定用当前内容覆盖它吗？" % id,
			_write_current_save.bind(id, as_export))
		return true
	return _write_current_save(id, as_export)


func _write_current_save(id: String, as_export: bool) -> bool:
	if id != str(cfg.get("id", "")):
		set_status("地图 ID 已更改，请重新保存或导出", true)
		return false
	if not CustomLevelStore.save_cfg(cfg):
		set_status(("导出失败：" if as_export else "保存失败：") + "ID 非法或无法写入", true)
		return false
	_opened_file_id = id
	refresh_lists()
	if _host != null and _host.has_method("mark_saved"):
		_host.mark_saved()
	set_status("已导出地图文件：" + CustomLevelStore.id_to_file(id) if as_export else "已保存：" + id)
	return true


func _on_save_pressed() -> void:
	save_current()


func _on_test_pressed() -> void:
	var errors := CustomLevelStore.validate(cfg, LevelData.MAX_GROUND_DISTANCE_CELLS)
	if not errors.is_empty():
		set_status("无法试玩：" + errors[0], true)
		return
	# 试玩只通过内存传递配置，不静默写 custom_levels 文件；保存编辑器现场供返回时恢复。
	CustomLevelStore.request_play(cfg)
	if _host != null and _host.has_method("save_resume_state"):
		_host.save_resume_state()
	get_tree().change_scene_to_file(CustomLevelStore.CUSTOM_SCENE)


func _on_back_pressed() -> void:
	guard_unsaved("返回主菜单", func():
		get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
	)


class AxesGizmo extends Control:
	## 关卡 XYZ 坐标轴指示器：三轴固定对应关卡世界坐标 +X/+Y/+Z，
	## 按当前相机朝向投影到右下角，随视角转动，替代屏幕中央准星。

	var _font: Font

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font = get_theme_default_font()
		if _font == null:
			_font = ThemeDB.fallback_font

	func _process(_delta: float) -> void:
		queue_redraw()

	func _draw() -> void:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		var center := Vector2(size.x * 0.5, size.y * 0.5 + 10.0)
		var radius := minf(size.x, size.y) * 0.30
		var to_local := cam.global_transform.basis.transposed()
		if _font != null:
			draw_string(_font, Vector2(center.x - 30.0, 13.0), "关卡 XYZ",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.70, 0.78, 0.92, 0.9))
		var axes := [
			[Vector3(1.0, 0.0, 0.0), Color(1.0, 0.36, 0.36), "X"],
			[Vector3(0.0, 1.0, 0.0), Color(0.42, 1.0, 0.46), "Y"],
			[Vector3(0.0, 0.0, 1.0), Color(0.38, 0.68, 1.0), "Z"]
		]
		for entry in axes:
			var local: Vector3 = to_local * Vector3(entry[0])
			var dir2 := Vector2(local.x, -local.y)
			var shade := 1.0 if local.z < 0.0 else 0.42
			var base: Color = entry[1]
			var c := Color(base.r * shade, base.g * shade, base.b * shade, 0.95)
			var tip := center + dir2 * radius
			draw_line(center, tip, c, 2.5, true)
			var n := dir2.normalized()
			if n.length_squared() > 0.001:
				var perp := Vector2(-n.y, n.x)
				var arrow := PackedVector2Array([
					tip, tip - n * 9.0 + perp * 4.5, tip - n * 9.0 - perp * 4.5
				])
				draw_colored_polygon(arrow, c)
			if _font != null:
				var label_pos := center + dir2 * (radius + 13.0) + Vector2(0.0, 5.0)
				draw_string(_font, label_pos, str(entry[2]),
					HORIZONTAL_ALIGNMENT_CENTER, -1, 15, c)
		draw_circle(center, 3.5, Color(0.92, 0.95, 1.0, 0.9))
