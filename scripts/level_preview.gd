extends Control
## 关卡预览画布：俯视绘制地形体素、真实敌人路线、出怪口与蓝色终点面积。
## 抬高部分以更亮的方块与青色路线表示，便于进关前识别倾斜/爬墙/天花板段。

const LevelData := preload("res://scripts/level_data.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const AirRoute := preload("res://scripts/air_route.gd")

const U := LevelData.U

var _cfg: Dictionary = {}
var _scale := 1.0
var _offset := Vector2.ZERO
var _world_min := Vector2.ZERO
var _world_size := Vector2.ONE
var _route: Array[Vector3] = []
var _air_route: Array[Vector3] = []


func setup(cfg: Dictionary) -> void:
	_cfg = cfg
	_recompute()
	queue_redraw()


func _resized() -> void:
	_recompute()
	queue_redraw()


func _recompute() -> void:
	if _cfg.is_empty():
		return
	var voxels: Array = LevelData.ground_voxels(_cfg)
	_air_route.assign(AirRoute.resolve(_cfg.get("markers", [])).get("points", []))
	_route = PathMarkers.build_enemy_polyline(_cfg.get("markers", []))
	if _route.size() < 2:
		_route.clear()
		for raw in _cfg.get("path", []):
			if raw is Vector3:
				_route.append(raw)
			elif raw is Array and (raw as Array).size() >= 3:
				_route.append(Vector3(float(raw[0]), float(raw[1]), float(raw[2])))
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for v in voxels:
		min_x = minf(min_x, float(v.x) * U)
		max_x = maxf(max_x, float(v.x + 1) * U)
		min_z = minf(min_z, float(v.z) * U)
		max_z = maxf(max_z, float(v.z + 1) * U)
	for p in _route + _air_route:
		min_x = minf(min_x, p.x - U)
		max_x = maxf(max_x, p.x + U)
		min_z = minf(min_z, p.z - U)
		max_z = maxf(max_z, p.z + U)
	if min_x >= INF:
		min_x = 0.0
		max_x = 10.0 * U
		min_z = 0.0
		max_z = 10.0 * U
	var pad := U * 1.2
	min_x -= pad
	max_x += pad
	min_z -= pad
	max_z += pad
	_world_min = Vector2(min_x, min_z)
	_world_size = Vector2(maxf(1.0, max_x - min_x), maxf(1.0, max_z - min_z))
	var size := get_size()
	_scale = minf(maxf(1.0, size.x - 24.0) / _world_size.x,
		maxf(1.0, size.y - 34.0) / _world_size.y)
	_offset = Vector2(
		(size.x - _world_size.x * _scale) * 0.5 - _world_min.x * _scale,
		(size.y - _world_size.y * _scale) * 0.5 + 10.0 - _world_min.y * _scale
	)


func _to_point(world: Vector3) -> Vector2:
	return Vector2(world.x, world.z) * _scale + _offset


func _route_color(y: float) -> Color:
	var level := clampf((y - U) / (3.0 * U), 0.0, 1.0)
	return Color(1.0, 0.78 - 0.18 * level, 0.24 + 0.65 * level, 0.95)


func _draw() -> void:
	var size := get_size()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.06, 0.10, 1.0))
	if _cfg.is_empty():
		return
	var font := get_theme_default_font()
	var voxels: Array = LevelData.ground_voxels(_cfg)
	var max_y := 0
	voxels.sort_custom(func(a, b): return a.y < b.y)
	for v in voxels:
		max_y = maxi(max_y, v.y)
		var p := _to_point(Vector3(float(v.x) * U, 0.0, float(v.z) * U))
		var shade := clampf(0.20 + float(v.y) * 0.07, 0.0, 0.55)
		var col := Color(shade * 0.85, shade, shade * 1.25, 1.0)
		draw_rect(Rect2(p, Vector2(U * _scale, U * _scale)), col)
		draw_rect(Rect2(p, Vector2(U * _scale, U * _scale)), Color(0.42, 0.48, 0.58, 0.35), false, 1.0)

	# 网格辅助线（与体素格对齐）
	var grid_step := U * _scale
	if grid_step > 6.0:
		var start := _to_point(Vector3(_world_min.x, 0.0, _world_min.y))
		var end := _to_point(Vector3(_world_min.x + _world_size.x, 0.0, _world_min.y + _world_size.y))
		var x := start.x
		while x <= end.x + 0.5:
			draw_line(Vector2(x, start.y), Vector2(x, end.y), Color(0.55, 0.62, 0.75, 0.10), 1.0)
			x += grid_step
		var z := start.y
		while z <= end.y + 0.5:
			draw_line(Vector2(start.x, z), Vector2(end.x, z), Color(0.55, 0.62, 0.75, 0.10), 1.0)
			z += grid_step

	# 终点蓝色面积
	for area in PathMarkers.goal_areas(_cfg):
		var center: Vector3 = area["center"]
		var side: Vector3 = area["side"]
		var forward: Vector3 = area["forward"]
		var hs := float(area["half_side"])
		var hf := float(area["half_forward"])
		var c1: Vector3 = center - side * hs - forward * hf
		var c2: Vector3 = center + side * hs - forward * hf
		var c3: Vector3 = center + side * hs + forward * hf
		var c4: Vector3 = center - side * hs + forward * hf
		var p1 := _to_point(c1)
		var p2 := _to_point(c2)
		var p3 := _to_point(c3)
		var p4 := _to_point(c4)
		var poly := PackedVector2Array([p1, p2, p3, p4])
		draw_colored_polygon(poly, Color(0.25, 0.62, 1.0, 0.45))
		draw_polyline(PackedVector2Array([p1, p2, p3, p4, p1]), Color(0.45, 0.82, 1.0), 2.0)

	# 真实敌人路线（按高度着色，抬升段偏青色）
	for i in range(_route.size() - 1):
		var a: Vector3 = _route[i]
		var b: Vector3 = _route[i + 1]
		var pa := _to_point(a)
		var pb := _to_point(b)
		draw_line(pa, pb, Color(0.0, 0.0, 0.0, 0.55), 7.0)
		draw_line(pa, pb, _route_color((a.y + b.y) * 0.5), 4.0)
	for i in range(_route.size()):
		var p := _to_point(_route[i])
		draw_circle(p, 2.5, _route_color(_route[i].y))

	# 出怪口红色三角箭头
	if not _route.is_empty():
		var start := _to_point(_route[0])
		var dir := Vector2.RIGHT
		if _route.size() >= 2:
			var d := _to_point(_route[1]) - start
			if d.length_squared() > 0.0001:
				dir = d.normalized()
		var perp := Vector2(-dir.y, dir.x)
		var tip := start + dir * 9.0
		var left := start - dir * 6.0 + perp * 6.0
		var right := start - dir * 6.0 - perp * 6.0
		draw_colored_polygon(PackedVector2Array([tip, left, right]), Color(1.0, 0.35, 0.32, 0.95))
		draw_polyline(PackedVector2Array([tip, left, right, tip]), Color(1.0, 0.85, 0.80), 1.5)

	if not _air_route.is_empty():
		for i in range(1, _air_route.size()):
			var a := _to_point(_air_route[i - 1])
			var b := _to_point(_air_route[i])
			if a.distance_to(b) > 0.1:
				draw_dashed_line(a, b, Color(0.12, 0.95, 1), 3.0, 6.0)
		draw_circle(_to_point(_air_route[0]), 5.0, Color(1, 0.38, 0.20))
		draw_circle(_to_point(_air_route.back()), 6.0, Color(0.63, 0.42, 1), false, 3.0)
	if font != null:
		var legend := "红 出怪口    黄 地面    青 高台    蓝 终点"
		if not _air_route.is_empty():
			legend = "俯视 · 青色虚线 空中路径 · 橙点 出怪口 · 紫环 终点"
		elif max_y > 0:
			legend += "    高 %d 格" % max_y
		draw_string(font, Vector2(10.0, 18.0), legend, HORIZONTAL_ALIGNMENT_LEFT, maxf(0.0, size.x - 20.0), 12,
			Color(0.72, 0.80, 0.94))
