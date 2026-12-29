extends RefCounted
## 体积受击判定：敌人碰撞体沿用自身形状（圆形=球，其余=2D 多边形沿 Y 拉伸的直棱柱，
## 含凹星形），弹道按扫掠体积与敌人碰撞体接触判定；爆炸按对敌人身体的覆盖率结算。

const EnemyShape := preload("res://scripts/enemy_shape.gd")

const FULL_COVERAGE := 1.0    ## 爆炸完全覆盖敌人身体
const PARTIAL_COVERAGE := 0.5 ## 爆炸与敌人身体相交但未完全覆盖
const NO_COVERAGE := 0.0      ## 不相交
const EPS := 0.001


static func get_volume(enemy: Node3D) -> Dictionary:
	if enemy == null or not is_instance_valid(enemy):
		return {}
	var shape := str(enemy.get("shape_type"))
	var radius := float(enemy.get("radius"))
	if radius <= 0.0:
		radius = 7.0
	var center: Variant = enemy.call("get_center") if enemy.has_method("get_center") else enemy.global_position
	if shape == "circle":
		return {"kind": "sphere", "center": center, "radius": radius, "half_height": radius}
	var basis := Basis()
	var visual: Variant = enemy.get("_visual_root")
	if visual is Node3D and (visual as Node3D).is_inside_tree():
		basis = (visual as Node3D).global_transform.basis.orthonormalized()
	elif enemy.is_inside_tree():
		basis = enemy.global_transform.basis.orthonormalized()
	var poly: PackedVector2Array = EnemyShape.polygon(shape, radius)
	return {
		"kind": "prism", "center": center, "radius": radius,
		"half_height": radius, "basis": basis, "polygon": poly,
		"triangles": triangulate(poly)
	}


static func segment_hits(a: Vector3, b: Vector3, enemy: Node3D,
		extra_radius: float = 0.0) -> bool:
	## 弹道线段扫掠体积（半径 extra_radius）是否与敌人碰撞体积接触。
	var vol := get_volume(enemy)
	if vol.is_empty():
		return false
	var center: Vector3 = vol["center"]
	if vol["kind"] == "sphere":
		return segment_sphere(a, b, center, float(vol["radius"]) + extra_radius)
	var inv: Basis = (vol["basis"] as Basis).transposed()
	var al := inv * (a - center)
	var bl := inv * (b - center)
	var half_h := float(vol["half_height"]) + extra_radius
	for tri in vol["triangles"]:
		if _segment_tri_prism(al, bl, tri, half_h, extra_radius):
			return true
	return false


static func sphere_hits(center: Vector3, radius: float, enemy: Node3D) -> bool:
	## 球形体积是否与敌人碰撞体积接触。
	if radius <= 0.0:
		return false
	var vol := get_volume(enemy)
	if vol.is_empty():
		return false
	var c: Vector3 = vol["center"]
	if vol["kind"] == "sphere":
		return center.distance_to(c) <= radius + float(vol["radius"]) + EPS
	var inv: Basis = (vol["basis"] as Basis).transposed()
	var p := inv * (center - c)
	var half_h := float(vol["half_height"])
	for tri in vol["triangles"]:
		if _sphere_tri_prism_overlap(p, radius, tri, half_h):
			return true
	return false


static func explosion_coverage(center: Vector3, radius: float, enemy: Node3D) -> float:
	## 爆炸球对敌人碰撞身体的覆盖率：完全覆盖 100%，部分覆盖 50%，不相交 0。
	if radius <= 0.0:
		return NO_COVERAGE
	var vol := get_volume(enemy)
	if vol.is_empty():
		return NO_COVERAGE
	var c: Vector3 = vol["center"]
	if vol["kind"] == "sphere":
		var er := float(vol["radius"])
		var d := center.distance_to(c)
		if d + er <= radius + EPS:
			return FULL_COVERAGE
		if d <= radius + er + EPS:
			return PARTIAL_COVERAGE
		return NO_COVERAGE
	var inv: Basis = (vol["basis"] as Basis).transposed()
	var p := inv * (center - c)
	var half_h := float(vol["half_height"])
	var full := true
	var overlap := false
	for tri in vol["triangles"]:
		var tri_full := true
		for v2 in tri:
			for y in [-half_h, half_h]:
				if Vector3(float(v2.x), y, float(v2.y)).distance_to(p) > radius + EPS:
					tri_full = false
					break
			if not tri_full:
				break
		if not tri_full:
			full = false
		if _sphere_tri_prism_overlap(p, radius, tri, half_h):
			overlap = true
	if full:
		return FULL_COVERAGE
	if overlap:
		return PARTIAL_COVERAGE
	return NO_COVERAGE


static func segment_sphere(a: Vector3, b: Vector3, center: Vector3, radius: float) -> bool:
	var ab := b - a
	var len_sq := ab.length_squared()
	var t := 0.0 if len_sq < EPS else clampf((center - a).dot(ab) / len_sq, 0.0, 1.0)
	return (a + ab * t).distance_squared_to(center) <= radius * radius + EPS


static func _segment_tri_prism(a: Vector3, b: Vector3, tri: Array,
		half_h: float, inflate: float) -> bool:
	## Cyrus-Beck 裁剪：线段与「三角形 × 竖直区间」外扩 inflate 后的凸棱柱求交。
	var planes: Array[Vector3] = []
	var dists: Array[float] = []
	for i in 3:
		var p: Vector2 = tri[i]
		var q: Vector2 = tri[(i + 1) % 3]
		var n2 := Vector2(q.y - p.y, -(q.x - p.x)).normalized()
		planes.append(Vector3(n2.x, 0.0, n2.y))
		dists.append(n2.dot(p) + inflate)
	planes.append(Vector3.UP)
	dists.append(half_h)
	planes.append(Vector3.DOWN)
	dists.append(half_h)
	var delta := b - a
	var t_enter := 0.0
	var t_exit := 1.0
	for i in planes.size():
		var n: Vector3 = planes[i]
		var f0 := n.dot(a) - float(dists[i])
		var nd := n.dot(delta)
		if absf(nd) < EPS:
			if f0 > EPS:
				return false
		else:
			var t := -f0 / nd
			if nd > 0.0:
				t_exit = minf(t_exit, t)
			else:
				t_enter = maxf(t_enter, t)
			if t_enter > t_exit + EPS:
				return false
	return t_enter <= t_exit + EPS


static func _sphere_tri_prism_overlap(p: Vector3, radius: float,
		tri: Array, half_h: float) -> bool:
	## 棱柱 = 三角形(XZ) × [-half_h, half_h](Y)，最近点可分解为二维三角形最近点 + Y 夹紧。
	var qy := clampf(p.y, -half_h, half_h)
	var q2 := _closest_point_on_triangle_2d(
		Vector2(p.x, p.z), tri[0], tri[1], tri[2])
	var dx := p.x - q2.x
	var dy := p.y - qy
	var dz := p.z - q2.y
	return dx * dx + dy * dy + dz * dz <= radius * radius + EPS


static func _closest_point_on_triangle_2d(p: Vector2,
		a: Vector2, b: Vector2, c: Vector2) -> Vector2:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var denom := 1.0 / (va + vb + vc)
	return a + ab * (vb * denom) + ac * (vc * denom)


static func triangulate(poly: PackedVector2Array) -> Array:
	## 耳切法三角剖分：兼容星形等凹多边形，输出 CCW 三角形数组。
	var pts := _ensure_ccw(poly)
	var out: Array = []
	if pts.size() < 3:
		return out
	var indices: Array[int] = []
	for i in pts.size():
		indices.append(i)
	var guard := 0
	while indices.size() > 3 and guard < 256:
		guard += 1
		var ear_found := false
		for i in indices.size():
			var n := indices.size()
			var i0 := indices[(i - 1 + n) % n]
			var i1 := indices[i]
			var i2 := indices[(i + 1) % n]
			var a := pts[i0]
			var b := pts[i1]
			var c := pts[i2]
			if _cross2(b - a, c - a) <= EPS:
				continue
			var blocked := false
			for j in indices:
				if j == i0 or j == i1 or j == i2:
					continue
				if _point_in_triangle(pts[j], a, b, c):
					blocked = true
					break
			if blocked:
				continue
			out.append([a, b, c])
			indices.remove_at(i)
			ear_found = true
			break
		if not ear_found:
			for i in range(1, indices.size() - 1):
				out.append([pts[indices[0]], pts[indices[i]], pts[indices[i + 1]]])
			return out
	if indices.size() == 3:
		out.append([pts[indices[0]], pts[indices[1]], pts[indices[2]]])
	return out


static func _ensure_ccw(poly: PackedVector2Array) -> PackedVector2Array:
	var area2 := 0.0
	for i in poly.size():
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % poly.size()]
		area2 += a.x * b.y - b.x * a.y
	if area2 >= 0.0:
		return poly
	var rev := PackedVector2Array()
	for i in range(poly.size() - 1, -1, -1):
		rev.append(poly[i])
	return rev


static func _cross2(a: Vector2, b: Vector2) -> float:
	return a.x * b.y - a.y * b.x


static func _point_in_triangle(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var c1 := _cross2(b - a, p - a)
	var c2 := _cross2(c - b, p - b)
	var c3 := _cross2(a - c, p - c)
	return c1 >= -EPS and c2 >= -EPS and c3 >= -EPS
