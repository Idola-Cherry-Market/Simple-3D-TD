extends RefCounted
## 程序化生成塔的正方形面图案：塔内图案使用「按初始颜色权重占比混合出的塔颜色」；
## 正方形轮廓将各颜色的纯色在每条边内按长度占比分配。

const GameData := preload("res://scripts/game_data.gd")
const SIZE := 64

static var _cache: Dictionary = {}


static func initial_color(spec: Dictionary) -> Color:
	## 固定按模板初始颜色权重占比混合（不受升级改动颜色比例影响）。
	return GameData.mix_color(spec["color_weights"])


static func get_face_texture(spec: Dictionary) -> ImageTexture:
	var id := str(spec["id"])
	if _cache.has(id):
		return _cache[id]
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.07, 0.09, 0.13, 1.0))
	var ink: Color = initial_color(spec)
	_draw_border(img, spec)
	_draw_pattern(img, id, ink)
	# 像素风格放大到 128px，保持 3D 方块面与 2D 图标都锐利清晰。
	img.resize(SIZE * 2, SIZE * 2, Image.INTERPOLATE_NEAREST)
	var tex := ImageTexture.create_from_image(img)
	_cache[id] = tex
	return tex


static func create_face_box_mesh(size: float) -> ArrayMesh:
	## 六面均使用完整 0..1 UV 的正方体。Godot 内建 BoxMesh 的 UV 是 3×2 立方体图集，
	## 顶面只采样纹理上沿一条线，会让图案变成横条；这里手动展开每面完整贴图。
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := size * 0.5
	var faces: Array = [
		[Vector3(-h, h, h), Vector3(h, h, h), Vector3(h, h, -h), Vector3(-h, h, -h)],
		[Vector3(-h, -h, -h), Vector3(h, -h, -h), Vector3(h, -h, h), Vector3(-h, -h, h)],
		[Vector3(-h, -h, h), Vector3(h, -h, h), Vector3(h, h, h), Vector3(-h, h, h)],
		[Vector3(h, -h, -h), Vector3(-h, -h, -h), Vector3(-h, h, -h), Vector3(h, h, -h)],
		[Vector3(h, -h, h), Vector3(h, -h, -h), Vector3(h, h, -h), Vector3(h, h, h)],
		[Vector3(-h, -h, -h), Vector3(-h, -h, h), Vector3(-h, h, h), Vector3(-h, h, -h)]
	]
	var uvs: Array = [Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]
	for pts in faces:
		# Godot 以顺时针绕序为正面；先按右手系算出朝外法线，再反序输出三角形。
		var face_normal: Vector3 = (pts[1] - pts[0]).cross(pts[2] - pts[0]).normalized()
		for idx in [0, 2, 1, 0, 3, 2]:
			st.set_normal(face_normal)
			st.set_uv(uvs[idx])
			st.add_vertex(pts[idx])
	return st.commit()


static func draw_tower_icon(
	control: Control,
	spec: Dictionary,
	w: float,
	h: float,
	y_shift: float = -4.0,
	max_cell: float = 30.0,
	single_cube: bool = false,
	padding: float = 24.0
) -> void:
	## 塔图标绘制：默认按占格紧密连接正方体；single_cube 为 true 时只画一个正方体。
	var fp: Array = spec["footprint"]
	var cols := 1 if single_cube else int(fp[0])
	var rows := 1 if single_cube else int(fp[1])
	var area := minf(w, h) - padding
	var cell := minf(area / float(maxi(cols, rows)), max_cell)
	var total_w := cell * float(cols)
	var total_h := cell * float(rows)
	var origin := Vector2((w - total_w) * 0.5, (h - total_h) * 0.5 + y_shift)
	var tex := get_face_texture(spec)
	for x in cols:
		for z in rows:
			var rect := Rect2(origin + Vector2(float(x) * cell, float(z) * cell), Vector2(cell, cell))
			control.draw_texture_rect(tex, rect, false)


static func _draw_border(img: Image, spec: Dictionary) -> void:
	## 复杂颜色塔：轮廓各颜色的纯色在每条边内按长度占比分配；单色塔整圈为该纯色。
	var thickness := maxi(1, roundi(GameData.OUTLINE_THICKNESS / GameData.U * float(SIZE)))
	var segments := _border_segments(spec.get("color_weights", {}))
	if segments.is_empty():
		segments = [{"color": Color.WHITE, "start": 0, "end": SIZE}]
	_fill_border_edge(img, segments, 0, 0, thickness, true)
	_fill_border_edge(img, segments, 0, SIZE - thickness, SIZE, true)
	_fill_border_edge(img, segments, thickness, 0, thickness, false)
	_fill_border_edge(img, segments, thickness, SIZE - thickness, SIZE, false)


static func _border_segments(weights: Dictionary) -> Array:
	var entries: Array = []
	var total := 0.0
	for key in GameData.COLOR_INFO.keys():
		var weight := maxf(0.0, float(weights.get(key, 0.0)))
		if weight > 0.0:
			entries.append([key, weight])
			total += weight
	if total <= 0.0:
		return []
	var segments: Array = []
	var cumulative := 0.0
	var cursor := 0
	for i in entries.size():
		cumulative += float(entries[i][1])
		var stop := SIZE if i == entries.size() - 1 else int(round(float(SIZE) * cumulative / total))
		segments.append({
			"color": (GameData.COLOR_INFO[entries[i][0]]["rgb"] as Color),
			"start": cursor,
			"end": stop
		})
		cursor = stop
	return segments


static func _fill_border_edge(
	img: Image,
	segments: Array,
	span_offset: int,
	fixed0: int,
	fixed1: int,
	horizontal: bool
) -> void:
	var span := SIZE - 2 * span_offset
	for seg in segments:
		var start := span_offset + int(round(float(span) * float(seg["start"]) / float(SIZE)))
		var stop := span_offset + int(round(float(span) * float(seg["end"]) / float(SIZE)))
		if horizontal:
			_fill_rect(img, start, fixed0, stop, fixed1, seg["color"])
		else:
			_fill_rect(img, fixed0, start, fixed1, stop, seg["color"])


static func _draw_pattern(img: Image, tower_id: String, ink: Color) -> void:
	var dark := Color(0.07, 0.09, 0.13, 1.0)
	match tower_id:
		"crimson":
			# 火焰：外焰 + 内焰 + 底座
			_fill_triangle(img, Vector2(32, 10), Vector2(14, 44), Vector2(50, 44), ink)
			_fill_triangle(img, Vector2(32, 24), Vector2(23, 44), Vector2(41, 44), dark)
			_fill_rect(img, 18, 46, 46, 52, ink)
		"azure":
			# 冰晶：十字 + 斜十字 + 中心
			_fill_rect(img, 29, 12, 35, 52, ink)
			_fill_rect(img, 12, 29, 52, 35, ink)
			_fill_rect(img, 17, 17, 47, 21, ink)
			_fill_rect(img, 17, 43, 47, 47, ink)
		"verdant":
			# 双叶：中心杆 + 左右叶
			_fill_rect(img, 30, 14, 34, 52, ink)
			_fill_triangle(img, Vector2(31, 42), Vector2(12, 24), Vector2(31, 26), ink)
			_fill_triangle(img, Vector2(33, 36), Vector2(52, 18), Vector2(33, 20), ink)
		"violet":
			# 闪电折线
			_fill_triangle(img, Vector2(38, 10), Vector2(20, 34), Vector2(32, 34), ink)
			_fill_triangle(img, Vector2(28, 30), Vector2(46, 30), Vector2(26, 54), ink)
		"amber":
			# 重弹：中心实心圆 + 四向短线
			_fill_circle(img, Vector2(32, 32), 12.0, ink)
			_fill_rect(img, 30, 10, 34, 17, ink)
			_fill_rect(img, 30, 47, 34, 54, ink)
			_fill_rect(img, 10, 30, 17, 34, ink)
			_fill_rect(img, 47, 30, 54, 34, ink)
		"spectrum":
			# 棱镜三角 + 内镂空
			_fill_triangle(img, Vector2(32, 12), Vector2(12, 50), Vector2(52, 50), ink)
			_fill_triangle(img, Vector2(32, 26), Vector2(22, 45), Vector2(42, 45), dark)
		"prism":
			# 菱形多面体 + 中心核
			_fill_triangle(img, Vector2(32, 10), Vector2(12, 32), Vector2(52, 32), ink)
			_fill_triangle(img, Vector2(32, 54), Vector2(12, 32), Vector2(52, 32), ink)
			_fill_rect(img, 28, 28, 36, 36, dark)
		"hero_tower":
			# 英雄徽记：四角星芒 + 中心核
			_fill_triangle(img, Vector2(32, 8), Vector2(24, 30), Vector2(40, 30), ink)
			_fill_triangle(img, Vector2(32, 56), Vector2(24, 34), Vector2(40, 34), ink)
			_fill_triangle(img, Vector2(8, 32), Vector2(30, 24), Vector2(30, 40), ink)
			_fill_triangle(img, Vector2(56, 32), Vector2(34, 24), Vector2(34, 40), ink)
			_fill_rect(img, 28, 28, 36, 36, dark)
		"basic_white":
			_draw_dart_pattern(img, ink)
		_:
			push_error("未知塔图案：%s，已回退为基础白塔图案" % tower_id)
			_draw_dart_pattern(img, ink)


static func _draw_dart_pattern(img: Image, ink: Color) -> void:
	# 基础白塔飞镖：杆 + 镖尖 + 上下尾翼（不再绘制左侧颜色条）
	_fill_rect(img, 20, 29, 45, 35, ink)
	_fill_triangle(img, Vector2(57, 32), Vector2(43, 22), Vector2(43, 42), ink)
	_fill_triangle(img, Vector2(22, 32), Vector2(12, 20), Vector2(22, 27), ink)
	_fill_triangle(img, Vector2(22, 32), Vector2(12, 44), Vector2(22, 37), ink)


static func _fill_rect(img: Image, x0: int, y0: int, x1: int, y1: int, color: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for y in range(maxi(0, y0), mini(h, y1)):
		for x in range(maxi(0, x0), mini(w, x1)):
			img.set_pixel(x, y, color)


static func _fill_triangle(img: Image, a: Vector2, b: Vector2, c: Vector2, color: Color) -> void:
	var min_x := maxi(0, int(floor(minf(a.x, minf(b.x, c.x)))))
	var max_x := mini(img.get_width() - 1, int(ceil(maxf(a.x, maxf(b.x, c.x)))))
	var min_y := maxi(0, int(floor(minf(a.y, minf(b.y, c.y)))))
	var max_y := mini(img.get_height() - 1, int(ceil(maxf(a.y, maxf(b.y, c.y)))))
	var denom := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
	if absf(denom) < 0.00001:
		return
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var p := Vector2(float(x) + 0.5, float(y) + 0.5)
			var w1 := ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / denom
			var w2 := ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / denom
			var w3 := 1.0 - w1 - w2
			if w1 >= 0.0 and w2 >= 0.0 and w3 >= 0.0:
				img.set_pixel(x, y, color)


static func _fill_circle(img: Image, center: Vector2, radius: float, color: Color) -> void:
	var r2 := radius * radius
	var min_x := maxi(0, int(center.x - radius) - 1)
	var max_x := mini(img.get_width() - 1, int(center.x + radius) + 1)
	var min_y := maxi(0, int(center.y - radius) - 1)
	var max_y := mini(img.get_height() - 1, int(center.y + radius) + 1)
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var d := Vector2(float(x) + 0.5, float(y) + 0.5) - center
			if d.length_squared() <= r2:
				img.set_pixel(x, y, color)
