extends RefCounted
## 选关与图鉴共用样式，面板在容器里布局，说明文字自动换行。

const TEXT := Color("eef5ff")
const MUTED := Color("a3b6ce")
const CYAN := Color("6fdfdc")
const GOLD := Color("ffd482")
const PANEL := Color("101d30")
const INSET := Color("152841")


static func style(bg: Color, pad := 12, edge := Color("293d55")) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(6)
	box.set_content_margin_all(pad)
	box.set_border_width_all(1)
	box.border_color = edge
	return box


static func column(parent: Control, gap := 10, bg := PANEL, pad := 16) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", style(bg, pad))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", gap)
	panel.add_child(body)
	return body


static func row(parent: Control, gap := 8) -> HBoxContainer:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", gap)
	parent.add_child(bar)
	return bar


static func label(parent: Control, text: String, font_size := 16, tint := TEXT, wrap := false) -> Label:
	var item := Label.new()
	item.text = text
	item.add_theme_font_size_override("font_size", font_size)
	item.add_theme_color_override("font_color", tint)
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(item)
	return item


static func button(parent: Control, text: String, callback: Callable, width := 0, primary := false) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(width, 40)
	if width == 0:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.add_theme_font_size_override("font_size", 17)
	btn.add_theme_stylebox_override("normal", style(Color("12615c") if primary else INSET, 7,
		CYAN if primary else Color("344e6a")))
	btn.add_theme_stylebox_override("pressed", style(Color("155b60"), 7, CYAN))
	btn.add_theme_stylebox_override("hover", style(Color("214059"), 7, CYAN))
	btn.add_theme_stylebox_override("disabled", style(PANEL, 7))
	btn.add_theme_color_override("font_pressed_color", CYAN)
	btn.pressed.connect(callback)
	parent.add_child(btn)
	return btn


static func scroll_list(parent: Control) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	parent.add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)
	return content


static func clear(parent: Control) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()
