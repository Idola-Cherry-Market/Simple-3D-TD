extends RefCounted
## 关卡配置：统一地面（1×1×1 正方体块）、三维路径、可建造平台表面与波次。
## 地面不再区分「地面 / 台阶 / 墙」，全部由 ground 盒体数组描述的地面块组成。
## 方向口径：「向右 / 右转」一律指玩家视角内的向右（PlayerView.get_view_right()）；
## 本文件中的坐标只用世界轴 +X / -X / +Y / +Z，不以 +X 代称「右」。

const AirRoute := preload("res://scripts/air_route.gd")

const U := 15.0  ## 最小单位 15×15；路径每格最小 3U = 45×45
const SURFACE_OFFSET := 0.35  # 路径平面高于地面轮廓线（0.5 粗，半厚 0.25），不被网格线遮挡
const BARRIER_MARGIN_U := 4.0  # 玩家移动立方体屏障：地图区域 6 个方向各外扩 4 格
const PLAYER_MIN_GROUND_DISTANCE_U := 5.0  # 玩家进入关卡时的固定位置距任意地面至少 5 格
const SPAWN_AREA_SIZE := 3  # 出生点 3×3 最小格（3U×3U，与路径同宽，接在路径起点外侧）
const SPAWN_ARROW_COUNT := 3  # 出生点外侧一行 3 个箭头格
const GOAL_LENGTH_U := 1.0  # 终点 1×3 最小格（宽 3U、长 1U，接在路径终点外侧）
const PATH_WIDTH_U := 3.0  ## 路径总宽 3U = 45×45（最小宽度 3 格，恰好覆盖完整格）
const MAX_GROUND_DISTANCE_CELLS := 5.0  # 仅保留距路径 5 格以内的地面
static var ground_distance_limit: float = MAX_GROUND_DISTANCE_CELLS  ## 地面裁剪上限；编辑器可临时放宽以显示完整搭建内容


static func _group(enemy_id: String, count: int, interval: float = 0.8, delay: float = 0.0) -> Dictionary:
	return {"enemy": enemy_id, "count": count, "interval": interval, "delay": delay}


static func _wave(reward: int, groups: Array) -> Dictionary:
	return {"reward": reward, "groups": groups}


static func _marker(kind: int, voxel: Array, normal: Array, dir: Array,
		extra: Dictionary = {}) -> Dictionary:
	var out := {
		"kind": kind, "voxel": voxel, "normal": normal, "dir": dir,
		"mirror": false, "round_group": "", "round_start": 1, "round_count": 0
	}
	for k in extra.keys():
		out[k] = extra[k]
	return out


static func _seg(kind: int, start: Array, end: Array, normal: Array, dir: Array,
		extra: Dictionary = {}) -> Dictionary:
	var out := _marker(kind, [0, 0, 0], normal, dir, extra)
	out["start"] = start
	out["end"] = end
	return out


static func _base_markers() -> Array:
	## 第1关基础路线：出怪口 → 3 段平面路径 + 2 拐点 → 3×1 蓝色终点。
	return [
		_marker(0, [1, 0, 0], [0, 1, 0], [0, 0, 1], {
			"round_group": "century_vanguard", "round_start": 1, "round_count": 6
		}),
		_marker(3, [8, 0, 0], [0, 1, 0], [0, 0, 1]),
		_seg(1, [22.5, 15.0, 22.5], [22.5, 15.0, 82.5], [0, 1, 0], [0, 0, 1]),
		_seg(1, [37.5, 15.0, 97.5], [112.5, 15.0, 97.5], [0, 1, 0], [1, 0, 0]),
		_seg(1, [127.5, 15.0, 82.5], [127.5, 15.0, 22.5], [0, 1, 0], [0, 0, -1]),
		_marker(2, [8, 0, 6], [0, 1, 0], [0, 0, -1]),
		_marker(2, [1, 0, 6], [0, 1, 0], [0, 0, -1])
	]


static func build_levels() -> Dictionary:
	## 新三关：第1关为已保存的自定义关卡；第2关增加倾斜路径；第3关增加爬墙与天花板路径。
	var base_ground := [{"x": 0, "y": 0, "z": 0, "w": 10, "h": 1, "d": 10}]
	var spawn_pos := Vector3(48.0, 217.5, -37.5)
	var first := {
		"id": "0.0", "name": "第1关",
		"desc": "出怪口沿 U 形平面路径抵达蓝色终点。熟悉两段式放塔、旋转镜像与颜色免伤。",
		"ground": base_ground.duplicate(true),
		"player_spawn": spawn_pos,
		"path": [],
		"waves": [],
		"markers": _base_markers()
	}

	# 第2关：在第1关基础上，把中间一段改为「地面 → 上升倾斜路径 → 高台平面路径 → 下降倾斜路径 → 地面」。
	# 两段倾斜路径都在高台两个外立面之外的自由空间中爬升/下降，绝不穿过实心方块。
	var second_markers := _base_markers()
	second_markers[0]["round_group"] = "century_swarm"
	second_markers[3] = _seg(1, [37.5, 15.0, 97.5], [45.0, 15.0, 97.5], [0, 1, 0], [1, 0, 0])
	second_markers.insert(4, _seg(4, [45.0, 15.0, 97.5], [60.0, 45.0, 97.5],
		[0, 1, 0], [1, 0, 0], {"side": [0, 0, 1]}))
	second_markers.insert(5, _seg(1, [60.0, 45.0, 97.5], [90.0, 45.0, 97.5],
		[0, 1, 0], [1, 0, 0]))
	second_markers.insert(6, _seg(4, [90.0, 45.0, 97.5], [105.0, 15.0, 97.5],
		[0, 1, 0], [1, 0, 0], {"side": [0, 0, 1]}))
	second_markers.insert(7, _seg(1, [105.0, 15.0, 97.5], [112.5, 15.0, 97.5],
		[0, 1, 0], [1, 0, 0]))
	var second_ground := base_ground.duplicate(true)
	second_ground.append({"x": 4, "y": 1, "z": 5, "w": 2, "h": 1, "d": 3})
	second_ground.append({"x": 4, "y": 2, "z": 5, "w": 2, "h": 1, "d": 3})
	var second := {
		"id": "0.1", "name": "第2关",
		"desc": "在第1关基础上添加倾斜路径：两端吸附正方体棱边，沿高台外侧爬升与下降，连接低处与高台平面路径。",
		"ground": second_ground,
		"player_spawn": spawn_pos,
		"path": [],
		"waves": [],
		"markers": second_markers
	}

	# 第3关：在第1关基础上，把末段改为「地面 → 爬墙立面 → 天花板顶面 → 下墙 → 终点」。
	# 爬墙贴墙体 +Z 外立面（z=75 外侧），天花板路径在实心方块顶面之上，全部贴外表面绕行。
	var third_markers := _base_markers()
	third_markers[0]["round_group"] = "century_bulwark"
	third_markers[4] = _seg(1, [127.5, 15.0, 82.5], [127.5, 15.0, 75.0],
		[0, 1, 0], [0, 0, -1])
	third_markers.insert(5, _seg(1, [127.5, 15.0, 75.0], [127.5, 60.0, 75.0],
		[0, 0, 1], [0, 1, 0]))
	third_markers.insert(6, _seg(1, [127.5, 60.0, 75.0], [127.5, 60.0, 15.0],
		[0, 1, 0], [0, 0, -1]))
	third_markers.insert(7, _seg(1, [127.5, 60.0, 15.0], [127.5, 15.0, 15.0],
		[0, 0, -1], [0, -1, 0]))
	third_markers.insert(8, _seg(1, [127.5, 15.0, 15.0], [127.5, 15.0, 7.5],
		[0, 1, 0], [0, 0, -1]))
	var third_ground := base_ground.duplicate(true)
	third_ground.append({"x": 7, "y": 1, "z": 4, "w": 3, "h": 2, "d": 1})
	third_ground.append({"x": 7, "y": 3, "z": 1, "w": 3, "h": 1, "d": 4})
	var third := {
		"id": "0.2", "name": "第3关",
		"desc": "在第1关基础上添加爬墙立面路径与天花板路径，全部贴实心方块外表面绕行，不穿墙。",
		"ground": third_ground,
		"player_spawn": spawn_pos,
		"path": [],
		"waves": [],
		"markers": third_markers
	}
	return {"0.0": first, "0.1": second, "0.2": third}


static func _path_polylines(cfg: Dictionary) -> Array:
	## 主路径（含终点 1×3 延伸）+ 旧出生格汇入线 + 编辑器放置的方向物件覆盖线段。
	var polylines: Array = []
	# 终点延伸只用于裁剪和平台排除，不能追加到关卡的真实路径上。
	var pts: Array = cfg.get("path", []).duplicate()
	if pts.size() >= 2:
		var a: Vector3 = pts[pts.size() - 2]
		var b: Vector3 = pts[pts.size() - 1]
		var delta := b - a
		if delta.length_squared() > 0.000001:
			pts.append(b + delta.normalized() * (GOAL_LENGTH_U * U))
		polylines.append(pts)
		for cell in spawn_cells(cfg):
			var line: Array[Vector3] = [spawn_cell_edge_center(cell, cfg)]
			for pt in cfg["path"]:
				if line[line.size() - 1].distance_to(pt) > 0.001:
					line.append(pt)
			polylines.append(line)
	for seg in marker_segments(cfg):
		polylines.append(seg)
	return polylines


static func _cell_exit_distance(dir: Vector3) -> float:
	## 从格子表面中心沿 dir 走到所在格边界的距离，用于覆盖完整起终点格。
	var dist := INF
	for axis in 3:
		var c := absf(dir[axis])
		if c > 0.000001:
			dist = minf(dist, 0.5 * U / c)
	return dist if dist < INF else 0.5 * U


static func marker_segments(cfg: Dictionary) -> Array:
	## 方向物件在各自平面上的覆盖线段，用于地面裁剪与路径平台排除。
	var out: Array = []
	for entry in cfg.get("markers", []):
		if not (entry is Dictionary):
			continue
		var v := _arr3i(entry.get("voxel", []))
		var n := _arr3i(entry.get("normal", []))
		var s_raw: Variant = entry.get("start")
		var e_raw: Variant = entry.get("end")
		var kind := int(entry.get("kind", 0))
		if AirRoute.is_air(kind):
			continue  # 航线不占用地面平台，也不参与地面路径的五格裁剪。
		if (kind == 1 or kind == 4) and s_raw is Array and e_raw is Array \
				and s_raw.size() >= 3 and e_raw.size() >= 3:
			# 平面路径（两端覆盖完整格子）/ 倾斜路径：输出中心线与两条带宽边用于裁剪和平台排除。
			var a := Vector3(float(s_raw[0]), float(s_raw[1]), float(s_raw[2]))
			var b := Vector3(float(e_raw[0]), float(e_raw[1]), float(e_raw[2]))
			if a.distance_to(b) > 0.01:
				var nv := Vector3(n)
				var f := (b - a).normalized()
				if kind == 1 and not entry.has("side"):
					a -= f * _cell_exit_distance(-f)
					b += f * _cell_exit_distance(f)
				var side := Vector3.ZERO
				var side_raw: Variant = entry.get("side")
				if side_raw is Array and (side_raw as Array).size() >= 3:
					side = Vector3(float(side_raw[0]), float(side_raw[1]), float(side_raw[2]))
				if side.length_squared() < 0.01:
					side = nv.cross(f)
					if side.length_squared() < 0.0001:
						var ref := Vector3.UP if absf(nv.y) < 0.9 else Vector3.FORWARD
						side = ref.cross(f)
				if side.length_squared() > 0.0001:
					var lift := nv * (SURFACE_OFFSET + 0.06)
					a += lift
					b += lift
					side = side.normalized()
					out.append([a, b])
					out.append([a - side * (1.5 * U), b - side * (1.5 * U)])
					out.append([a + side * (1.5 * U), b + side * (1.5 * U)])
			continue
		var d := _arr3i(entry.get("dir", []))
		if _axis_sum(n) != 1 or _axis_sum(d) != 1 or _dot3i(n, d) != 0:
			continue
		var f := Vector3(d)
		var s := Vector3(n).cross(f)
		var center := (Vector3(v) + Vector3.ONE * 0.5 + Vector3(n) * 0.5) * U \
			+ Vector3(n) * (SURFACE_OFFSET + 0.06)
		if int(entry.get("kind", 0)) == 2:
			out.append([center - s * U, center + s * U])
			out.append([center - f * U, center + f * U])
		else:
			out.append([center - s * (1.5 * U), center + s * (1.5 * U)])
	return out


static func _arr3i(value) -> Vector3i:
	if value is Array and value.size() >= 3:
		return Vector3i(int(value[0]), int(value[1]), int(value[2]))
	return Vector3i.ZERO


static func _axis_sum(v: Vector3i) -> int:
	return absi(v.x) + absi(v.y) + absi(v.z)


static func _dot3i(a: Vector3i, b: Vector3i) -> int:
	return a.x * b.x + a.y * b.y + a.z * b.z


static func ground_voxels(cfg: Dictionary, max_distance: float = -1.0) -> Array[Vector3i]:
	## 全部地面块（去重后按 max_distance 裁剪；max_distance < 0 时沿用 ground_distance_limit）。
	## 空路径或不设上限（INF）时保留全部；调用方需要固定口径时应显式传入上限。
	var voxels: Array[Vector3i] = []
	var seen := {}
	var limit := ground_distance_limit if max_distance < 0.0 else max_distance
	var segments := _path_segments_in_cells(cfg) if limit < INF else PackedVector3Array()
	for box in cfg["ground"]:
		var bx := int(box["x"]); var by := int(box["y"]); var bz := int(box["z"])
		for x in range(bx, bx + int(box["w"])):
			for y in range(by, by + int(box["h"])):
				for z in range(bz, bz + int(box["d"])):
					var voxel := Vector3i(x, y, z)
					if seen.has(voxel):
						continue
					if segments.is_empty() or _within_path_distance(
							Vector3(float(x) + 0.5, float(y) + 0.5, float(z) + 0.5), segments, limit):
						seen[voxel] = true
						voxels.append(voxel)
	return voxels


static func _path_segments_in_cells(cfg: Dictionary) -> PackedVector3Array:
	## 每次裁剪只构建一次折线。按起点、终点成对存储，避免连接不同折线。
	var segments := PackedVector3Array()
	for pts in _path_polylines(cfg):
		for i in range(pts.size() - 1):
			segments.append(pts[i] / U)
			segments.append(pts[i + 1] / U)
	return segments


static func _within_path_distance(p: Vector3, segments: PackedVector3Array, limit: float) -> bool:
	## 任一线段在裁剪距离内即可保留，无需遍历剩余线段求最小值。
	for i in range(0, segments.size(), 2):
		if _distance_to_segment_3d(p, segments[i], segments[i + 1]) <= limit:
			return true
	return false


static func ground_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 单层基底地面（y=-1）的格坐标；与 ground_voxels 保持一致。
	var cells: Array[Vector2i] = []
	var seen := {}
	for voxel in ground_voxels(cfg):
		if voxel.y != -1:
			continue
		var cell := Vector2i(voxel.x, voxel.z)
		if not seen.has(cell):
			seen[cell] = true
			cells.append(cell)
	return cells


static func _distance_to_segment_3d(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _distance_to_segment_2d(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func horizontal_surface_planes(cfg: Dictionary) -> Array[float]:
	## 顶面外露的地面块高度（世界坐标 y）；路径水平段贴这些平面展开。
	var occupied := {}
	for voxel in ground_voxels(cfg):
		occupied[voxel] = true
	var planes: Array[float] = [0.0]
	for voxel in occupied.keys():
		if not occupied.has(voxel + Vector3i(0, 1, 0)):
			var y := float(voxel.y + 1) * U
			if not planes.has(y):
				planes.append(y)
	return planes


static func path_covered_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 敌人路径带在地面水平外表面上覆盖的格；这些格一律不能作为平台。
	var half := PATH_WIDTH_U * 0.5
	var horiz_planes := horizontal_surface_planes(cfg)
	var covered: Array[Vector2i] = []
	var seen := {}
	for pts in _path_polylines(cfg):
		for i in range(pts.size() - 1):
			var a: Vector3 = pts[i]
			var b: Vector3 = pts[i + 1]
			if absf(a.y - b.y) > 0.01:
				continue
			var on_top := false
			for y in horiz_planes:
				if absf(a.y - (y + SURFACE_OFFSET)) <= SURFACE_OFFSET + 0.01:
					on_top = true
					break
			if not on_top:
				continue
			var a2 := Vector2(a.x / U, a.z / U)
			var b2 := Vector2(b.x / U, b.z / U)
			var min_x := int(floor(minf(a2.x, b2.x) - half)) - 1
			var max_x := int(ceil(maxf(a2.x, b2.x) + half)) + 1
			var min_z := int(floor(minf(a2.y, b2.y) - half)) - 1
			var max_z := int(ceil(maxf(a2.y, b2.y) + half)) + 1
			for x in range(min_x, max_x + 1):
				for z in range(min_z, max_z + 1):
					var c := Vector2i(x, z)
					if seen.has(c):
						continue
					var d := _distance_to_segment_2d(Vector2(float(x) + 0.5, float(z) + 0.5), a2, b2)
					if d <= half + 0.001:
						seen[c] = true
						covered.append(c)
	return covered


static func ground_surface_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 所有默认可建造的水平表面格（地面顶面），敌人路径覆盖的格不作为平台。
	var blocked := path_covered_cells(cfg)
	var cells: Array[Vector2i] = []
	for cell in ground_cells(cfg):
		if not blocked.has(cell):
			cells.append(cell)
	return cells


static func merge_boxes(boxes: Array[AABB]) -> Array[AABB]:
	## 仅沿完整面贴合的 AABB 才合并，既减少遮挡盒数量，又不产生跨越空区域的包围盒。
	var merged: Array[AABB] = []
	var epsilon := 0.01
	for box in boxes:
		var current := box
		var changed := true
		while changed:
			changed = false
			for i in range(merged.size() - 1, -1, -1):
				var union := _merge_if_face_adjacent(current, merged[i], epsilon)
				if union.size.x > 0.0 and union.size.y > 0.0 and union.size.z > 0.0:
					current = union
					merged.remove_at(i)
					changed = true
					break
		merged.append(current)
	return merged


static func _merge_if_face_adjacent(a: AABB, b: AABB, eps: float) -> AABB:
	for axis in 3:
		var aligned := true
		for k in 3:
			if k == axis:
				continue
			if absf(a.position[k] - b.position[k]) > eps or absf(a.size[k] - b.size[k]) > eps:
				aligned = false
				break
		if not aligned:
			continue
		if absf(a.end[axis] - b.position[axis]) <= eps or absf(b.end[axis] - a.position[axis]) <= eps:
			var pos := Vector3(a.position.x, a.position.y, a.position.z)
			var end := Vector3(a.end.x, a.end.y, a.end.z)
			pos[axis] = minf(a.position[axis], b.position[axis])
			end[axis] = maxf(a.end[axis], b.end[axis])
			return AABB(pos, end - pos)
	return AABB()


static func terrain_boxes(cfg: Dictionary) -> Array[AABB]:
	## 世界坐标下的地面包围盒（按距路径 5 格裁剪后的地面块合并）。
	var boxes: Array[AABB] = []
	for voxel in ground_voxels(cfg):
		boxes.append(_grid_box(voxel.x, voxel.y, voxel.z, 1, 1, 1))
	return merge_boxes(boxes)


static func _grid_box(x: int, y: int, z: int, w: int, h: int, d: int) -> AABB:
	return AABB(
		Vector3(float(x) * U, float(y) * U, float(z) * U),
		Vector3(float(w) * U, float(h) * U, float(d) * U)
	)


static func terrain_bounds(cfg: Dictionary) -> AABB:
	## 地图区域整体包围盒。
	var boxes := terrain_boxes(cfg)
	if boxes.is_empty():
		return AABB(Vector3(-U, -U, -U), Vector3(2.0 * U, 2.0 * U, 2.0 * U))
	var bounds: AABB = boxes[0]
	for i in range(1, boxes.size()):
		bounds = bounds.merge(boxes[i])
	return bounds


static func barrier_bounds(cfg: Dictionary) -> AABB:
	## 玩家可移动的立方体屏障：地图区域包围盒 6 个方向各外扩 BARRIER_MARGIN_U 格。
	var bounds := terrain_bounds(cfg)
	for point in AirRoute.resolve(cfg.get("markers", [])).get("points", []):
		bounds = bounds.expand(point)
	return bounds.grow(BARRIER_MARGIN_U * U)


static func distance_to_terrain(point: Vector3, cfg: Dictionary) -> float:
	## 点到最近地面块的世界距离。
	var nearest := INF
	for box in terrain_boxes(cfg):
		nearest = minf(nearest, _distance_to_box(point, box))
	return nearest


static func _distance_to_box(point: Vector3, box: AABB) -> float:
	var nearest := Vector3(
		clampf(point.x, box.position.x, box.end.x),
		clampf(point.y, box.position.y, box.end.y),
		clampf(point.z, box.position.z, box.end.z)
	)
	return point.distance_to(nearest)


static func spawn_area(cfg: Dictionary) -> Dictionary:
	## 出生点格坐标矩形：3×3 完整格的外接矩形（与路径同宽）。
	var cells := spawn_area_cells(cfg)
	var min_x := cells[0].x
	var max_x := min_x
	var min_z := cells[0].y
	var max_z := min_z
	for cell in cells:
		min_x = mini(min_x, cell.x)
		max_x = maxi(max_x, cell.x)
		min_z = mini(min_z, cell.y)
		max_z = maxi(max_z, cell.y)
	return {
		"x": min_x, "z": min_z,
		"w": max_x - min_x + 1, "d": max_z - min_z + 1
	}


static func spawn_area_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 出生点 3×3 完整格（3U×3U）：宽 3U 与路径同宽，沿首段方向的反方向接在路径起点外侧。
	var path: Array = cfg.get("path", [])
	if path.size() < 2:
		return []
	var start: Vector3 = path[0]
	var nxt: Vector3 = path[1]
	var dx := nxt.x - start.x
	var dz := nxt.z - start.z
	var along_x := absf(dx) >= absf(dz)
	var sign := 1
	if along_x:
		sign = 1 if dx > 0.0 else -1
	else:
		sign = 1 if dz > 0.0 else -1
	var edge_along := int(roundf((start.x if along_x else start.z) / U))
	var transverse_center := int(floorf((start.z if along_x else start.x) / U))
	var transverse := Vector2i(0, 1) if along_x else Vector2i(1, 0)
	var half := SPAWN_ARROW_COUNT / 2
	var cells: Array[Vector2i] = []
	for row in range(SPAWN_AREA_SIZE):
		var back := row + 1
		var along := edge_along - sign * back
		var base := Vector2i(along, transverse_center) if along_x \
			else Vector2i(transverse_center, along)
		for col in range(-half, SPAWN_ARROW_COUNT - half):
			cells.append(base + transverse * col)
	return cells


static func spawn_arrow_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 三个红色箭头所在格：3×3 出生区最外侧一行（背向路径的一行），指向路径方向。
	var cells := spawn_area_cells(cfg)
	var out: Array[Vector2i] = []
	if cells.size() < SPAWN_ARROW_COUNT:
		return out
	for i in range(cells.size() - SPAWN_ARROW_COUNT, cells.size()):
		out.append(cells[i])
	return out


static func spawn_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 敌人从三个箭头所在格出生（默认中间格）。
	return spawn_arrow_cells(cfg)


static func spawn_cell_center(cell: Vector2i) -> Vector3:
	## 出怪点单格中心（贴近地面表面）。
	return Vector3((float(cell.x) + 0.5) * U, SURFACE_OFFSET, (float(cell.y) + 0.5) * U)


static func spawn_cell_edge_center(cell: Vector2i, cfg: Dictionary) -> Vector3:
	## 出生格外边缘中点（3×3 出生区最外侧边缘格线上），敌人由此沿箭头方向直行进入路径。
	var path: Array = cfg.get("path", [])
	if path.size() < 2:
		return Vector3.ZERO
	var start: Vector3 = path[0]
	var nxt: Vector3 = path[1]
	var dx := nxt.x - start.x
	var dz := nxt.z - start.z
	var along_x := absf(dx) >= absf(dz)
	var sign := 1.0
	if along_x:
		sign = 1.0 if dx > 0.0 else -1.0
	else:
		sign = 1.0 if dz > 0.0 else -1.0
	var center := spawn_cell_center(cell)
	if along_x:
		return Vector3(center.x - sign * 0.5 * U, start.y, center.z)
	return Vector3(center.x, start.y, center.z - sign * 0.5 * U)


static func is_integer_grid_point(point: Vector3) -> bool:
	## 路径生成点/终点须落在整数格上：各轴坐标为格线（U 的整数倍）或格中心（(n+0.5)U）；
	## 贴面偏移 SURFACE_OFFSET 不计入格坐标，因此允许该大小的误差。
	return _is_integer_grid_axis(point.x) and _is_integer_grid_axis(point.y) and _is_integer_grid_axis(point.z)


static func _is_integer_grid_axis(value: float) -> bool:
	var cells := value / U
	var line := roundf(cells) * U
	var center := (floorf(cells) + 0.5) * U
	return absf(value - line) <= SURFACE_OFFSET + 0.001 or absf(value - center) <= SURFACE_OFFSET + 0.001


static func get_level(level_id: String) -> Dictionary:
	var levels := build_levels()
	return levels.get(level_id, levels["0.0"])


static var _level_ids_cache: Array = []


static func level_ids() -> Array:
	if _level_ids_cache.is_empty():
		_level_ids_cache = build_levels().keys()
	return _level_ids_cache
