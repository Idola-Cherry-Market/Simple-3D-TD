extends RefCounted
## 编辑器方向物件：出怪口（3×1 有方向平面）、怪物路径（3×1 空心红箭头）、
## 路径拐点（3×3 去四角，中心红、四臂黄）。
## 每个物件由「所贴体素 + 面法线 + 面内移动方向 + 镜像」唯一确定，
## 可贴在 ±X / ±Y / ±Z 任意方向的平面上；预览与关卡内渲染共用同一套构建逻辑。
## 同时负责从出怪口与紧邻路径/拐点推导敌人真实行动折线（build_enemy_polyline）。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const AirRoute := preload("res://scripts/air_route.gd")

const U := LevelData.U
const LIFT := LevelData.SURFACE_OFFSET + 0.06  ## 略高于地形 0.55 粗轮廓线，避免被遮挡

const KIND_SPAWN := 0
const KIND_PATH := 1
const KIND_CORNER := 2
const KIND_GOAL := 3
const KIND_RAMP := 4
const KIND_AIR_SPAWN := AirRoute.SPAWN
const KIND_AIR_PATH := AirRoute.PATH
const KIND_AIR_GOAL := AirRoute.GOAL
const KIND_NAMES := ["出怪口 3×1", "路径 平面", "拐点 3×3", "终点 3×1", "倾斜路径 3", "空中出怪口", "空中路径", "空中终点"]

const COLOR_BASE := Color(1.0, 0.78, 0.15)
const COLOR_RED := Color(1.0, 0.20, 0.20)
const COLOR_BLUE := Color(0.16, 0.48, 1.0)
const COLOR_EDGE := Color(1.0, 0.98, 0.90)
const COLOR_GRID := Color(0.82, 0.62, 0.14)
const BAR_THICKNESS := 0.035  ## 外轮廓细线，单位为格
const GRID_THICKNESS := 0.015  ## 分割线更细，单位为格


static func is_spawn(kind: int) -> bool:
	return kind == KIND_SPAWN or kind == KIND_AIR_SPAWN


static func make(kind: int, voxel: Vector3i, normal: Vector3i,
		dir: Vector3i, mirror: bool = false, round_group: String = "",
		round_start: int = 1, round_count: int = 0) -> Dictionary:
	return {
		"kind": kind,
		"voxel": voxel,
		"normal": _unit_axis(normal, Vector3i(0, 1, 0)),
		"dir": snap_dir(dir, _unit_axis(normal, Vector3i(0, 1, 0))),
		"mirror": mirror,
		"round_group": round_group,
		"round_start": maxi(1, round_start),
		"round_count": maxi(0, round_count)
	}


static func make_segment(start: Vector3, end: Vector3, normal: Vector3i,
		round_group: String = "", round_start: int = 1, round_count: int = 0,
		side: Vector3i = Vector3i.ZERO) -> Dictionary:
	## 平面路径：start/end 为同一平面上的端点（不含 LIFT）。
	## 传入 side（正方体棱的自由轴）时按「正方体棱边/格线对齐」精确定义路径：
	## 端边沿 side 宽 3 格、两端落在格线上，start→end 即路径真实长度（允许 1 格长）；
	## 未传 side 时沿用旧格中心 + 起终点各半格延伸口径，兼容旧关卡数据。
	var n := _unit_axis(normal, Vector3i(0, 1, 0))
	var nv := Vector3(n)
	var flat_end := end - nv * (end - start).dot(nv)
	var delta := flat_end - start
	var m := make(KIND_PATH, Vector3i.ZERO, n,
		Vector3i(roundi(delta.x), roundi(delta.y), roundi(delta.z)), false,
		round_group, round_start, round_count)
	m["start"] = start
	m["end"] = flat_end
	if _is_unit_axis(side):
		m["side"] = side
	return m


static func make_ramp(start: Vector3, end: Vector3, side: Vector3i,
		face_normal: Vector3i = Vector3i(0, 1, 0)) -> Dictionary:
	## 倾斜路径：起点与终点都是位于正方体棱上的长度 3 边（宽 3 格），
	## side 为端边方向（单位轴），face_normal 为起点/终点所在平面路径的法线。
	var s := _unit_axis(side, Vector3i(1, 0, 0))
	var delta := end - start
	var raw_dir := Vector3i(roundi(delta.x), roundi(delta.y), roundi(delta.z))
	var n := _unit_axis(face_normal, Vector3i(0, 1, 0))
	if _dot_i(n, s) != 0:
		n = _dominant_axis(_cross_i(s, Vector3i(0, 1, 0)))
		if _dot_i(n, s) != 0:
			n = _dominant_axis(_cross_i(s, Vector3i(0, 0, 1)))
	var m := make(KIND_RAMP, Vector3i.ZERO, n, snap_dir(raw_dir, n))
	m["start"] = start
	m["end"] = end
	m["side"] = s
	return m


static func has_segment(marker: Dictionary) -> bool:
	return marker.has("start") and marker.has("end") \
		and marker["start"] is Vector3 and marker["end"] is Vector3 \
		and (marker["end"] - marker["start"]).length() > 0.01


static func from_cfg(raw: Dictionary) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var kind := int(raw.get("kind", KIND_SPAWN))
	if AirRoute.is_air(kind) and not AirRoute.valid_marker(raw):
		return {}
	var m := make(
		kind,
		_vec3i(raw.get("voxel", [0, 0, 0])),
		_vec3i(raw.get("normal", [0, 1, 0])),
		_vec3i(raw.get("dir", [0, 0, 1])),
		bool(raw.get("mirror", false)),
		str(raw.get("round_group", "")),
		int(raw.get("round_start", 1)),
		int(raw.get("round_count", 0))
	)
	if AirRoute.is_air(kind):
		if kind == KIND_AIR_PATH:
			m["end_voxel"] = _vec3i(raw["end_voxel"])
		return m
	var s := _vec3(raw.get("start"))
	var e := _vec3(raw.get("end"))
	if s.x < INF and e.x < INF and s.distance_to(e) > 0.01:
		if int(m["kind"]) == KIND_PATH:
			m = make_segment(s, e, m["normal"], str(m["round_group"]),
				int(m["round_start"]), int(m["round_count"]))
		else:
			m["start"] = s
			m["end"] = e
	if raw.has("side"):
		m["side"] = _unit_axis(_vec3i(raw.get("side")), Vector3i(1, 0, 0))
	return m


static func to_cfg(marker: Dictionary) -> Dictionary:
	var v: Vector3i = marker["voxel"]
	var n: Vector3i = marker["normal"]
	var d: Vector3i = marker["dir"]
	var out := {
		"kind": int(marker["kind"]),
		"voxel": [v.x, v.y, v.z],
		"normal": [n.x, n.y, n.z],
		"dir": [d.x, d.y, d.z],
		"mirror": bool(marker["mirror"]),
		"round_group": str(marker.get("round_group", "")),
		"round_start": maxi(1, int(marker.get("round_start", 1))),
		"round_count": maxi(0, int(marker.get("round_count", 0)))
	}
	if int(marker["kind"]) == KIND_AIR_PATH:
		var finish: Vector3i = marker["end_voxel"]
		out["end_voxel"] = [finish.x, finish.y, finish.z]
	if has_segment(marker):
		var a: Vector3 = marker["start"]
		var b: Vector3 = marker["end"]
		out["start"] = [a.x, a.y, a.z]
		out["end"] = [b.x, b.y, b.z]
	if marker.has("side"):
		var sd: Vector3i = marker["side"]
		out["side"] = [sd.x, sd.y, sd.z]
	return out


static func is_valid(marker: Dictionary) -> bool:
	if not marker.has("kind") or not marker.has("voxel") or not marker.has("normal") or not marker.has("dir"):
		return false
	var kind := int(marker["kind"])
	if kind < 0 or kind > KIND_AIR_GOAL:
		return false
	var n: Variant = marker["normal"]
	var d: Variant = marker["dir"]
	var v: Variant = marker["voxel"]
	if not (n is Vector3i) or not (d is Vector3i) or not (v is Vector3i):
		return false
	if not _is_unit_axis(n) or not _is_unit_axis(d):
		return false
	if _dot_i(n as Vector3i, d as Vector3i) != 0:
		return false
	if AirRoute.is_air(kind):
		return AirRoute.valid_marker(marker)
	if int(kind) == KIND_PATH and has_segment(marker):
		# 平面路径的起终点必须在同一平面上（高度衔接交给倾斜路径）。
		var s: Vector3 = marker["start"]
		var e: Vector3 = marker["end"]
		if absf((e - s).dot(Vector3(n as Vector3i))) > 0.01:
			return false
	return true


static func _dot_i(a: Vector3i, b: Vector3i) -> int:
	return a.x * b.x + a.y * b.y + a.z * b.z


static func _cross_i(a: Vector3i, b: Vector3i) -> Vector3i:
	return Vector3i(
		a.y * b.z - a.z * b.y,
		a.z * b.x - a.x * b.z,
		a.x * b.y - a.y * b.x
	)


static func _vec3i(value) -> Vector3i:
	if value is Vector3i:
		return value
	if value is Array and value.size() >= 3:
		return Vector3i(int(value[0]), int(value[1]), int(value[2]))
	return Vector3i.ZERO


static func _vec3(value) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3(INF, INF, INF)


static func _is_unit_axis(v: Vector3i) -> bool:
	return absi(v.x) + absi(v.y) + absi(v.z) == 1


static func _dominant_axis(v: Vector3i) -> Vector3i:
	var ax := absi(v.x)
	var ay := absi(v.y)
	var az := absi(v.z)
	if ax >= ay and ax >= az:
		return Vector3i(1 if v.x >= 0 else -1, 0, 0)
	if ay >= az:
		return Vector3i(0, 1 if v.y >= 0 else -1, 0)
	return Vector3i(0, 0, 1 if v.z >= 0 else -1)


static func _unit_axis(v: Vector3i, fallback: Vector3i) -> Vector3i:
	if _is_unit_axis(v):
		return v
	return fallback


static func snap_dir(dir: Vector3i, normal: Vector3i) -> Vector3i:
	## 保证移动方向始终落在法线的正交平面内，且为单轴单位向量。
	if _is_unit_axis(dir) and _dot_i(dir, normal) == 0:
		return dir
	var axes: Array[Vector3i] = [
		Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
		Vector3i(0, 1, 0), Vector3i(0, -1, 0),
		Vector3i(0, 0, 1), Vector3i(0, 0, -1)
	]
	for a in axes:
		if _dot_i(a, normal) == 0:
			return a
	return Vector3i(0, 0, 1)


static func rotate_dir(dir: Vector3i, normal: Vector3i, steps: int = 1) -> Vector3i:
	## 绕平面法线按 90° 步进旋转面内方向（R 键）。
	var d := snap_dir(dir, normal)
	var n := _unit_axis(normal, Vector3i(0, 1, 0))
	var turns := ((steps % 4) + 4) % 4
	for _i in turns:
		d = _cross_i(n, d)
	return d


static func tangent_dirs(normal: Vector3i) -> Array[Vector3i]:
	var n := _unit_axis(normal, Vector3i(0, 1, 0))
	var first := snap_dir(Vector3i(0, 0, 1), n)
	var second := _cross_i(n, first)
	return [first, second, -first, -second]


static func surface_basis(marker: Dictionary) -> Dictionary:
	## 局部 (u, v) 分别沿侧向 s 与移动方向 f，n 为平面法线；镜像由各物件图案体现。
	var n := Vector3(marker["normal"])
	var f := Vector3(marker["dir"])
	var s := Vector3(_cross_i(marker["normal"], marker["dir"]))
	var voxel: Vector3i = marker["voxel"]
	var origin := GameData.face_center(voxel, marker["normal"]) + n * LIFT
	return {"n": n, "f": f, "s": s, "origin": origin}


static func build_visual(marker: Dictionary, solid_voxels: Dictionary = {}) -> Node3D:
	## 按物件种类生成完整外貌：底面 + 图案 + 白色外框 + 网格线。
	## 预览与已放置物件共用，保证「预览时显示完整外貌」；传入实心体素时，
	## 起终点的整格延伸会被裁剪到实心方块外，避免路径带插进墙体。
	var root := Node3D.new()
	root.name = "PathMarker"
	if not is_valid(marker):
		return root
	var basis := surface_basis(marker)
	var kind := int(marker["kind"])
	if AirRoute.is_air(kind):
		_build_air_visual(root, marker)
		return root
	var yellow_quads: Array = []
	var red_quads: Array = []
	var blue_quads: Array = []
	var edge_quads: Array = []
	var grid_quads: Array = []
	if kind == KIND_RAMP and has_segment(marker) and marker.has("side"):
		_build_segment_path(ramp_basis(marker), yellow_quads, red_quads, edge_quads)
	elif kind == KIND_PATH and has_segment(marker):
		_build_segment_path(segment_basis(marker, solid_voxels), yellow_quads, red_quads, edge_quads)
	elif kind == KIND_SPAWN:
		_build_spawn(basis, yellow_quads, red_quads, edge_quads, grid_quads)
	elif kind == KIND_PATH:
		_build_path(basis, yellow_quads, red_quads, edge_quads, grid_quads)
	elif kind == KIND_GOAL:
		_build_goal(basis, blue_quads, edge_quads, grid_quads)
	else:
		_build_corner(basis, yellow_quads, red_quads, edge_quads, grid_quads)
	var batches: Array = []
	if not yellow_quads.is_empty():
		batches.append({"quads": yellow_quads, "color": COLOR_BASE})
	if not blue_quads.is_empty():
		batches.append({"quads": blue_quads, "color": COLOR_BLUE})
	if not grid_quads.is_empty():
		batches.append({"quads": grid_quads, "color": COLOR_GRID})
	if not red_quads.is_empty():
		batches.append({"quads": red_quads, "color": COLOR_RED})
	# 白色轮廓直接画在路径本体上（同一网格、顶点色），不再作为独立物体节点。
	if not edge_quads.is_empty():
		batches.append({"quads": edge_quads, "color": COLOR_EDGE})
	_add_quad_batch(root, "PathSurface", batches)
	return root


static func _build_air_visual(root: Node3D, marker: Dictionary) -> void:
	## 交叉双面虚线与朝前箭头，从俯视或侧视都能看见；起终点用双环悬标区分。
	var origin := AirRoute.center(marker["voxel"])
	var kind := int(marker["kind"])
	var cyan: Array = []
	var accent: Array = []
	var color := Color(0.9, 1.0, 1.0)
	if kind == KIND_AIR_PATH:
		var delta := AirRoute.center(marker["end_voxel"]) - origin
		var f := delta.normalized()
		var n := f.cross(Vector3.UP if absf(f.y) < 0.95 else Vector3.RIGHT).normalized()
		var length := delta.length() / U
		var count := clampi(ceili(length / 1.5), 1, 128)
		var step := length / count
		for side in [n, f.cross(n)]:
			var basis := {"origin": origin, "f": f, "s": side, "n": f.cross(side)}
			for i in count:
				var mid := (i + 0.5) * step
				_quad(cyan, basis, -0.048, mid - step * 0.41, 0.048, mid + step * 0.33)
				for sign in [-1, 1]:
					_bar(accent, basis, sign * 0.20, mid - 0.08, 0.0, mid + 0.17, 0.065, 0.02)
	else:
		color = Color(1, 0.38, 0.20) if kind == KIND_AIR_SPAWN else Color(0.63, 0.42, 1)
		for axis in [Vector3.FORWARD, Vector3.UP]:
			var basis := {"origin": origin, "f": axis, "s": Vector3.RIGHT, "n": axis.cross(Vector3.RIGHT)}
			for i in 16:
				var a := Vector2.from_angle(i * TAU / 16.0) * 0.43
				var b := Vector2.from_angle((i + 1) * TAU / 16.0) * 0.43
				_bar(cyan, basis, a.x, a.y, b.x, b.y, 0.05)
			if kind == KIND_AIR_SPAWN:
				_solid_arrow(accent, basis, 0, 0, 0.085, -0.26, 0.025, 0.24, 0.31)
			else:
				_perimeter(accent, basis, -0.21, -0.21, 0.21, 0.21, 0.09)
	_add_quad_batch(root, "AirRoute", [
		{"quads": cyan, "color": Color(0.12, 0.95, 1.0)}, {"quads": accent, "color": color}])


static func _pt(basis: Dictionary, u: float, v: float, lift: float = 0.0) -> Vector3:
	return basis["origin"] + basis["s"] * (u * U) + basis["f"] * (v * U) + basis["n"] * lift


static func _quad(quads: Array, basis: Dictionary,
		u0: float, v0: float, u1: float, v1: float, lift: float = 0.0) -> void:
	quads.append([
		_pt(basis, u0, v0, lift), _pt(basis, u1, v0, lift),
		_pt(basis, u1, v1, lift), _pt(basis, u0, v1, lift)
	])


static func _bar(quads: Array, basis: Dictionary,
		u0: float, v0: float, u1: float, v1: float,
		thickness: float, lift: float = 0.0) -> void:
	## 在平面内以细长四边形绘制线段，对任意法线方向一律成立。
	var du := u1 - u0
	var dv := v1 - v0
	var len := sqrt(du * du + dv * dv)
	if len < 0.0001:
		return
	var hu := -dv / len * thickness * 0.5
	var hv := du / len * thickness * 0.5
	quads.append([
		_pt(basis, u0 - hu, v0 - hv, lift), _pt(basis, u1 - hu, v1 - hv, lift),
		_pt(basis, u1 + hu, v1 + hv, lift), _pt(basis, u0 + hu, v0 + hv, lift)
	])


static func _perimeter(quads: Array, basis: Dictionary,
		u0: float, v0: float, u1: float, v1: float,
		thickness: float, lift: float = 0.0) -> void:
	_bar(quads, basis, u0, v0, u1, v0, thickness, lift)
	_bar(quads, basis, u1, v0, u1, v1, thickness, lift)
	_bar(quads, basis, u1, v1, u0, v1, thickness, lift)
	_bar(quads, basis, u0, v1, u0, v0, thickness, lift)


static func _solid_arrow(quads: Array, basis: Dictionary,
		cu: float, cv: float, shaft_w: float, shaft_back: float,
		shaft_front: float, head_w: float, tip: float, lift: float = 0.0) -> void:
	_quad(quads, basis, cu - shaft_w, cv + shaft_back, cu + shaft_w, cv + shaft_front, lift)
	quads.append([
		_pt(basis, cu - head_w, cv + shaft_front, lift),
		_pt(basis, cu + head_w, cv + shaft_front, lift),
		_pt(basis, cu, cv + tip, lift)
	])


static func _hollow_arrow(quads: Array, basis: Dictionary,
		cu: float, cv: float, scale: float, thickness: float,
		lift: float = 0.0, v_scale: float = 1.0) -> void:
	## 空心红色箭头轮廓（闭合折线，外形指向 +v 即移动方向；v_scale 用于按格长拉伸）。
	var pts: Array = [
		[-0.10, -0.34], [0.10, -0.34], [0.10, 0.02],
		[0.30, 0.02], [0.00, 0.36], [-0.30, 0.02], [-0.10, 0.02]
	]
	for i in pts.size():
		var a: Array = pts[i]
		var b: Array = pts[(i + 1) % pts.size()]
		_bar(quads, basis,
			cu + float(a[0]) * scale, cv + float(a[1]) * scale * v_scale,
			cu + float(b[0]) * scale, cv + float(b[1]) * scale * v_scale,
			thickness, lift)


static func _cell_exit_distance(dir: Vector3) -> float:
	## 从格子表面中心沿 dir 走到所在格边界所需距离（保证起终点格被完整覆盖）。
	var dist := INF
	for axis in 3:
		var c := absf(dir[axis])
		if c > 0.000001:
			dist = minf(dist, 0.5 * U / c)
	return dist if dist < INF else 0.5 * U


const SOLID_MARGIN := 0.001  ## 仅判定实心方块严格内部；贴面路径不算穿墙


static func _point_near_solid(p: Vector3, solid_voxels: Dictionary,
		margin: float = SOLID_MARGIN) -> bool:
	## 判断点是否进入任意实心方块内部（贴面/贴棱的外表面不算穿墙）。
	var cell := Vector3i(floori(p.x / U), floori(p.y / U), floori(p.z / U))
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				var v := cell + Vector3i(dx, dy, dz)
				if not solid_voxels.has(v):
					continue
				var lo := Vector3(v) * U + Vector3.ONE * margin
				var hi := Vector3(v + Vector3i(1, 1, 1)) * U - Vector3.ONE * margin
				if p.x > lo.x and p.x < hi.x \
						and p.y > lo.y and p.y < hi.y \
						and p.z > lo.z and p.z < hi.z:
					return true
	return false


static func _clamp_extension(origin: Vector3, dir: Vector3, max_dist: float,
		solid_voxels: Dictionary, side: Vector3 = Vector3.ZERO) -> float:
	## 从 origin 沿 dir 延伸，遇到实心方块（含 3 格带宽两侧）时停在方块外。
	var steps := maxi(2, int(ceil(max_dist / (0.1 * U))))
	var safe := 0.0
	for i in range(1, steps + 1):
		var d := max_dist * float(i) / float(steps)
		var p := origin + dir * d
		var hit := _point_near_solid(p, solid_voxels)
		if not hit and side.length_squared() > 0.01:
			var off := side * (1.5 * U)
			hit = _point_near_solid(p + off, solid_voxels) \
				or _point_near_solid(p - off, solid_voxels)
		if hit:
			return safe
		safe = d
	return max_dist


static func segment_hits_solid(a: Vector3, b: Vector3,
		solid_voxels: Dictionary, margin: float = SOLID_MARGIN) -> bool:
	## 线段是否穿过实心方块；按 0.1 格步长采样，覆盖所有 1×1×1 体素。
	if solid_voxels.is_empty():
		return false
	var length := a.distance_to(b)
	if length < 0.001:
		return _point_near_solid(a, solid_voxels, margin)
	var steps := maxi(2, int(ceil(length / (0.1 * U))))
	for i in range(steps + 1):
		if _point_near_solid(a.lerp(b, float(i) / float(steps)), solid_voxels, margin):
			return true
	return false


static func clip_polyline_outside_solids(points: Array,
		solid_voxels: Dictionary, margin: float = SOLID_MARGIN) -> Array[Vector3]:
	## 保证敌人行动折线的每一段都不进入实心方块：遇到实心即在表面前停下，
	## 宁可停在墙前，也绝不穿墙。
	var out: Array[Vector3] = []
	if points.is_empty():
		return out
	if solid_voxels.is_empty():
		for p in points:
			out.append(Vector3(p))
		return out
	out.append(Vector3(points[0]))
	var eps := 0.02 * U
	for i in range(1, points.size()):
		var a: Vector3 = out[out.size() - 1]
		var b: Vector3 = Vector3(points[i])
		var length := a.distance_to(b)
		if length < 0.001:
			continue
		var steps := maxi(2, int(ceil(length / (0.1 * U))))
		var hit_at := -1.0
		for s in range(steps + 1):
			var t := float(s) / float(steps)
			if _point_near_solid(a.lerp(b, t), solid_voxels, margin):
				hit_at = t
				break
		if hit_at < 0.0:
			out.append(b)
			continue
		var stop_t := maxf(0.0, hit_at - eps / length)
		if stop_t > 0.001:
			out.append(a.lerp(b, stop_t))
		break
	return out


static func marker_hits_solid(marker: Dictionary, solid_voxels: Dictionary) -> bool:
	## 方向物件整体（含 3 格带宽与整格延伸）是否穿入实心方块。
	if solid_voxels.is_empty() or not is_valid(marker):
		return false
	var kind := int(marker["kind"])
	if has_segment(marker):
		var basis: Dictionary
		if kind == KIND_RAMP:
			basis = ramp_basis(marker)
		else:
			basis = segment_basis(marker, solid_voxels)
		var n: Vector3 = basis["n"]
		var f: Vector3 = basis["f"]
		var s: Vector3 = basis["s"]
		var a: Vector3 = basis["origin"]
		var b: Vector3 = a + f * (float(basis["length_u"]) * U)
		var edges: Array[Vector3] = [Vector3.ZERO, s * (1.5 * U), -s * (1.5 * U)]
		for off in edges:
			if segment_hits_solid(a + off, b + off, solid_voxels):
				return true
		return false
	var b2 := surface_basis(marker)
	var center: Vector3 = b2["origin"]
	var s2: Vector3 = b2["s"]
	var f2: Vector3 = b2["f"]
	if kind == KIND_CORNER:
		# 3×3 去四角十字：只检查中心与四条臂，不检查被去掉的四个角。
		for off in [Vector3.ZERO, s2 * U, -s2 * U, f2 * U, -f2 * U]:
			if _point_near_solid(center + off, solid_voxels):
				return true
		for arm in [s2, -s2, f2, -f2]:
			for side_off in [-0.45 * U, 0.45 * U]:
				var perp := f2 if absf(arm.dot(s2)) > 0.5 else s2
				if _point_near_solid(center + arm * (1.45 * U) + perp * side_off, solid_voxels):
					return true
		return false
	var half_s := 1.5 * U
	var half_f := 0.5 * U
	for u in [-half_s, 0.0, half_s]:
		for v in [-half_f, 0.0, half_f]:
			if _point_near_solid(center + s2 * u + f2 * v, solid_voxels):
				return true
	return false


static func segment_basis(marker: Dictionary, solid_voxels: Dictionary = {}) -> Dictionary:
	## 平面路径的局部基：f 沿起点→终点，s 为 3 格带宽侧向。
	## 带 side 时按正方体棱边/格线精确对齐（start→end 即真实长度，允许 1 格）；
	## 否则沿用旧格中心 + 两端半格延伸口径，且延伸遇实心方块时停在方块外表面。
	var n := Vector3(marker["normal"])
	var a: Vector3 = marker["start"]
	var b: Vector3 = marker["end"]
	if marker.has("side"):
		var s_axis := Vector3(marker["side"])
		var delta_edge := b - a
		var f_edge := delta_edge - s_axis * delta_edge.dot(s_axis)
		if f_edge.length_squared() < 0.0001:
			f_edge = n.cross(s_axis)
		if f_edge.length_squared() < 0.0001:
			f_edge = delta_edge
		f_edge = f_edge.normalized()
		var lift_edge := n * LIFT
		var origin_edge := a + lift_edge
		var tail_edge := b + lift_edge
		return {
			"origin": origin_edge, "n": n, "f": f_edge, "s": s_axis.normalized(),
			"length_u": (tail_edge - origin_edge).length() / U,
			"spans": _dda_spans(origin_edge, tail_edge - origin_edge)
		}
	var delta := b - a
	var length := maxf(0.001, delta.length())
	var f := delta / length
	var s := n.cross(f)
	if s.length_squared() < 0.0001:
		var ref := Vector3.UP if absf(n.y) < 0.9 else Vector3.FORWARD
		s = ref.cross(f)
		if s.length_squared() < 0.0001:
			s = Vector3.RIGHT.cross(f)
	var lift := n * LIFT
	var back := _cell_exit_distance(-f)
	var fwd := _cell_exit_distance(f)
	if not solid_voxels.is_empty():
		back = _clamp_extension(a + lift, -f, back, solid_voxels, s.normalized())
		fwd = _clamp_extension(b + lift, f, fwd, solid_voxels, s.normalized())
	var origin := a + lift - f * back
	var tail := b + lift + f * fwd
	return {
		"origin": origin, "n": n, "f": f, "s": s.normalized(),
		"length_u": (tail - origin).length() / U, "spans": _dda_spans(origin, tail - origin)
	}


static func ramp_basis(marker: Dictionary) -> Dictionary:
	## 倾斜路径的局部基：s 沿长度 3 的端边，f 沿起点→终点斜面方向，
	## 图案与平面路径完全相同，再按每格实际长度逐格拉伸以衔接箭头。
	var s := Vector3(marker["side"])
	var a: Vector3 = marker["start"]
	var b: Vector3 = marker["end"]
	var delta := b - a
	var f := delta - s * delta.dot(s)
	if f.length_squared() < 0.0001:
		f = delta
	f = f.normalized()
	var n := s.cross(f).normalized()
	a += n * LIFT
	b += n * LIFT
	return {
		"origin": a, "n": n, "f": f, "s": s,
		"length_u": (b - a).length() / U, "spans": _dda_spans(a, b - a)
	}


static func _dda_spans(a: Vector3, delta: Vector3) -> Array:
	## 3D 网格 DDA：求线段穿过的每个体素格在路径轴上的 (v0, v1)（单位：格）。
	var out: Array = []
	var length := delta.length()
	if length < 0.0001:
		return out
	var cell := Vector3i(floori(a.x / U), floori(a.y / U), floori(a.z / U))
	var t_max := [INF, INF, INF]
	var t_delta := [INF, INF, INF]
	var step := [0, 0, 0]
	for axis in 3:
		var da := float(delta[axis])
		if absf(da) < 0.000001:
			continue
		var boundary := 0.0
		if da > 0.0:
			boundary = float(cell[axis] + 1) * U
			step[axis] = 1
		else:
			boundary = float(cell[axis]) * U
			step[axis] = -1
		t_max[axis] = (boundary - a[axis]) / da
		t_delta[axis] = U / absf(da)
	var t_cur := 0.0
	var guard := 0
	while t_cur < 0.9999 and guard < 4096:
		guard += 1
		var axis := 0
		if t_max[1] < t_max[axis]:
			axis = 1
		if t_max[2] < t_max[axis]:
			axis = 2
		var t_next := minf(1.0, float(t_max[axis]))
		if t_next - t_cur > 0.02:
			out.append(Vector2(t_cur * length / U, t_next * length / U))
		if t_next >= 1.0:
			break
		t_cur = t_next
		cell[axis] += step[axis]
		t_max[axis] += t_delta[axis]
	var total_u := length / U
	if out.is_empty():
		out.append(Vector2(0.0, total_u))
	else:
		out[0] = Vector2(0.0, out[0].y)
		var tail: float = total_u - float(out[out.size() - 1].y)
		if tail > 0.02:
			out.append(Vector2(out[out.size() - 1].y, total_u))
		else:
			out[out.size() - 1] = Vector2(out[out.size() - 1].x, total_u)
	return out


static func _build_segment_path(basis: Dictionary, yellow: Array,
		red: Array, edge: Array) -> void:
	## 连续黄色底 + 仅外轮廓（无内部分割边）+ 按每格实际长度拉伸的空心红箭头。
	var lu := float(basis["length_u"])
	var inset := BAR_THICKNESS * 0.5
	_quad(yellow, basis, -1.5, 0.0, 1.5, lu, 0.0)
	_bar(edge, basis, -1.5 + inset, 0.0, -1.5 + inset, lu, BAR_THICKNESS, 0.25)
	_bar(edge, basis, 1.5 - inset, 0.0, 1.5 - inset, lu, BAR_THICKNESS, 0.25)
	_bar(edge, basis, -1.5, inset, 1.5, inset, BAR_THICKNESS, 0.25)
	_bar(edge, basis, -1.5, lu - inset, 1.5, lu - inset, BAR_THICKNESS, 0.25)
	for span in basis["spans"]:
		var v0 := float(span.x)
		var v1 := float(span.y)
		var cell_len := v1 - v0
		if cell_len < 0.18:
			continue
		_hollow_arrow(red, basis, 0.0, (v0 + v1) * 0.5, 0.95,
			GRID_THICKNESS * 2.2, 1.2, cell_len * 0.92)


static func _build_spawn(basis: Dictionary, yellow: Array, red: Array,
		edge: Array, grid: Array) -> void:
	## 3×1 出怪口（宽 3 格、沿移动方向 1 格）+ 3 个指向移动方向的红色实心箭头。
	_quad(yellow, basis, -1.5, -0.5, 1.5, 0.5)
	_bar(grid, basis, -0.5, -0.5, -0.5, 0.5, GRID_THICKNESS, 0.4)
	_bar(grid, basis, 0.5, -0.5, 0.5, 0.5, GRID_THICKNESS, 0.4)
	_perimeter(edge, basis, -1.5, -0.5, 1.5, 0.5, BAR_THICKNESS, 0.25)
	for u in [-1.0, 0.0, 1.0]:
		_solid_arrow(red, basis, u, 0.0, 0.10, -0.38, -0.03, 0.26, 0.34, 1.2)


static func _build_path(basis: Dictionary, yellow: Array, red: Array,
		edge: Array, grid: Array) -> void:
	## 旧式单格 3×1 路径（内部无边轮廓），中间格为空心红箭头。
	_quad(yellow, basis, -1.5, -0.5, 1.5, 0.5)
	_perimeter(edge, basis, -1.5, -0.5, 1.5, 0.5, BAR_THICKNESS, 0.25)
	_hollow_arrow(red, basis, 0.0, 0.0, 1.0, GRID_THICKNESS * 2.2, 1.2)


static func _build_goal(basis: Dictionary, blue: Array, edge: Array, grid: Array) -> void:
	## 3×1 蓝色终点（宽 3 格、沿移动方向 1 格）；敌人中心进入此面积即算进家。
	_quad(blue, basis, -1.5, -0.5, 1.5, 0.5)
	_bar(grid, basis, -0.5, -0.5, -0.5, 0.5, GRID_THICKNESS, 0.4)
	_bar(grid, basis, 0.5, -0.5, 0.5, 0.5, GRID_THICKNESS, 0.4)
	_perimeter(edge, basis, -1.5, -0.5, 1.5, 0.5, BAR_THICKNESS, 0.25)


static func _build_corner(basis: Dictionary, yellow: Array, red: Array,
		edge: Array, grid: Array) -> void:
	## 3×3 去掉 4 个角的十字形：中心红色，其余 4 臂及 4 条外沿面均为黄色；
	## 外层 12 条边统一用细白色轮廓完整画出，不被黄色臂端条盖住。
	_quad(red, basis, -0.5, -0.5, 0.5, 0.5)
	for arm in [[0.0, 1.0], [0.0, -1.0], [1.0, 0.0], [-1.0, 0.0]]:
		var cu := float(arm[0])
		var cv := float(arm[1])
		_quad(yellow, basis, cu - 0.5, cv - 0.5, cu + 0.5, cv + 0.5)
	_bar(yellow, basis, -0.45, 1.5, 0.45, 1.5, GRID_THICKNESS * 2.0, 0.4)
	_bar(yellow, basis, -0.45, -1.5, 0.45, -1.5, GRID_THICKNESS * 2.0, 0.4)
	_bar(yellow, basis, 1.5, -0.45, 1.5, 0.45, GRID_THICKNESS * 2.0, 0.4)
	_bar(yellow, basis, -1.5, -0.45, -1.5, 0.45, GRID_THICKNESS * 2.0, 0.4)
	_boundary_plus(edge, basis, BAR_THICKNESS, 0.25)


static func _boundary_plus(edge: Array, basis: Dictionary, thickness: float, lift: float) -> void:
	var pts: Array = [
		[-0.5, 1.5], [0.5, 1.5], [0.5, 0.5], [1.5, 0.5],
		[1.5, -0.5], [0.5, -0.5], [0.5, -1.5], [-0.5, -1.5],
		[-0.5, -0.5], [-1.5, -0.5], [-1.5, 0.5], [-0.5, 0.5]
	]
	for i in pts.size():
		var a: Array = pts[i]
		var b: Array = pts[(i + 1) % pts.size()]
		_bar(edge, basis, float(a[0]), float(a[1]), float(b[0]), float(b[1]), thickness, lift)


static func _turn_dir(marker: Dictionary) -> Vector3i:
	var n := _unit_axis(marker["normal"], Vector3i(0, 1, 0))
	var f := snap_dir(marker["dir"], n)
	var turn := _cross_i(n, f)
	if bool(marker.get("mirror", false)):
		turn = -turn
	return turn


static func _arm_of_world_dir(marker: Dictionary, world_dir: Vector3i) -> Vector2i:
	## 返回世界方向在局部 (s, f) 基下的臂向量（-1/0/1）。
	var basis := surface_basis(marker)
	var w := Vector3(world_dir)
	return Vector2i(
		int(round(w.dot(basis["s"]))),
		int(round(w.dot(basis["f"])))
	)


static func infer_corner(marker: Dictionary, markers: Array) -> Dictionary:
	## 根据同一平面上相邻已放置路径/出生点，自动选择拐点的进/出连接臂。
	if int(marker["kind"]) != KIND_CORNER:
		return marker
	var center := GameData.face_center(marker["voxel"], marker["normal"])
	var neighbors: Dictionary = {}
	for item in markers:
		if not is_valid(item):
			continue
		if AirRoute.is_air(int(item["kind"])) or int(item["kind"]) == KIND_CORNER \
				or (item["normal"] as Vector3i) != (marker["normal"] as Vector3i):
			continue
		var pos := GameData.face_center(item["voxel"], item["normal"])
		for d in tangent_dirs(marker["normal"]):
			if pos.distance_to(center + Vector3(d) * U) < 0.1:
				neighbors[d] = true
	if neighbors.is_empty():
		return marker
	var best_score := -1
	var best_dir: Vector3i = marker["dir"]
	var best_mirror: bool = bool(marker["mirror"])
	for d in tangent_dirs(marker["normal"]):
		for m in [false, true]:
			var cand := make(KIND_CORNER, marker["voxel"], marker["normal"], d, m)
			var score := 0
			if neighbors.has(-d):
				score += 2
			if neighbors.has(_turn_dir(cand)):
				score += 2
			if score > best_score:
				best_score = score
				best_dir = d
				best_mirror = m
	return make(KIND_CORNER, marker["voxel"], marker["normal"], best_dir, best_mirror)


static func has_marker_path(cfg: Dictionary) -> bool:
	## 是否存在「出怪口 + 至少一个路径/拐点」组成的物件路线。
	var has_spawn := false
	var has_follow := false
	for entry in cfg.get("markers", []):
		var m := from_cfg(entry)
		if not is_valid(m) or AirRoute.is_air(int(m["kind"])):
			continue
		var k := int(m["kind"])
		if k == KIND_SPAWN:
			has_spawn = true
		elif k != KIND_SPAWN:
			has_follow = true
	return has_spawn and has_follow


static func _node_ports(node: Dictionary) -> Array[Vector3i]:
	var n: Vector3i = node["normal"]
	if bool(node.get("is_segment", false)):
		return tangent_dirs(n)
	if bool(node["has_corner"]):
		return tangent_dirs(n)
	var out: Array[Vector3i] = []
	for d in node["path_dirs"]:
		if not out.has(d):
			out.append(d)
		if not out.has(-d):
			out.append(-d)
	var sd: Vector3i = node["spawn_dir"]
	if _is_unit_axis(sd):
		if not out.has(sd):
			out.append(sd)
		if not out.has(-sd):
			out.append(-sd)
	var gd: Vector3i = node["goal_dir"]
	if _is_unit_axis(gd):
		if not out.has(gd):
			out.append(gd)
		if not out.has(-gd):
			out.append(-gd)
	return out


static func _node_key(center: Vector3, normal: Vector3i) -> String:
	return "%s|%d,%d,%d" % [str(normal), roundi(center.x * 10.0),
		roundi(center.y * 10.0), roundi(center.z * 10.0)]


static func _build_nodes(markers_raw: Array) -> Array[Dictionary]:
	## 将同一表面同位置的多个物件合并为一个节点（支持拐点与路径重合、起终点直连路径段）。
	var nodes: Array[Dictionary] = []
	var keys: Dictionary = {}
	for entry in markers_raw:
		var m: Dictionary = entry if (entry is Dictionary and is_valid(entry)) else from_cfg(entry)
		if not is_valid(m) or has_segment(m) or AirRoute.is_air(int(m["kind"])):
			continue
		var normal: Vector3i = m["normal"]
		var center := GameData.face_center(m["voxel"], normal) + Vector3(normal) * LIFT
		var key := _node_key(center, normal)
		if not keys.has(key):
			var dirs: Array[Vector3i] = []
			nodes.append({
				"center": center, "normal": normal, "has_corner": false,
				"has_goal": false, "spawn_dir": Vector3i.ZERO, "goal_dir": Vector3i.ZERO,
				"path_dirs": dirs, "corner_dir": Vector3i.ZERO, "corner_mirror": false,
				"neighbors": [], "seg_links": [], "is_segment": false
			})
			keys[key] = nodes.size() - 1
		var node: Dictionary = nodes[keys[key]]
		var kind := int(m["kind"])
		if kind == KIND_SPAWN:
			node["spawn_dir"] = m["dir"]
		elif kind == KIND_PATH:
			(node["path_dirs"] as Array[Vector3i]).append(m["dir"])
		elif kind == KIND_GOAL:
			node["has_goal"] = true
			node["goal_dir"] = m["dir"]
		else:
			node["has_corner"] = true
			node["corner_dir"] = m["dir"]
			node["corner_mirror"] = bool(m["mirror"])
	# 起终点直连路径段：两端建立或复用节点并互连，支持水平、竖直与任意斜向；
	# 同时按主轴补端口，使普通出怪口/拐点/终点仍可按邻格接入。
	for entry in markers_raw:
		var m: Dictionary = entry if (entry is Dictionary and is_valid(entry)) else from_cfg(entry)
		if not is_valid(m) or (int(m["kind"]) != KIND_PATH and int(m["kind"]) != KIND_RAMP) \
				or not has_segment(m):
			continue
		var normal: Vector3i = m["normal"]
		var a: Vector3 = m["start"] + Vector3(normal) * LIFT
		var b: Vector3 = m["end"] + Vector3(normal) * LIFT
		var near := int(m["kind"]) == KIND_RAMP
		var ia := _ensure_node(nodes, keys, a, normal, near)
		var ib := _ensure_node(nodes, keys, b, normal, near)
		if ia == ib:
			continue
		var ab := (b - a).normalized()
		nodes[ia]["is_segment"] = true
		nodes[ib]["is_segment"] = true
		(nodes[ia]["seg_links"] as Array).append({"to": ib, "dir": ab})
		(nodes[ib]["seg_links"] as Array).append({"to": ia, "dir": -ab})
		var ax := absf(ab.x)
		var ay := absf(ab.y)
		var az := absf(ab.z)
		var port := Vector3i(
			1 if (ax >= ay and ax >= az) else 0,
			1 if (ay > ax and ay >= az) else 0,
			1 if (az > ax and az > ay) else 0)
		if ab.x < 0.0:
			port.x = -1
		if ab.y < 0.0:
			port.y = -1
		if ab.z < 0.0:
			port.z = -1
		if _is_unit_axis(port) and _dot_i(port, normal) == 0:
			var pa := nodes[ia]["path_dirs"] as Array[Vector3i]
			if not pa.has(port):
				pa.append(port)
			var pb := nodes[ib]["path_dirs"] as Array[Vector3i]
			if not pb.has(-port):
				pb.append(-port)
	# 相邻同平面节点按端口相连（方向必须与路径自身朝向一致）。
	for i in nodes.size():
		for j in range(i + 1, nodes.size()):
			var a: Dictionary = nodes[i]
			var b: Dictionary = nodes[j]
			if (a["normal"] as Vector3i) != (b["normal"] as Vector3i):
				continue
			var delta: Vector3 = b["center"] - a["center"]
			if absf(delta.dot(Vector3(a["normal"]))) > 1.0 or absf(delta.length() - U) > 1.0:
				continue
			var d := Vector3i(roundi(delta.x / U), roundi(delta.y / U), roundi(delta.z / U))
			if not _is_unit_axis(d) or _dot_i(d, a["normal"]) != 0:
				continue
			if _node_ports(a).has(d) and _node_ports(b).has(-d):
				(a["neighbors"] as Array).append({"to": j, "dir": d})
				(b["neighbors"] as Array).append({"to": i, "dir": -d})
	# 跨法线端点衔接：爬墙、天花板与地面路径位于不同法线平面，
	# 在交界处位置重合或半格相邻时建立双向 seg_links，使行动折线连续穿越立面与天花板。
	for i in nodes.size():
		for j in range(i + 1, nodes.size()):
			var a: Dictionary = nodes[i]
			var b: Dictionary = nodes[j]
			if (a["normal"] as Vector3i) == (b["normal"] as Vector3i):
				continue
			if not bool(a["is_segment"]) and not bool(b["is_segment"]):
				continue
			var delta: Vector3 = (b["center"] as Vector3) - (a["center"] as Vector3)
			if delta.length() > 0.65 * U:
				continue
			var dir := delta.normalized()
			if dir.length_squared() < 0.01:
				dir = Vector3.UP
			(a["seg_links"] as Array).append({"to": j, "dir": dir})
			(b["seg_links"] as Array).append({"to": i, "dir": -dir})
	# 格中心物件（出怪口/拐点/终点）与棱边对齐路径端点相差半格时建立双向衔接，
	# 使新棱边格式路径（含斜坡上高台）与格中心物件连通。
	for i in nodes.size():
		for j in range(i + 1, nodes.size()):
			var a: Dictionary = nodes[i]
			var b: Dictionary = nodes[j]
			if (a["normal"] as Vector3i) != (b["normal"] as Vector3i):
				continue
			if not bool(a["is_segment"]) and not bool(b["is_segment"]):
				continue
			var delta: Vector3 = (b["center"] as Vector3) - (a["center"] as Vector3)
			var n_half := Vector3(a["normal"])
			if absf(delta.dot(n_half)) > 0.05 * U:
				continue
			var planar_len := absf(delta.x) + absf(delta.y) + absf(delta.z)
			if absf(planar_len - 0.5 * U) > 0.05 * U:
				continue
			var dir := delta.normalized()
			(a["seg_links"] as Array).append({"to": j, "dir": dir})
			(b["seg_links"] as Array).append({"to": i, "dir": -dir})
	return nodes


static func _ensure_node(nodes: Array[Dictionary], keys: Dictionary,
		center: Vector3, normal: Vector3i, allow_near: bool = false) -> int:
	var key := _node_key(center, normal)
	if keys.has(key):
		return int(keys[key])
	if allow_near:
		var best := -1
		# 只容忍同位置节点间的表面抬升差（LIFT ~0.41）；绝不把半格外的格中心吸过来，
		# 否则斜坡端点会被替换成格中心，折线斜穿高台实心方块而被地形裁剪截断。
		var best_dist := 0.1 * U
		for i in nodes.size():
			if (nodes[i]["normal"] as Vector3i) != normal:
				continue
			var dist: float = (nodes[i]["center"] as Vector3).distance_to(center)
			if dist < best_dist:
				best_dist = dist
				best = i
		if best >= 0:
			keys[key] = best
			return best
	var dirs: Array[Vector3i] = []
	nodes.append({
		"center": center, "normal": normal, "has_corner": false,
		"has_goal": false, "spawn_dir": Vector3i.ZERO, "goal_dir": Vector3i.ZERO,
		"path_dirs": dirs, "corner_dir": Vector3i.ZERO, "corner_mirror": false,
		"neighbors": [], "seg_links": [], "is_segment": false
	})
	keys[key] = nodes.size() - 1
	return nodes.size() - 1


static func _neighbor_in_dir(node: Dictionary, dir: Vector3i) -> int:
	for nb in node["neighbors"]:
		if (nb["dir"] as Vector3i) == dir:
			return int(nb["to"])
	return -1


static func _node_dirs(node: Dictionary) -> Array:
	var out: Array = []
	var sd: Vector3i = node["spawn_dir"]
	if _is_unit_axis(sd) and not out.has(sd):
		out.append(sd)
	for d in node["path_dirs"]:
		if not out.has(d):
			out.append(d)
	var gd: Vector3i = node["goal_dir"]
	if _is_unit_axis(gd) and not out.has(gd):
		out.append(gd)
	return out


static func _corner_exit(nodes: Array[Dictionary], index: int,
		in_dir: Vector3i, visited: Dictionary) -> Dictionary:
	## 拐点转向由紧邻路径的方向决定：优先走出怪口/路径沿该臂朝外的方向，
	## 拐点与路径重合时同时参考重合路径自身方向；无邻接辅助时回退到拐点 R/Q 朝向。
	var node: Dictionary = nodes[index]
	var normal: Vector3i = node["normal"]
	var neighbors: Array = node["neighbors"]
	var best_dir := Vector3i.ZERO
	var best_to := -1
	var best_score := -1
	var overlap_dirs: Array = node["path_dirs"]
	for nb in neighbors:
		var d: Vector3i = nb["dir"]
		var ni := int(nb["to"])
		if d == in_dir or visited.has(ni):
			continue
		var score := 0
		for fd in _node_dirs(nodes[ni]):
			if fd == d:
				score += 4  # 紧邻路径朝外，明确为出口
			elif fd == -d:
				score += 1  # 紧邻路径朝内，是另一条入口
		if score > best_score:
			best_score = score
			best_dir = d
			best_to = ni
	if best_score < 4:
		for d in overlap_dirs:
			if d != in_dir and d != -in_dir and _dot_i(d, normal) == 0:
				var ni := _neighbor_in_dir(node, d)
				if ni >= 0 and not visited.has(ni):
					best_dir = d
					best_to = ni
					break
	if best_to < 0:
		var turn := _turn_dir({
			"normal": normal, "dir": node["corner_dir"], "mirror": node["corner_mirror"]
		})
		if turn != in_dir:
			var ni := _neighbor_in_dir(node, turn)
			if ni >= 0 and not visited.has(ni):
				best_dir = turn
				best_to = ni
	return {"dir": best_dir, "to": best_to}


static func build_enemy_polyline(markers_raw: Array) -> Array[Vector3]:
	## 从出怪口出发，按紧邻路径方向串联路径与拐点，得到敌人真实行动折线。
	## 无出怪口或路线不连通时返回空数组，由关卡回退到 cfg["path"] 旧折线。
	var nodes := _build_nodes(markers_raw)
	if nodes.is_empty():
		return []
	var start := -1
	for i in nodes.size():
		if _is_unit_axis((nodes[i]["spawn_dir"] as Vector3i)):
			start = i
			break
	if start < 0:
		return []
	var start_dir: Vector3i = nodes[start]["spawn_dir"]
	var points: Array[Vector3] = [nodes[start]["center"]]
	if bool(nodes[start]["has_goal"]):
		return points
	var visited := {start: true}
	var cur := start
	var in_dir := Vector3.ZERO
	var first := true
	for _step in 64:
		var node: Dictionary = nodes[cur]
		var exit_dir := Vector3.ZERO
		var next_idx := -1
		if first:
			var start_seg := _seg_link_in_dir(node, Vector3(start_dir), visited)
			if not start_seg.is_empty():
				next_idx = int(start_seg["to"])
				exit_dir = Vector3(start_seg["dir"])
			else:
				exit_dir = Vector3(start_dir)
			first = false
		elif bool(node["has_corner"]):
			var res := _corner_exit(nodes, cur,
				Vector3i(roundi(in_dir.x), roundi(in_dir.y), roundi(in_dir.z)), visited)
			exit_dir = Vector3(res["dir"])
			next_idx = int(res["to"])
			if next_idx < 0:
				var corner_seg := _first_seg_link(node, in_dir, visited)
				if not corner_seg.is_empty():
					next_idx = int(corner_seg["to"])
					exit_dir = Vector3(corner_seg["dir"])
		else:
			var seg := _first_seg_link(node, in_dir, visited)
			if not seg.is_empty():
				next_idx = int(seg["to"])
				exit_dir = Vector3(seg["dir"])
			else:
				var dirs := _node_dirs(node)
				if not dirs.is_empty():
					exit_dir = Vector3(dirs[0])
				for d in dirs:
					var ni := _neighbor_in_dir(node, d)
					if ni >= 0 and not visited.has(ni):
						exit_dir = Vector3(d)
						next_idx = ni
						break
				# 路径段端点与拐点/下一段路径的邻接方向可能不在自身 path_dirs 中，
				# 回退到未访问邻居（优先直行方向，排除来路方向，避免原路折返）。
				if next_idx < 0:
					var backward := Vector3i(roundi(in_dir.x), roundi(in_dir.y), roundi(in_dir.z))
					var forward := -backward
					var best_nb := -1
					var best_dir := Vector3.ZERO
					for nb in node["neighbors"]:
						var d3: Vector3i = nb["dir"]
						var ni := int(nb["to"])
						if visited.has(ni) or (in_dir.length_squared() > 0.01 and d3 == backward):
							continue
						best_nb = ni
						best_dir = Vector3(d3)
						if d3 == forward or bool(nodes[ni]["has_goal"]):
							break
					if best_nb >= 0:
						next_idx = best_nb
						exit_dir = best_dir
		if next_idx < 0 and exit_dir.length_squared() > 0.01 and exit_dir.dot(in_dir) < 0.7:
			var d3 := Vector3i(roundi(exit_dir.x), roundi(exit_dir.y), roundi(exit_dir.z))
			if _is_unit_axis(d3):
				var ni := _neighbor_in_dir(node, d3)
				if ni >= 0 and not visited.has(ni):
					next_idx = ni
		if next_idx < 0:
			# 路径末端若紧邻终点，直接把终点中心接入折线（中心进入面积即算进家）。
			var goal_adjacent := -1
			for nb in node["neighbors"]:
				var ni := int(nb["to"])
				if bool(nodes[ni]["has_goal"]) and not visited.has(ni):
					goal_adjacent = ni
					break
			if goal_adjacent < 0:
				for link in node["seg_links"]:
					var ni := int(link["to"])
					if bool(nodes[ni]["has_goal"]) and not visited.has(ni):
						goal_adjacent = ni
						break
			if goal_adjacent >= 0:
				points.append(nodes[goal_adjacent]["center"])
			elif exit_dir.length_squared() > 0.01:
				points.append(node["center"] + exit_dir.normalized() * (1.5 * U))
			break
		in_dir = -exit_dir.normalized()
		points.append(nodes[next_idx]["center"])
		visited[next_idx] = true
		cur = next_idx
		if bool(nodes[cur]["has_goal"]):
			break
	return points


static func _seg_link_in_dir(node: Dictionary, dir: Vector3,
		visited: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	var best_dot := 0.85
	for link in node["seg_links"]:
		if visited.has(int(link["to"])):
			continue
		var d: Vector3 = link["dir"]
		var score := d.dot(dir.normalized())
		if score > best_dot:
			best_dot = score
			best = link
	return best


static func _first_seg_link(node: Dictionary, exclude_dir: Vector3,
		visited: Dictionary) -> Dictionary:
	for link in node["seg_links"]:
		if visited.has(int(link["to"])):
			continue
		if exclude_dir.length_squared() > 0.01 \
				and Vector3(link["dir"]).dot(exclude_dir.normalized()) > 0.85:
			continue
		return link
	return {}


static func goal_areas(cfg: Dictionary) -> Array[Dictionary]:
	## 终点 3×1 面积（任意方向平面），供敌人中心进入判定「进家」。
	var out: Array[Dictionary] = []
	for entry in cfg.get("markers", []):
		var m := from_cfg(entry)
		if not is_valid(m) or int(m["kind"]) != KIND_GOAL:
			continue
		var basis := surface_basis(m)
		out.append({
			"center": basis["origin"],
			"normal": basis["n"],
			"side": basis["s"],
			"forward": basis["f"],
			"half_side": 1.5 * U,
			"half_forward": 0.5 * U
		})
	return out


static func _add_quad_batch(root: Node3D, node_name: String, batches: Array) -> void:
	## 所有颜色批次合并到同一个 MeshInstance3D，用顶点色区分；
	## 白色轮廓与路径底面/箭头成为同一物体，避免独立轮廓物体在预览时破碎或错位。
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for batch in batches:
		var quads: Array = batch["quads"]
		var color: Color = batch["color"]
		for q in quads:
			var a: Vector3 = q[0]
			var b: Vector3 = q[1]
			var c: Vector3 = q[2]
			surface.set_color(color)
			surface.add_vertex(a)
			surface.set_color(color)
			surface.add_vertex(b)
			surface.set_color(color)
			surface.add_vertex(c)
			if q.size() >= 4:
				var d: Vector3 = q[3]
				surface.set_color(color)
				surface.add_vertex(a)
				surface.set_color(color)
				surface.add_vertex(c)
				surface.set_color(color)
				surface.add_vertex(d)
	if batches.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = surface.commit()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	instance.material_override = material
	instance.position = Vector3.ZERO
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(instance)
