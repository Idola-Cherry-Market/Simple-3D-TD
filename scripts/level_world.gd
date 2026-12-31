extends Node
## 关卡公共元素：环境/灯光、统一地面与平台、路径带与 Path3D、轮廓生成、镜头、射线拾取与视线遮挡。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const PlayerView := preload("res://scripts/player_view.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const AirRoute := preload("res://scripts/air_route.gd")
const VoxelOps := preload("res://scripts/voxel_ops.gd")

const U := GameData.U
const PATH_WIDTH_U := LevelData.PATH_WIDTH_U
const OUTLINE_GOLD := Color(1.0, 0.78, 0.2)
const OUTLINE_GREEN := Color(0.25, 0.95, 0.45)
const OUTLINE_YELLOW := Color(1.0, 0.86, 0.3)
const PREVIEW_GOLD_THICKNESS := GameData.OUTLINE_THICKNESS
const PREVIEW_GREEN_THICKNESS := GameData.OUTLINE_THICKNESS

var _host: Node
var _show_grid := true
var _path_segments: Array[Dictionary] = []
var _miter_zones: Array[Dictionary] = []
var _spawn_module: Node = null
var _goal_module: Node = null
var _ground_voxel_set: Dictionary = {}
var _horizontal_planes: Array[float] = []
var _vertical_planes: Array[Dictionary] = []
var _player_view: Node3D
var _camera: Camera3D
var _occluder_boxes: Array[AABB] = []
var _terrain_pick_boxes: Array[Dictionary] = []
var _platform_faces: Dictionary = {}
var _placed_outlines_root: Node3D
var _enemy_path: Path3D
var _air_path: Path3D
var _spawn_paths: Array[Path3D] = []
var _spawn_path_points: Array = []
var _spawn_cell_cursor := 0
var _goal_areas: Array[Dictionary] = []
var _include_player_view := true
var _built_nodes: Array[Node] = []


func setup(p_host: Node, p_show_grid: bool, include_player_view: bool = true) -> void:
	_host = p_host
	_show_grid = p_show_grid
	_include_player_view = include_player_view


func build(cfg: Dictionary) -> void:
	## 构建每关共用的环境、地形、平台、路径、相机与轮廓容器（挂到宿主 _host 下）。
	## 实际构建读取 _host._level_cfg，因此先同步为传入的 cfg。
	_host._level_cfg = cfg
	var existing: Dictionary = {}
	for child in _host.get_children():
		existing[child] = true
	_spawn_module = _host.get_node_or_null("SpawnPoint")
	_goal_module = _host.get_node_or_null("GoalPoint")
	_setup_environment()
	_setup_lights()
	_build_ground()
	_collect_path_segments()
	_build_platforms()
	_build_path()
	_build_markers()
	_placed_outlines_root = Node3D.new()
	_placed_outlines_root.name = "PlacedGreenOutlines"
	_host.add_child(_placed_outlines_root)
	_setup_camera()
	_built_nodes.clear()
	for child in _host.get_children():
		if not existing.has(child):
			_built_nodes.append(child)


func clear_build() -> void:
	## 释放上一次 build() 挂到宿主节点下的全部产物并复位内部缓存，便于编辑器原位重建。
	for node in _built_nodes:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_built_nodes.clear()
	_terrain_pick_boxes.clear()
	_occluder_boxes.clear()
	_platform_faces.clear()
	_path_segments.clear()
	_miter_zones.clear()
	_ground_voxel_set.clear()
	_horizontal_planes.clear()
	_vertical_planes.clear()
	_spawn_paths.clear()
	_spawn_path_points.clear()
	_goal_areas.clear()
	_enemy_path = null
	_air_path = null
	_placed_outlines_root = null
	_spawn_module = null
	_goal_module = null
	_player_view = null
	_camera = null

func _setup_environment() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.03, 0.04, 0.07)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.55, 0.62, 0.75)
	environment.ambient_light_energy = 0.28
	var world_environment := WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	_host.add_child(world_environment)


func _setup_lights() -> void:
	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.light_color = Color(1.0, 0.97, 0.9)
	light.light_energy = 0.75
	light.shadow_enabled = true
	light.basis = Basis.looking_at(Vector3(0.35, -1.0, 0.55).normalized(), Vector3.UP)
	_host.add_child(light)


func _build_ground() -> void:
	## 所有地面块统一：尺寸 1（不留缝隙）、同一颜色、高处与纵向地面均只保留一层。
	var positions: Array[Vector3] = []
	var voxels: Array[Vector3i] = []
	_ground_voxel_set.clear()
	for voxel in LevelData.ground_voxels(_host._level_cfg):
		positions.append((Vector3(voxel) + Vector3.ONE * 0.5) * U)
		voxels.append(voxel)
		_ground_voxel_set[voxel] = true
	_collect_terrain_planes()
	_create_cube_multimesh("Ground", positions, GameData.GROUND_COLOR, true, 0.55, voxels)


func _collect_terrain_planes() -> void:
	## 从统一地面块推导外露顶面与立面，供路径法线判定使用。
	_horizontal_planes = [0.0]
	_vertical_planes = []
	var horiz_seen := {}
	var vert_seen := {}
	var horiz_normals := [Vector3i(0, 0, -1), Vector3i(0, 0, 1),
		Vector3i(-1, 0, 0), Vector3i(1, 0, 0)]
	for voxel in _ground_voxel_set.keys():
		if not _ground_voxel_set.has(voxel + Vector3i(0, 1, 0)):
			var y := float(voxel.y + 1) * U
			if not horiz_seen.has(y):
				horiz_seen[y] = true
				_horizontal_planes.append(y)
		for n in horiz_normals:
			if _ground_voxel_set.has(voxel + n):
				continue
			var axis := "z" if n.z != 0 else "x"
			var pos := (float(voxel.z) if n.z < 0 else float(voxel.z + 1)) * U 				if axis == "z" else (float(voxel.x) if n.x < 0 else float(voxel.x + 1)) * U
			var key := "%s|%d|%d" % [axis, int(pos * 10.0), int(n.x + n.z)]
			if not vert_seen.has(key):
				vert_seen[key] = true
				_vertical_planes.append({"axis": axis, "pos": pos, "normal": Vector3(n)})


func _collect_path_segments() -> void:
	## 汇总主路径段 + 出生 3×3 区 + 终点 1×3 区：出生/终点顺路径走向接在两端，
	## 在地面上时同样视为路径（参与平台排除与地面格覆盖）。
	_path_segments.clear()
	var pts: Array = _host._level_cfg["path"]
	if pts.size() < 2:
		_build_miter_zones()
		return
	var half := PATH_WIDTH_U * 0.5 * U
	for i in range(pts.size() - 1):
		_path_segments.append({
			"a": pts[i], "b": pts[i + 1],
			"normal": _surface_normal_for_segment(pts[i], pts[i + 1]),
			"half_width": half, "kind": "path"
		})
	var last := pts.size() - 1
	if _spawn_module != null and _spawn_module.has_method("setup"):
		var spawn_seg: Dictionary = _spawn_module.setup(
			_host._level_cfg, _surface_normal_for_segment(pts[0], pts[1]))
		if not spawn_seg.is_empty():
			_path_segments.append(spawn_seg)
	if _goal_module != null and _goal_module.has_method("setup"):
		var goal_seg: Dictionary = _goal_module.setup(
			_host._level_cfg, _surface_normal_for_segment(pts[last - 1], pts[last]))
		if not goal_seg.is_empty():
			_path_segments.append(goal_seg)
	_build_miter_zones()


func _build_miter_zones() -> void:
	## 只在同表面、非平行的两段路径共享拐点处建立斜接区，
	## 避免用胶囊端帽把出生/终点外侧与主路径端部的相邻格误排除为平台。
	_miter_zones.clear()
	for i in range(_path_segments.size()):
		var sa: Dictionary = _path_segments[i]
		var na: Vector3 = sa["normal"]
		var aa: Vector3 = sa["a"]
		var ba: Vector3 = sa["b"]
		var da := ba - aa
		if da.length_squared() < 0.000001:
			continue
		da = da.normalized()
		for j in range(_path_segments.size()):
			if i == j:
				continue
			var sb: Dictionary = _path_segments[j]
			if sb["normal"] != na or ba.distance_to(sb["a"]) > 0.01:
				continue
			var db: Vector3 = sb["b"] - sb["a"]
			if db.length_squared() < 0.000001:
				continue
			db = db.normalized()
			if da.dot(db) > 0.99:
				continue  # 共线衔接（含出生/终点段）不是转角
			_miter_zones.append({
				"junction": ba, "d1": da, "d2": db,
				"normal": na, "half": float(sa["half_width"])
			})


func _create_cube_multimesh(
	node_name: String,
	positions: Array[Vector3],
	color: Color,
	register_occluder: bool,
	emission_energy: float = 0.0,
	voxels: Array[Vector3i] = []
) -> void:
	var box := BoxMesh.new()
	var visible_size := U  # 地面块大小为 1，相邻块紧密相接不留缝隙
	box.size = Vector3.ONE * visible_size
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = box
	multimesh.instance_count = positions.size()
	for i in positions.size():
		multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, positions[i]))
	if register_occluder and not positions.is_empty():
		# 地面经距路径 5 格裁剪后可能不连续，按相接方块合并为若干包围盒用于视线遮挡。
		var boxes: Array[AABB] = []
		for i in positions.size():
			var pick_box := AABB(positions[i] - Vector3.ONE * U * 0.5, Vector3.ONE * U)
			boxes.append(pick_box)
			if i < voxels.size():
				_terrain_pick_boxes.append({"box": pick_box, "voxel": voxels[i]})
		_occluder_boxes.append_array(LevelData.merge_boxes(boxes))
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.95
	if emission_energy > 0.0:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = emission_energy
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	instance.multimesh = multimesh
	instance.material_override = material
	_host.add_child(instance)
	_create_terrain_outlines(node_name, positions, visible_size)


func _create_terrain_outlines(node_name: String, positions: Array[Vector3], size: float) -> void:
	## 所有地面块同样处理：每个方块 12 条棱边，粗细与塔预览轮廓一致。
	var t := GameData.OUTLINE_THICKNESS
	var h := size * 0.5
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var bars: Array[Transform3D] = []
	for pos in positions:
		for sy in [-h, h]:
			for sz in [-h, h]:
				bars.append(Transform3D(Basis().scaled(Vector3(size + t, t, t)), pos + Vector3(0.0, sy, sz)))
		for sx in [-h, h]:
			for sz in [-h, h]:
				bars.append(Transform3D(Basis().scaled(Vector3(t, size + t, t)), pos + Vector3(sx, 0.0, sz)))
		for sx in [-h, h]:
			for sy in [-h, h]:
				bars.append(Transform3D(Basis().scaled(Vector3(t, t, size + t)), pos + Vector3(sx, sy, 0.0)))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = bar
	multimesh.instance_count = bars.size()
	for i in bars.size():
		multimesh.set_instance_transform(i, bars[i])
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.02, 0.03, 0.06)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var outlines := MultiMeshInstance3D.new()
	outlines.name = "%sOutlines" % node_name
	outlines.multimesh = multimesh
	outlines.material_override = mat
	outlines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(outlines)


func _build_platforms() -> void:
	## 地面所有外表面（顶/底/前/后/左/右）均为平台；敌人路径覆盖的面除外。
	var normals := [Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, -1),
		Vector3i(0, 0, 1), Vector3i(-1, 0, 0), Vector3i(1, 0, 0)]
	var cells_by_group: Dictionary = {}  # "normal|origin" -> Array[Vector2i]
	var group_info: Dictionary = {}  # "normal|origin" -> {"normal", "origin"}
	for voxel in _ground_voxel_set.keys():
		for normal in normals:
			if _ground_voxel_set.has(voxel + normal):
				continue  # 内部面不外露
			var origin := GameData.face_origin(voxel, normal)
			if not _register_platform_face(voxel, normal, origin):
				continue
			var tangents: Array[Vector3i] = GameData.face_tangents(normal)
			var local := Vector2i(_dot3i(voxel - origin, tangents[0]),
				_dot3i(voxel - origin, tangents[1]))
			var key := "%s|%s" % [str(normal), str(origin)]
			if not cells_by_group.has(key):
				var cells: Array[Vector2i] = []
				cells_by_group[key] = cells
				group_info[key] = {"normal": normal, "origin": origin}
			(cells_by_group[key] as Array[Vector2i]).append(local)
	# 出生 3×3 格也加黄色轮廓（与路径同色，本身不作为可建造平台）。
	var arrow_key := "%s|%s" % [str(Vector3i(0, 1, 0)), str(Vector3i(0, -1, 0))]
	if not cells_by_group.has(arrow_key):
		var cells: Array[Vector2i] = []
		cells_by_group[arrow_key] = cells
		group_info[arrow_key] = {"normal": Vector3i(0, 1, 0), "origin": Vector3i(0, -1, 0)}
	var spawn_cells: Array[Vector2i] = _spawn_module.area_cells(_host._level_cfg) \
		if _spawn_module != null and _spawn_module.has_method("area_cells") \
		else LevelData.spawn_area_cells(_host._level_cfg)
	for spawn_cell in spawn_cells:
		(cells_by_group[arrow_key] as Array[Vector2i]).append(spawn_cell)
	for key in cells_by_group.keys():
		var info: Dictionary = group_info[key]
		_add_yellow_outline(cells_by_group[key], 0.45, info["origin"], info["normal"],
			"PlatformYellowOutline_%s" % key)


func _add_yellow_outline(
	cells: Array[Vector2i],
	y: float,
	origin: Vector3i,
	normal: Vector3i,
	node_name: String
) -> void:
	if cells.is_empty():
		return
	var outline := _create_outline(cells, OUTLINE_YELLOW, y, GameData.OUTLINE_THICKNESS, origin, normal)
	outline.name = node_name
	outline.visible = _show_grid
	_host.add_child(outline)


func _register_platform_face(voxel: Vector3i, normal: Vector3i, origin: Vector3i) -> bool:
	if _is_face_covered_by_path(voxel, normal):
		return false
	_platform_faces[GameData.face_key(voxel, normal)] = {
		"voxel": voxel, "normal": normal, "origin": origin
	}
	return true


func _is_face_covered_by_path(voxel: Vector3i, normal: Vector3i) -> bool:
	## 主路径带与出生 3×3、终点 1×3 覆盖的地面外表面均不得作为平台；
	## 出生与终点在地面上时视为路径，其覆盖格同样排除平台。
	var center := GameData.face_center(voxel, normal)
	var nvec := Vector3(normal)
	for seg in _path_segments:
		if seg["normal"] != nvec:
			continue
		var a: Vector3 = seg["a"]
		var b: Vector3 = seg["b"]
		var half := float(seg["half_width"])
		var delta := b - a
		var length := delta.length()
		if length < 0.001:
			continue
		var dir := delta / length
		var side := nvec.cross(dir).normalized()
		var off := center - a
		var along := off.dot(dir)
		var across := off.dot(side)
		var ndist := absf(off.dot(nvec))
		if along >= -0.01 and along <= length + 0.01 \
				and absf(across) <= half + 0.01 and ndist <= 0.5:
			return true
	# 仅补同表面转弯的斜接三角缺口，不向路径端点外侧扩张。
	for zone in _miter_zones:
		if zone["normal"] != nvec:
			continue
		var rel: Vector3 = center - zone["junction"]
		if absf(rel.dot(nvec)) > 0.5:
			continue
		if rel.dot(zone["d1"]) < -0.01 or rel.dot(zone["d2"]) < -0.01:
			continue
		if rel.length() <= float(zone["half"]) + 0.01:
			return true
	return false


static func _distance_point_to_segment_3d(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _make_outline_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 0.8
	return material


static func _vec3_key(v: Vector3) -> String:
	return "%d,%d,%d" % [roundi(v.x * 10.0), roundi(v.y * 10.0), roundi(v.z * 10.0)]


static func _voxel_key(x: int, y: int, z: int) -> String:
	return "%d,%d,%d" % [x, y, z]


static func _normal_axis(n: Vector3i) -> int:
	if n.x != 0:
		return 0
	if n.y != 0:
		return 1
	return 2


static func _dot3i(a: Vector3i, b: Vector3i) -> int:
	return a.x * b.x + a.y * b.y + a.z * b.z


func _create_preview_outlines(
	cells: Array[Vector2i],
	anchor: Vector2i,
	height_cells: int,
	surface_origin: Vector3i = Vector3i(0, -1, 0),
	surface_normal: Vector3i = Vector3i(0, 1, 0)
) -> Node3D:
	## 整高塔预览：按体素外表面构建，仅保留最外层的面与折边，不绘制内部格线。
	## 锚点柱体不填充金色面，仅以绿色外轮廓标出。
	var root := Node3D.new()
	root.name = "PreviewOutline"
	var occupied := {}
	for cell in cells:
		for y in height_cells:
			occupied[_voxel_key(cell.x, y, cell.y)] = (cell == anchor)
	var face_defs := [
		[Vector3i(1, 0, 0), [Vector3i(1, 0, 0), Vector3i(1, 1, 0), Vector3i(1, 1, 1), Vector3i(1, 0, 1)]],
		[Vector3i(-1, 0, 0), [Vector3i(0, 0, 1), Vector3i(0, 1, 1), Vector3i(0, 1, 0), Vector3i(0, 0, 0)]],
		[Vector3i(0, 1, 0), [Vector3i(0, 1, 0), Vector3i(0, 1, 1), Vector3i(1, 1, 1), Vector3i(1, 1, 0)]],
		[Vector3i(0, -1, 0), [Vector3i(0, 0, 1), Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(1, 0, 1)]],
		[Vector3i(0, 0, 1), [Vector3i(1, 0, 1), Vector3i(1, 1, 1), Vector3i(0, 1, 1), Vector3i(0, 0, 1)]],
		[Vector3i(0, 0, -1), [Vector3i(0, 0, 0), Vector3i(0, 1, 0), Vector3i(1, 1, 0), Vector3i(1, 0, 0)]]
	]
	var edges: Dictionary = {}
	var fill_surface := SurfaceTool.new()
	fill_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for key in occupied.keys():
		var parts: PackedStringArray = key.split(",")
		var vx := int(parts[0])
		var vy := int(parts[1])
		var vz := int(parts[2])
		var is_anchor: bool = occupied[key]
		for def in face_defs:
			var n: Vector3i = def[0]
			if occupied.has(_voxel_key(vx + n.x, vy + n.y, vz + n.z)):
				continue
			var corners: Array = def[1]
			var pts: Array[Vector3] = []
			for c in corners:
				pts.append(Vector3(float(vx + c.x) * U, float(vy + c.y) * U, float(vz + c.z) * U))
			if not is_anchor:
				_add_quad(fill_surface, pts[0], pts[1], pts[2], pts[3])
			for i in 4:
				var a: Vector3 = pts[i]
				var b: Vector3 = pts[(i + 1) % 4]
				var ka := _vec3_key(a)
				var kb := _vec3_key(b)
				var ekey := (ka + "|" + kb) if ka < kb else (kb + "|" + ka)
				if not edges.has(ekey):
					edges[ekey] = {"a": a, "b": b, "normals": [], "anchor": false}
				edges[ekey]["normals"].append(n)
				if is_anchor:
					edges[ekey]["anchor"] = true
	var gold := Node3D.new()
	gold.name = "GoldCubeEdges"
	var green := Node3D.new()
	green.name = "GreenCubeEdges"
	var gold_mat := _make_outline_material(OUTLINE_GOLD)
	var green_mat := _make_outline_material(OUTLINE_GREEN)
	for ekey in edges.keys():
		var entry: Dictionary = edges[ekey]
		var normals: Array = entry["normals"]
		var first_axis := _normal_axis(normals[0])
		var is_crease := false
		for n in normals:
			if _normal_axis(n) != first_axis:
				is_crease = true
				break
		if not is_crease:
			continue
		var a: Vector3 = entry["a"]
		var b: Vector3 = entry["b"]
		var is_green: bool = entry["anchor"]
		var thickness := PREVIEW_GREEN_THICKNESS if is_green else PREVIEW_GOLD_THICKNESS
		var delta := (b - a).abs()
		var bar := BoxMesh.new()
		bar.size = Vector3(maxf(delta.x, thickness), maxf(delta.y, thickness), maxf(delta.z, thickness))
		var bar_node := MeshInstance3D.new()
		bar_node.mesh = bar
		bar_node.material_override = green_mat if is_green else gold_mat
		bar_node.position = (a + b) * 0.5
		bar_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		(green if is_green else gold).add_child(bar_node)
	root.add_child(gold)
	root.add_child(green)
	var volume := MeshInstance3D.new()
	volume.name = "PreviewVolume"
	volume.mesh = fill_surface.commit()
	var fill_mat := StandardMaterial3D.new()
	fill_mat.albedo_color = Color(1.0, 0.86, 0.3, 0.38)
	fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	volume.material_override = fill_mat
	volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(volume)
	root.transform = GameData.surface_transform(surface_origin, surface_normal)
	return root


func _create_outline(
	cells: Array[Vector2i],
	color: Color,
	y: float,
	thickness: float = GameData.OUTLINE_THICKNESS,
	surface_origin: Vector3i = Vector3i(0, -1, 0),
	surface_normal: Vector3i = Vector3i(0, 1, 0)
) -> Node3D:
	var root := Node3D.new()
	root.transform = GameData.surface_transform(surface_origin, surface_normal)
	var material := _make_outline_material(color)
	var edges: Dictionary = {}
	for cell in cells:
		var x0 := float(cell.x) * U
		var z0 := float(cell.y) * U
		var x1 := x0 + U
		var z1 := z0 + U
		_add_edge(edges, Vector2(x0, z0), Vector2(x1, z0))
		_add_edge(edges, Vector2(x1, z0), Vector2(x1, z1))
		_add_edge(edges, Vector2(x1, z1), Vector2(x0, z1))
		_add_edge(edges, Vector2(x0, z1), Vector2(x0, z0))
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var transforms: Array[Transform3D] = []
	for key in edges.keys():
		var pair: Array = edges[key]
		var a: Vector2 = pair[0]
		var b: Vector2 = pair[1]
		var delta := b - a
		# 边方向可能为负（如 z1→z0、x1→x0），必须取绝对值，否则 BoxMesh 尺寸为负导致该侧轮廓缺失/翻转。
		var size := Vector3(absf(delta.x) + thickness, thickness, absf(delta.y) + thickness)
		transforms.append(Transform3D(
			Basis().scaled(size), Vector3((a.x + b.x) * 0.5, y, (a.y + b.y) * 0.5)))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = bar
	multimesh.instance_count = transforms.size()
	for i in transforms.size():
		multimesh.set_instance_transform(i, transforms[i])
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(instance)
	return root


func _add_edge(edges: Dictionary, a: Vector2, b: Vector2) -> void:
	var pa := "%d,%d" % [int(a.x), int(a.y)]
	var pb := "%d,%d" % [int(b.x), int(b.y)]
	var key := (pa + "|" + pb) if pa < pb else (pb + "|" + pa)
	if not edges.has(key):
		edges[key] = [a, b]


func _build_path() -> void:
	# 飞行专线独立于地面折线。编辑器内允许暂时缺段，全部接通后才建立可行走路径。
	var flight := AirRoute.resolve(_host._level_cfg.get("markers", []), _host._level_cfg["ground"])
	if flight.has("points"):
		_air_path = Path3D.new()
		_air_path.name = "AirPath"
		_air_path.curve = _create_polyline_curve(flight["points"])
		_host.add_child(_air_path)
	## 若已放置出怪口与路径/拐点物件，则按物件方向推导敌人真实行动路径，
	## 不再使用 cfg["path"] 旧折线；未放置时保持内置关卡原逻辑。
	var marker_chain := PathMarkers.build_enemy_polyline(_host._level_cfg.get("markers", []))
	if marker_chain.size() >= 2:
		var solid_voxels := VoxelOps.voxels_from_boxes(_host._level_cfg.get("ground", []))
		marker_chain = PathMarkers.clip_polyline_outside_solids(marker_chain, solid_voxels)
		var marker_path := Path3D.new()
		marker_path.name = "EnemyPath"
		marker_path.curve = _create_polyline_curve(marker_chain)
		_host.add_child(marker_path)
		_enemy_path = marker_path
		_spawn_paths.clear()
		_spawn_path_points.clear()
		return
	var points: Array = _host._level_cfg["path"]
	if points.size() < 2:
		return
	# 中间控制点可自由连续取值，但生成点（首点）与终点（尾点）必须是整数格。
	for endpoint in [points[0], points[points.size() - 1]]:
		if not LevelData.is_integer_grid_point(endpoint):
			push_error("关卡 %s 的怪物路径生成点/终点必须位于整数格：%s" % [_host.level_id, str(endpoint)])
	var path := Path3D.new()
	path.name = "EnemyPath"
	path.curve = _create_polyline_curve(points)
	_host.add_child(path)
	_enemy_path = path

	# 出怪点为与路径同宽的一排三格（45×45）：从三个箭头格中心汇入主路径；重合点不重复添加。
	_spawn_paths.clear()
	_spawn_path_points.clear()
	var cells := LevelData.spawn_arrow_cells(_host._level_cfg)
	_spawn_cell_cursor = maxi(0, cells.size() / 2)
	for i in cells.size():
		var spawn_points: Array[Vector3] = [LevelData.spawn_cell_edge_center(cells[i], _host._level_cfg)]
		for pt in points:
			if spawn_points[spawn_points.size() - 1].distance_to(pt) > 0.001:
				spawn_points.append(pt)
		var spawn_path := Path3D.new()
		spawn_path.name = "SpawnPath%d" % i
		spawn_path.curve = _create_polyline_curve(spawn_points)
		_host.add_child(spawn_path)
		_spawn_paths.append(spawn_path)
		_spawn_path_points.append(spawn_points)

	var half_width := PATH_WIDTH_U * 0.5 * U
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 仅绘制主路径带；出生 3×3 与终点 1×3 由每关场景中的 SpawnPoint / GoalPoint 模块绘制。
	_add_path_ribbon(surface, points, half_width)
	surface.generate_normals()

	var instance := MeshInstance3D.new()
	instance.name = "PathPlane"
	instance.mesh = surface.commit()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.78, 0.15)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 路径面按普通平面规则显示：正常深度测试与默认渲染顺序，不做优先显示。
	instance.material_override = material
	_host.add_child(instance)


func _build_markers() -> void:
	## 渲染编辑器放置的出怪口 / 怪物路径 / 路径拐点 / 终点（任意方向平面），与预览外貌完全一致。
	var root := Node3D.new()
	root.name = "PathMarkers"
	_goal_areas = PathMarkers.goal_areas(_host._level_cfg)
	var markers: Array = _host._level_cfg.get("markers", [])
	var solid_voxels := VoxelOps.voxels_from_boxes(_host._level_cfg.get("ground", []))
	for entry in markers:
		var m := PathMarkers.from_cfg(entry)
		if PathMarkers.is_valid(m):
			root.add_child(PathMarkers.build_visual(m, solid_voxels))
	_host.add_child(root)


func _add_path_ribbon(
	surface: SurfaceTool,
	points: Array,
	half_width: float
) -> void:
	## 按所在地面表面法线展开 3U（45×45）宽路径带；同一表面转弯处斜接，
	## 顶面与立面路径衔接时不斜接、不处理过渡，两段各自按自身法线收口。
	var segments := points.size() - 1
	if segments < 1:
		return
	var start_offsets: Array[Vector3] = []
	var end_offsets: Array[Vector3] = []
	for i in segments:
		var side := _path_segment_side(points[i], points[i + 1]) * half_width
		start_offsets.append(side)
		end_offsets.append(side)
	for i in range(1, segments):
		var prev_normal := _surface_normal_for_segment(points[i - 1], points[i])
		var next_normal := _surface_normal_for_segment(points[i], points[i + 1])
		if prev_normal == next_normal:
			var miter := _path_vertex_offset(points, i, half_width)
			end_offsets[i - 1] = miter
			start_offsets[i] = miter
	for i in segments:
		_add_quad(
			surface,
			points[i] - start_offsets[i], points[i] + start_offsets[i],
			points[i + 1] + end_offsets[i], points[i + 1] - end_offsets[i]
		)


func _create_polyline_curve(points: Array) -> Curve3D:
	## 按折线加密采样生成 Curve3D：Curve3D 默认 Catmull-Rom，加密后敌人沿线贴紧路径带，
	## 在地面立面与转角处不会切角飞出 45×45 路径带。
	var curve := Curve3D.new()
	if points.is_empty():
		return curve
	var dense: Array[Vector3] = [points[0]]
	for i in range(points.size() - 1):
		var a: Vector3 = points[i]
		var b: Vector3 = points[i + 1]
		var length := a.distance_to(b)
		if length < 0.001:
			continue
		var steps := maxi(1, int(ceil(length / (2.0 * U))))
		var eps := minf(0.2 * U, length * 0.25)
		var fractions: Array[float] = [eps / length, 1.0 - eps / length]
		for s in range(1, steps):
			fractions.append(float(s) / float(steps))
		fractions.sort()
		for f in fractions:
			var p := a.lerp(b, f)
			if dense[dense.size() - 1].distance_to(p) > 0.5:
				dense.append(p)
		if dense[dense.size() - 1].distance_to(b) > 0.001:
			dense.append(b)
	for p in dense:
		curve.add_point(p)
	return curve


func _surface_normal_for_segment(a: Vector3, b: Vector3) -> Vector3:
	## 仅按统一地面块的外露顶面/立面判定法线，不处理不同表面之间的过渡衔接。
	var delta := b - a
	if delta.length_squared() < 0.000001:
		return Vector3.UP
	var near := LevelData.SURFACE_OFFSET + 0.01
	# 竖直攀升段贴地面立面
	if absf(delta.y) > 0.01 and absf(delta.x) + absf(delta.z) < 0.01:
		return Vector3(0.0, 0.0, -1.0)
	var dir := delta.normalized()
	# 贴立面的水平段：两端同在某一外露立面上，且该立面与段方向平行
	for plane in _vertical_planes:
		var pl_normal: Vector3 = plane["normal"]
		if absf(pl_normal.dot(dir)) > 0.01:
			continue
		var axis: String = plane["axis"]
		var pos: float = plane["pos"]
		# 路径与该外表面的贴合偏移必须沿该面自身法线方向，避免误匹配同位置反向面。
		var surface_pos := pos + pl_normal.dot(Vector3(1.0, 1.0, 1.0)) * LevelData.SURFACE_OFFSET
		if axis == "z" and absf(a.z - surface_pos) <= near and absf(b.z - surface_pos) <= near:
			return pl_normal
		if axis == "x" and absf(a.x - surface_pos) <= near and absf(b.x - surface_pos) <= near:
			return pl_normal
	for y in _horizontal_planes:
		if absf(a.y - (y + LevelData.SURFACE_OFFSET)) <= near 			and absf(b.y - (y + LevelData.SURFACE_OFFSET)) <= near:
			return Vector3.UP
	return Vector3.UP


func _path_segment_side(a: Vector3, b: Vector3) -> Vector3:
	var delta := b - a
	if delta.length_squared() < 0.000001:
		return Vector3.RIGHT
	var normal := _surface_normal_for_segment(a, b)
	var side := normal.cross(delta.normalized())
	if side.length_squared() < 0.000001:
		side = Vector3.RIGHT
	return side.normalized()


func _path_vertex_offset(points: Array, index: int, half_width: float) -> Vector3:
	var last := points.size() - 1
	if index == 0:
		return _path_segment_side(points[0], points[1]) * half_width
	if index == last:
		return _path_segment_side(points[last - 1], points[last]) * half_width
	var prev_side := _path_segment_side(points[index - 1], points[index])
	var next_side := _path_segment_side(points[index], points[index + 1])
	var denom := 1.0 + prev_side.dot(next_side)
	if denom < 0.001:
		return (prev_side + next_side).normalized() * half_width
	var miter := (prev_side + next_side) * (half_width / denom)
	var limit := half_width * 2.0
	if miter.length() > limit:
		miter = miter.normalized() * limit
	return miter


func _add_quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	surface.add_vertex(a)
	surface.add_vertex(b)
	surface.add_vertex(c)
	surface.add_vertex(a)
	surface.add_vertex(c)
	surface.add_vertex(d)


func _setup_camera() -> void:
	if not _include_player_view:
		_player_view = null
		_camera = null
		return
	## 第一人称飞行镜头：进入关卡时固定在关卡配置的 player_spawn（距任意地形至少 5 格），
	## 移动范围限制在地图区域 6 个方向各外扩 2 格的立方体屏障内；实体本身不旋转，关卡不动。
	var bounds := LevelData.terrain_bounds(_host._level_cfg)
	var target := bounds.get_center()
	var span := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	var barrier := LevelData.barrier_bounds(_host._level_cfg)
	var spawn: Vector3 = _host._level_cfg["player_spawn"]
	var view := PlayerView.new()
	view.name = "PlayerView"
	view.position = spawn
	view.move_speed = maxf(180.0, span * 0.45)
	_host.add_child(view)
	view.set_movement_bounds(barrier)
	view.set_look_at(target)
	_player_view = view
	_camera = view.get_camera()


func _screen_pos_of_surface_cell(
	cell: Vector2i,
	surface_origin: Vector3i,
	surface_normal: Vector3i
) -> Vector2:
	var tangents: Array[Vector3i] = GameData.face_tangents(surface_normal)
	var voxel := surface_origin + tangents[0] * cell.x + tangents[1] * cell.y
	var center := GameData.face_center(voxel, surface_normal)
	if _camera == null:
		return Vector2(center.x, center.y)
	return _camera.unproject_position(center)


func _view_placement_basis(
	around_cell: Vector2i,
	surface_normal: Vector3i = Vector3i(0, 1, 0),
	surface_origin: Vector3i = Vector3i(0, -1, 0)
) -> Array[Vector2i]:
	## 按当前相机在点击格附近的屏幕投影选取两条正交格轴，使锚点格成为占格区域的屏幕左上角。
	var origin := _screen_pos_of_surface_cell(around_cell, surface_origin, surface_normal)
	var dx := _screen_pos_of_surface_cell(around_cell + Vector2i(1, 0), surface_origin, surface_normal) - origin
	var dz := _screen_pos_of_surface_cell(around_cell + Vector2i(0, 1), surface_origin, surface_normal) - origin
	var axes := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var disp := {
		Vector2i(1, 0): dx, Vector2i(-1, 0): -dx,
		Vector2i(0, 1): dz, Vector2i(0, -1): -dz
	}
	var best: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1)]
	var best_score := -INF
	for u in axes:
		for v in axes:
			if u.x * v.x + u.y * v.y != 0:
				continue
			var su: Vector2 = disp[u]
			var sv: Vector2 = disp[v]
			var score := (su.x + su.y) + (sv.x + sv.y)
			if score > best_score:
				best_score = score
				best = [u, v]
	return best


static func _box_face_normal(box: AABB, hit: Vector3) -> Vector3i:
	var eps := 0.05
	if absf(hit.x - box.position.x) <= eps:
		return Vector3i(-1, 0, 0)
	if absf(hit.x - box.end.x) <= eps:
		return Vector3i(1, 0, 0)
	if absf(hit.y - box.position.y) <= eps:
		return Vector3i(0, -1, 0)
	if absf(hit.y - box.end.y) <= eps:
		return Vector3i(0, 1, 0)
	if absf(hit.z - box.position.z) <= eps:
		return Vector3i(0, 0, -1)
	if absf(hit.z - box.end.z) <= eps:
		return Vector3i(0, 0, 1)
	return Vector3i(0, 1, 0)


func raycast_terrain_face(origin: Vector3, direction: Vector3) -> Dictionary:
	return _raycast_terrain_face(origin, direction)


func _raycast_terrain_face(origin: Vector3, direction: Vector3) -> Dictionary:
	## 射线命中最近的地形方块外表面，返回体素格、法线与命中点。
	var best_dist := INF
	var result: Dictionary = {}
	for item in _terrain_pick_boxes:
		var box: AABB = item["box"]
		var hit_pos: Variant = box.intersects_ray(origin, direction)
		if hit_pos == null:
			continue
		var d := origin.distance_to(hit_pos)
		if d >= best_dist:
			continue
		best_dist = d
		result = {
			"voxel": item["voxel"],
			"normal": _box_face_normal(box, hit_pos),
			"hit": hit_pos
		}
	return result


func _raycast_platform_face(origin: Vector3, direction: Vector3) -> Dictionary:
	## 仅当命中的是平台面时返回其表面信息与局部格坐标。
	var terrain := _raycast_terrain_face(origin, direction)
	if terrain.is_empty():
		return {}
	var voxel: Vector3i = terrain["voxel"]
	var normal: Vector3i = terrain["normal"]
	var key := GameData.face_key(voxel, normal)
	if not _platform_faces.has(key):
		return {}
	var entry: Dictionary = _platform_faces[key]
	var surface_normal: Vector3i = entry["normal"]
	var surface_origin: Vector3i = entry["origin"]
	var tangents: Array[Vector3i] = GameData.face_tangents(surface_normal)
	var offset: Vector3i = voxel - surface_origin
	var local := Vector2i(_dot3i(offset, tangents[0]), _dot3i(offset, tangents[1]))
	return {
		"normal": surface_normal, "origin": surface_origin,
		"local": local, "hit": terrain["hit"]
	}


func _has_line_of_sight(from: Vector3, to: Vector3, ignore_terrain: bool = false) -> bool:
	if ignore_terrain:
		return true
	var ray_box := AABB(from.min(to), (to - from).abs() + Vector3.ONE)
	for box in _occluder_boxes:
		if not box.intersects(ray_box):
			continue
		if _segment_hits_aabb(from, to, box):
			return false
	return true


func _segment_hits_aabb(from: Vector3, to: Vector3, box: AABB) -> bool:
	var dir := to - from
	var t_min := 0.01
	var t_max := 0.99
	for axis in 3:
		var o := from[axis]
		var d := dir[axis]
		var b_min := box.position[axis]
		var b_max := box.end[axis]
		if absf(d) < 0.00001:
			if o < b_min or o > b_max:
				return false
		else:
			var t1 := (b_min - o) / d
			var t2 := (b_max - o) / d
			if t1 > t2:
				var tmp := t1
				t1 = t2
				t2 = tmp
			t_min = maxf(t_min, t1)
			t_max = minf(t_max, t2)
			if t_min > t_max:
				return false
	return true
