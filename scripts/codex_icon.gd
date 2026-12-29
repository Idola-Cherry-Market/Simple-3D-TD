extends Button
## 图鉴图标：塔图标按占格绘制紧密连接的正方体面图案；敌人图标按形状与初始颜色绘制。

const GameData := preload("res://scripts/game_data.gd")
const TowerPattern := preload("res://scripts/tower_pattern.gd")
const EnemyShape := preload("res://scripts/enemy_shape.gd")

var entry_kind := "tower"
var entry_id := ""
var entry_spec: Dictionary = {}
var single_cube := false
var show_name := true


func _init() -> void:
	flat = true
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(88, 88)
	mouse_filter = Control.MOUSE_FILTER_STOP


func setup(
	kind: String,
	id: String,
	spec: Dictionary,
	icon_size: float = 88.0,
	p_single_cube: bool = false,
	p_show_name: bool = true
) -> void:
	entry_kind = kind
	entry_id = id
	entry_spec = spec
	single_cube = p_single_cube
	show_name = p_show_name
	custom_minimum_size = Vector2(icon_size, icon_size)
	tooltip_text = str(spec["name"])
	for child in get_children():
		child.queue_free()
	if show_name:
		var name_label := Label.new()
		name_label.name = "NameLabel"
		name_label.text = str(spec["name"])
		name_label.add_theme_font_size_override("font_size", 11)
		name_label.add_theme_color_override("font_color", Color(0.84, 0.89, 0.96))
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		name_label.offset_top = -18.0
		name_label.offset_bottom = -1.0
		add_child(name_label)
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.22, 0.27, 0.36))
	draw_rect(Rect2(2.0, 2.0, w - 4.0, h - 4.0), Color(0.09, 0.11, 0.17))
	if entry_kind == "tower":
		_draw_tower_icon(w, h)
	else:
		_draw_enemy_icon(w, h)
	# 名称标签由 setup 创建


func _draw_tower_icon(w: float, h: float) -> void:
	if single_cube:
		TowerPattern.draw_tower_icon(self, entry_spec, w, h, 0.0, maxf(8.0, w - 6.0), true, 6.0)
	else:
		TowerPattern.draw_tower_icon(self, entry_spec, w, h)


func _draw_enemy_icon(w: float, h: float) -> void:
	var center := Vector2(w * 0.5, h * 0.5 - 4.0)
	var radius := minf(w, h) * 0.26
	var color := _enemy_color()
	var outline := Color(0.05, 0.06, 0.09)
	var shape := str(entry_spec["shape_type"])
	if not GameData.SHAPE_INFO.has(shape):
		push_error("未知敌人形状类型：%s，已回退为圆形" % shape)
		shape = "circle"
	if shape == "circle":
		draw_circle(center, radius, color)
		draw_arc(center, radius, 0.0, TAU, 24, outline, 2.0)
	else:
		var pts := EnemyShape.polygon_at(center, shape, radius)
		draw_colored_polygon(pts, color)
		draw_polyline(PackedVector2Array(pts) + PackedVector2Array([pts[0]]), outline, 2.0)
	if int(entry_spec.get("shield", 0.0)) > 0:
		draw_arc(center, radius * 1.25, 0.0, TAU, 24, Color(0.36, 0.72, 1.0), 2.0)


func _enemy_color() -> Color:
	var acc := Color(0.0, 0.0, 0.0, 0.0)
	var count := 0
	for c in entry_spec.get("colors", ["white"]):
		if c != "white" and GameData.COLOR_INFO.has(c):
			acc += GameData.COLOR_INFO[c]["rgb"]
			count += 1
	if count > 0:
		return acc / float(count)
	return Color.WHITE
