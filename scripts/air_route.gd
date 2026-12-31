extends RefCounted
## 空中航线在三维格中心连线，与贴面方向物件的邻接图、地形裁剪相互独立。

const GameData := preload("res://scripts/game_data.gd")
const U := GameData.U
const SPAWN := 5
const PATH := 6
const GOAL := 7
const LIMIT := 2048
const CLEARANCE := 0.35  ## 航线中心距实心地面的最小净空，单位为格。


static func is_air(kind: int) -> bool:
	return kind in [SPAWN, PATH, GOAL]


static func center(cell: Vector3i) -> Vector3:
	return (Vector3(cell) + Vector3.ONE * 0.5) * U


static func valid_cell(value: Variant) -> bool:
	if value is Vector3i:
		return absi(value.x) <= LIMIT and absi(value.y) <= LIMIT and absi(value.z) <= LIMIT
	if not (value is Array) or value.size() != 3:
		return false
	for component in value:
		if not (component is int or component is float) or not is_finite(component) \
				or absf(component) > LIMIT or component != floorf(component):
			return false
	return true


static func _cell(v: Variant) -> Vector3i:
	return v if v is Vector3i else Vector3i(int(v[0]), int(v[1]), int(v[2]))


static func valid_marker(entry: Dictionary) -> bool:
	if not valid_cell(entry.get("voxel")):
		return false
	if int(entry["kind"]) == PATH:
		return valid_cell(entry.get("end_voxel")) and _cell(entry["voxel"]) != _cell(entry["end_voxel"])
	return true


static func blocked(entry: Dictionary, ground: Array) -> bool:
	## 直接与体素盒相交测试，既可检测斜穿墙角，也不依赖线段长度或采样步长。
	var a := center(_cell(entry["voxel"])) / U
	var b := center(_cell(entry["end_voxel"])) / U if int(entry["kind"]) == PATH else a
	for box in ground:
		var solid := AABB(Vector3(box.x, box.y, box.z), Vector3(box.w, box.h, box.d)).grow(CLEARANCE)
		if solid.has_point(a) or solid.has_point(b) or (a != b and solid.intersects_segment(a, b) != null):
			return true
	return false


static func resolve(markers: Array, ground: Array = []) -> Dictionary:
	## 允许乱序搭建。完整航线必须由一个起点经过全部有向航段到达唯一终点。
	var spawn: Variant = null
	var goal: Variant = null
	var links := {}
	for entry in markers:
		if not (entry is Dictionary):
			continue
		var kind := int(entry.get("kind", -1))
		if not is_air(kind):
			continue
		if not valid_marker(entry):
			return {"error": "空中坐标须为有效整数格，航段两端不能重合"}
		if blocked(entry, ground):
			return {"error": "空中航线穿过地形，请移动航点或调整高度"}
		var v := _cell(entry["voxel"])
		match kind:
			SPAWN:
				if spawn != null:
					return {"error": "每张地图只需一个空中出怪口"}
				spawn = v
			GOAL:
				if goal != null:
					return {"error": "每张地图只需一个空中终点"}
				goal = v
			PATH:
				if links.has(v):
					return {"error": "空中路径不能分叉，检查起点 %s" % v}
				links[v] = _cell(entry["end_voxel"])
	if spawn == null and goal == null and links.is_empty():
		return {}
	if spawn == null or goal == null or links.is_empty() or spawn == goal:
		return {"error": "请用空中路径连接不同格的空中出怪口和空中终点"}
	var cursor: Vector3i = spawn
	var points: Array[Vector3] = [center(cursor)]
	while cursor != goal:
		if not links.has(cursor):
			return {"error": "空中路径中断或成环，请从 %s 继续连接至空中终点" % cursor}
		var next: Vector3i = links[cursor]
		links.erase(cursor)
		cursor = next
		points.append(center(cursor))
	if not links.is_empty():
		return {"error": "存在未接入的空中路径，请检查起终点和方向"}
	return {"points": points}
