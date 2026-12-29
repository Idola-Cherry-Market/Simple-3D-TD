extends Node3D
## 出生点 / 终点通用模块：按路径起止端的走向与所在表面法线生成 3×3 出生区（黄面 + 3 箭头）
## 或 1×3 终点区（蓝面），并返回对应的路径段信息供关卡做平台排除与地面裁剪。
## 每关场景直接实例化本模块（SpawnPoint / GoalPoint），由 level.gd 调用 setup()。

const LevelData := preload("res://scripts/level_data.gd")
const U := LevelData.U
const PATH_WIDTH_U := LevelData.PATH_WIDTH_U

@export_enum("Spawn", "Goal") var endpoint_kind: int = 0  ## 0=出生点 3×3，1=终点 1×3

var segment: Dictionary = {}  # {"a","b","normal","half_width","forward","kind"}


func setup(cfg: Dictionary, surface_normal: Vector3) -> Dictionary:
	## 按路径端点与表面法线构建模块，返回路径段（同时也视为路径，参与平台排除）。
	_clear_visuals()
	var pts: Array = cfg["path"]
	var half := PATH_WIDTH_U * 0.5 * U
	var last := pts.size() - 1
	if endpoint_kind == 0:
		var start: Vector3 = pts[0]
		var nxt: Vector3 = pts[1]
		var forward := _surface_forward(nxt - start, surface_normal, Vector3.FORWARD)
		var a := start - forward * (LevelData.SPAWN_AREA_SIZE * U)
		segment = {
			"a": a, "b": start, "normal": surface_normal, "half_width": half,
			"forward": forward, "kind": "spawn"
		}
		_build_spawn_visual(a, start, surface_normal, forward, half, arrow_cells(cfg))
	else:
		var a: Vector3 = pts[last - 1]
		var b: Vector3 = pts[last]
		var forward := _surface_forward(b - a, surface_normal, Vector3.RIGHT)
		var end := b + forward * (LevelData.GOAL_LENGTH_U * U)
		segment = {
			"a": b, "b": end, "normal": surface_normal, "half_width": half,
			"forward": forward, "kind": "goal"
		}
		_build_goal_visual(b, end, surface_normal, forward, half)
	return segment


func area_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 出生点 3×3 所在格（供关卡补黄色轮廓）；终点在立面上时无需水平格轮廓。
	if endpoint_kind == 0:
		return LevelData.spawn_area_cells(cfg)
	return []


func arrow_cells(cfg: Dictionary) -> Array[Vector2i]:
	## 出生点外侧一行 3 个箭头格。
	return LevelData.spawn_arrow_cells(cfg)


static func _surface_forward(delta: Vector3, normal: Vector3, fallback: Vector3) -> Vector3:
	var forward := delta - normal * delta.dot(normal)
	if forward.length_squared() < 0.000001:
		return fallback
	return forward.normalized()


func _clear_visuals() -> void:
	for child in get_children():
		child.queue_free()


func _build_spawn_visual(
	a: Vector3,
	b: Vector3,
	normal: Vector3,
	forward: Vector3,
	half: float,
	cells: Array[Vector2i]
) -> void:
	## 3×3 黄色底面（与路径同色，视为路径）+ 外侧一行 3 个红箭头指向路径方向。
	var right := normal.cross(forward).normalized()
	var lift := normal * 0.03
	var yellow := SurfaceTool.new()
	yellow.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_quad(
		yellow,
		a - right * half + lift,
		a + right * half + lift,
		b + right * half + lift,
		b - right * half + lift
	)
	_add_mesh("SpawnArrowCells", yellow.commit(), Color(1.0, 0.78, 0.15))

	var candidates: Array[Dictionary] = []
	for cell in cells:
		var ctr := LevelData.spawn_cell_center(cell)
		candidates.append({"center": ctr, "side": (ctr - a).dot(right)})
	candidates.sort_custom(func(x, y): return float(x["side"]) < float(y["side"]))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shaft_y := 0.09 * U
	var shaft_back := -0.35 * U
	var shaft_front := 0.05 * U
	var head_half := 0.24 * U
	var head_tip := 0.40 * U
	for item in candidates:
		var origin: Vector3 = item["center"] + normal * 0.08
		_add_quad(
			surface,
			origin + forward * shaft_back - right * shaft_y,
			origin + forward * shaft_front - right * shaft_y,
			origin + forward * shaft_front + right * shaft_y,
			origin + forward * shaft_back + right * shaft_y
		)
		surface.add_vertex(origin + forward * shaft_front - right * head_half)
		surface.add_vertex(origin + forward * head_tip)
		surface.add_vertex(origin + forward * shaft_front + right * head_half)
	_add_mesh("SpawnArrows", surface.commit(), Color(1.0, 0.15, 0.15))


func _build_goal_visual(
	a: Vector3,
	b: Vector3,
	normal: Vector3,
	forward: Vector3,
	half: float
) -> void:
	## 1×3 蓝色终点格（宽 3U、长 1U），顺路径走向接在终点外侧。
	var right := normal.cross(forward).normalized()
	var lift := normal * 0.03
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_quad(
		surface,
		a - right * half + lift,
		a + right * half + lift,
		b + right * half + lift,
		b - right * half + lift
	)
	_add_mesh("GoalCell", surface.commit(), Color(0.12, 0.42, 1.0))


func _add_mesh(node_name: String, mesh: ArrayMesh, color: Color) -> void:
	## 出生区/箭头/终点格按普通平面规则显示：正常深度测试与默认渲染顺序。
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 0.8
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


static func _add_quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	surface.add_vertex(a)
	surface.add_vertex(b)
	surface.add_vertex(c)
	surface.add_vertex(a)
	surface.add_vertex(c)
	surface.add_vertex(d)
