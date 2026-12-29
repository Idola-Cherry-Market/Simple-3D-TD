extends RefCounted
## 敌人俯视轮廓的统一定义：3D 敌人柱体与 2D 图鉴图标共用同一份多边形顶点。
## 局部 2D 坐标系 (x, y) 中 -y 为正前方；映射到 3D XZ 平面 (x, 0, z) 后 -Z 为正前方，
## 与敌人模型 VisualRoot 的 forward（Basis.looking_at 的 -Z）一致。

const CIRCLE_SEGMENTS := 24


static func polygon(shape_type: String, radius: float) -> PackedVector2Array:
	match shape_type:
		"triangle":
			return _regular_polygon(radius * 1.15, 3, -PI * 0.5)
		"square":
			var h := radius * 0.9
			return PackedVector2Array([
				Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)
			])
		"diamond":
			return _regular_polygon(radius * 1.1, 4, -PI * 0.5)
		"star":
			return _star_polygon(radius * 1.2, radius * 0.55, 5)
		_:
			return _regular_polygon(radius, CIRCLE_SEGMENTS, -PI * 0.5)


static func polygon_at(center: Vector2, shape_type: String, radius: float) -> PackedVector2Array:
	var pts := polygon(shape_type, radius)
	for i in pts.size():
		pts[i] = pts[i] + center
	return pts


static func _regular_polygon(radius: float, sides: int, start_angle: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in sides:
		var angle := start_angle + TAU * float(i) / float(sides)
		pts.append(Vector2(cos(angle), sin(angle)) * radius)
	return pts


static func _star_polygon(outer_r: float, inner_r: float, points: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in points * 2:
		var angle := -PI * 0.5 + PI * float(i) / float(points)
		var r := outer_r if i % 2 == 0 else inner_r
		pts.append(Vector2(cos(angle), sin(angle)) * r)
	return pts
