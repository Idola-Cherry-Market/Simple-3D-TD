extends Control
## 固定的正方形视口。图纸缩放以光标为轴，节点大小不随图纸缩放，始终可点击。

signal level_selected(level_id: String)
signal view_changed

const UI := preload("res://scripts/briefing_ui.gd")
const POSITIONS := [Vector2(0.23, 0.76), Vector2(0.61, 0.53), Vector2(0.43, 0.21)]
const PAGE_COUNT := 2
const MIN_ZOOM := 0.75
const MAX_ZOOM := 2.0

var page := 0
var zoom := 1.0
var pan := Vector2.ZERO
var buttons := {}
var _dragging := false


func setup(ids: Array, cleared: Array, saved: Dictionary) -> void:
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	resized.connect(_layout)
	for i in ids.size():
		var id: String = ids[i]
		var status := "   已通关" if cleared.has(id) else ""
		if saved.has(id):
			status = "   有存档"
		var btn := UI.button(self, "%02d%s" % [i + 1, status], level_selected.emit.bind(id), 116, cleared.has(id))
		btn.size = Vector2(116, 44)
		btn.mouse_filter = Control.MOUSE_FILTER_PASS
		buttons[id] = btn
	_layout()


func set_page(index: int) -> void:
	page = clampi(index, 0, PAGE_COUNT - 1)
	set_zoom(1.0, size * 0.5, true)


func set_zoom(value: float, pivot: Vector2, reset := false) -> void:
	var next := clampf(value, MIN_ZOOM, MAX_ZOOM)
	var offset := pivot - size * 0.5
	pan = Vector2.ZERO if reset else offset - (offset - pan) * (next / zoom)
	zoom = next
	_layout()
	view_changed.emit()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			_dragging = event.pressed
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			set_zoom(zoom + (0.125 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -0.125), event.position)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		if event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE):
			pan += event.relative
			_layout()
		else:
			_dragging = false


func _project(point: Vector2) -> Vector2:
	return size * 0.5 + (point - Vector2(0.5, 0.5)) * size * zoom + pan


func _layout() -> void:
	var limit := size * maxf(0, zoom - 1.0) * 0.5
	pan = pan.clamp(-limit, limit)
	var i := 0
	for btn in buttons.values():
		btn.visible = page == 0
		btn.position = _project(POSITIONS[i]) - btn.size * 0.5
		i += 1
	# 这里不放置地图外的假关卡。第二张图仅有空白网格。
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("08111e"))
	var area := Rect2(_project(Vector2.ZERO), size * zoom)
	draw_rect(area, Color("0f2136"))
	for i in 21:
		var r := i * 0.05
		var color := Color("244460") if i % 5 == 0 else Color("182f46")
		draw_line(_project(Vector2(r, 0)), _project(Vector2(r, 1)), color)
		draw_line(_project(Vector2(0, r)), _project(Vector2(1, r)), color)
	if page == 0:
		var route := PackedVector2Array()
		for point in POSITIONS:
			var center := _project(point)
			if not route.is_empty():
				route.append(Vector2(center.x, route[-1].y))
			route.append(center)
		draw_polyline(route, Color("305d75"), 9, true)
		draw_polyline(route, UI.CYAN, 2, true)
		for point in POSITIONS:
			var center := _project(point)
			draw_circle(center, 47, Color(0.23, 0.77, 0.8, 0.09))
			draw_arc(center, 39, 0, TAU, 48, UI.CYAN, 1.5, true)
	else:
		draw_string(get_theme_default_font(), size * Vector2(0, 0.51), "本页暂无关卡",
			HORIZONTAL_ALIGNMENT_CENTER, size.x, 22, UI.MUTED)
	draw_rect(Rect2(Vector2.ZERO, size), Color("436580"), false, 2)
