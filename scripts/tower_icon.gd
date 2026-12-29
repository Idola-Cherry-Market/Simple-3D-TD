extends Button
## 关卡塔列表图标：与图鉴同源，使用 TowerPattern 的塔面图案以单个正方体绘制。

const TowerPattern := preload("res://scripts/tower_pattern.gd")

var tower_spec: Dictionary = {}
var tower_color := Color.WHITE
var selected := false


func _init() -> void:
	flat = true
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(112, 70)
	mouse_filter = Control.MOUSE_FILTER_STOP


func setup(spec: Dictionary) -> void:
	tower_spec = spec
	tower_color = TowerPattern.initial_color(spec)
	queue_redraw()


func set_selected(value: bool) -> void:
	if selected == value:
		return
	selected = value
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	var background := Color(0.12, 0.15, 0.21) if selected else Color(0.08, 0.10, 0.14)

	# 方形底板与描边（与图鉴图标一致）。
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.24, 0.29, 0.38))
	draw_rect(Rect2(2.0, 2.0, w - 4.0, h - 4.0), background)

	if not tower_spec.is_empty():
		# 底部留出价格标签空间，采用单个正方体作为塔图标。
		TowerPattern.draw_tower_icon(self, tower_spec, w, h, -8.0, 40.0, true)

	if disabled:
		draw_rect(Rect2(0.0, 0.0, w, h), Color(0.02, 0.03, 0.05, 0.68))
	if selected:
		draw_rect(
			Rect2(1.0, 1.0, w - 2.0, h - 2.0),
			Color(1.0, 0.82, 0.25),
			false,
			2.0
		)
