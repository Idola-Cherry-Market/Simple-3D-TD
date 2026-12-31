extends Node3D
## 敌人实体：沿三维路径中心线移动，中心点即目标判定点 T。
## 支持六色集合、形状类型、六类特性、护盾、治疗、分裂与模型自带轮廓/血条。

signal died(enemy: Node3D)
signal reached_end(enemy: Node3D)
signal split_requested(enemy_id: String, distance: float, path_node: Path3D)
signal heal_pulse(position: Vector3, radius: float, amount: float)

const GameData := preload("res://scripts/game_data.gd")
const EnemyShape := preload("res://scripts/enemy_shape.gd")
const HitVolume := preload("res://scripts/hit_volume.gd")

const SPLIT_SPACING_U := 0.3  ## 分裂小体之间的沿路间距（U）
const FACING_STRAIGHT_DOT := 0.9999  ## 直线段方向不变阈值（约 0.81°），曲线/转向段按帧更新

var enemy_id := "basic_white"
var display_name := "白色基础敌人"
var path_node: Path3D
var on_air_route := false
var goal_areas: Array[Dictionary] = []  ## 终点 3×1 面积；敌人中心进入即算进家
var speed := 1.2 * GameData.U
var base_speed := 1.2 * GameData.U
var max_health := 100.0
var health := 100.0
var last_damage_taken := 0.0  ## 最近一次受击的总伤害（含护盾吸收），供塔累计经验
var shield := 0.0
var max_shield := 0.0
var bounty := 15
var colors := {"white": true}
var traits: Array[String] = []
var shape_type := "circle"
var radius := 7.0
var cell_size := GameData.U

var heal_amount := 0.0
var heal_interval := 0.0
var heal_radius := 6.0
var split_id := ""
var split_count := 0

var _path_length := 0.0
var _distance := 0.0
var _finished := false
var _slow_factor := 0.0
var _slow_timer := 0.0
var _heal_timer := 0.0
var _bar_width := 14.0
var _health_bar_root: Node3D  ## 血条容器：朝向由关卡统一设置（面向玩家视角），位置固定在敌人上方
var _health_bar_external_basis := false  ## 关卡已接管血条朝向（所有敌人共用同一方向）
var _visual_root: Node3D  ## 敌人朝向根节点：局部 -Z 为前方，随路径切线转动
var _has_facing := false
var _last_forward := Vector3.ZERO  ## 已生效的前方（世界空间），用于直线段缓存判定


func setup(
	p_spec: Dictionary,
	p_path_node: Path3D,
	p_start_distance: float = 0.0
) -> void:
	enemy_id = str(p_spec["id"])
	display_name = str(p_spec["name"])
	path_node = p_path_node
	base_speed = float(p_spec["speed"]) * cell_size
	speed = base_speed
	max_health = float(p_spec["max_health"])
	health = max_health
	shield = float(p_spec.get("shield", 0.0))
	max_shield = shield
	bounty = int(p_spec.get("bounty", 0))
	colors = {}
	for c in p_spec.get("colors", ["white"]):
		colors[c] = true
	traits = GameData.enemy_traits(p_spec)
	shape_type = str(p_spec.get("shape_type", "circle"))
	radius = float(p_spec.get("radius", 7.0))
	heal_amount = float(p_spec.get("heal_amount", 0.0))
	heal_interval = float(p_spec.get("heal_interval", 0.0))
	heal_radius = float(p_spec.get("heal_radius", 6.0))
	split_id = str(p_spec.get("split_id", ""))
	split_count = int(p_spec.get("split_count", 0))
	_distance = maxf(0.0, p_start_distance)
	if heal_interval > 0.0:
		_heal_timer = heal_interval


func has_trait(trait_name: String) -> bool:
	return traits.has(trait_name)


func get_center() -> Vector3:
	return global_position


func get_collision_volume() -> Dictionary:
	## 敌人碰撞体：圆形为球，其余为自身形状多边形 + radius 拉伸的直棱柱（随朝向前方旋转）。
	return HitVolume.get_volume(self)


func get_explosion_damage_scale(explosion_center: Vector3, explosion_radius: float) -> float:
	## 爆炸覆盖率：完全覆盖 100%，部分覆盖 50%，不相交 0。
	return HitVolume.explosion_coverage(explosion_center, explosion_radius, self)


func get_progress() -> float:
	return _distance


func apply_slow(factor: float, duration: float) -> void:
	_slow_factor = clampf(maxf(_slow_factor, factor), 0.0, 0.75)
	_slow_timer = maxf(_slow_timer, duration)


func restore_health(amount: float) -> void:
	if _finished:
		return
	health = minf(max_health, health + amount)
	_refresh_health_bar()


func take_damage(base_damage: float, tower_colors: Dictionary, shape_bonus: Dictionary = {}) -> float:
	if _finished:
		return 0.0
	var multiplier := 0.0
	for c in tower_colors.keys():
		var weight := float(tower_colors[c])
		if c == "white" or not colors.has(c):
			multiplier += weight * 1.0
		else:
			multiplier += weight * 0.2
	var type_mult := 1.0 + float(shape_bonus.get(shape_type, 0.0))
	var final_damage := float(roundi(base_damage * multiplier * type_mult))
	if final_damage <= 0.0:
		last_damage_taken = 0.0
		return 0.0
	last_damage_taken = final_damage
	if has_trait("shield") and shield > 0.0:
		var absorbed := minf(shield, final_damage)
		shield -= absorbed
		final_damage -= absorbed
	if final_damage > 0.0:
		health -= final_damage
	_refresh_health_bar()
	if health <= 0.0:
		_die()
	return final_damage


func _die() -> void:
	if _finished:
		return
	_finished = true
	if has_trait("split"):
		for i in split_count:
			split_requested.emit(split_id, _distance + float(i) * SPLIT_SPACING_U * cell_size, path_node)
	died.emit(self)
	queue_free()


func _ready() -> void:
	_build_visual()
	_build_3d_health_bar()
	if path_node != null:
		_path_length = path_node.curve.get_baked_length()
		_update_position()
	_refresh_health_bar()


func _process(delta: float) -> void:
	_update_health_bar_facing()
	if path_node == null or _finished:
		return
	if _slow_timer > 0.0:
		_slow_timer -= delta
		if _slow_timer <= 0.0:
			_slow_factor = 0.0
	var frenzy := has_trait("frenzy") and health <= max_health * 0.5
	speed = base_speed * (1.0 - _slow_factor) * (1.8 if frenzy else 1.0)
	_distance += speed * delta
	_update_position()
	if _is_inside_goal(global_position):
		_finished = true
		reached_end.emit(self)
		queue_free()
		return
	if _distance >= _path_length:
		_finished = true
		reached_end.emit(self)
		queue_free()
		return
	if has_trait("heal"):
		_heal_timer -= delta
		if _heal_timer <= 0.0:
			_heal_timer = heal_interval
			heal_pulse.emit(global_position, heal_radius * cell_size, heal_amount)


func _is_inside_goal(center: Vector3) -> bool:
	## 敌人「中心」进入终点 3×1 面积即算进家（不要求走完路径末尾）。
	for area in goal_areas:
		var rel: Vector3 = center - area["center"]
		var depth_limit := (7.0 if has_trait("flying") else 0.5) * cell_size
		if absf(rel.dot(area["normal"])) > depth_limit:
			continue
		if absf(rel.dot(area["side"])) <= float(area["half_side"]) + 0.5 \
				and absf(rel.dot(area["forward"])) <= float(area["half_forward"]) + 0.5:
			return true
	return false


func _update_position() -> void:
	var point := path_node.curve.sample_baked(_distance)
	var world := path_node.to_global(point)
	if has_trait("flying") and not on_air_route:
		world += Vector3.UP * 6.0 * cell_size
	global_position = world
	_update_facing(point)


func _update_facing(point: Vector3) -> void:
	## 敌人模型的局部 -Z 为前方，始终对准当前路径移动方向（含爬墙立面段）。
	## 直线段方向不变：只在出生后与每次转向后计算朝向；曲线/转向段方向逐帧变化，逐帧更新。
	if _visual_root == null or path_node == null:
		return
	var length := path_node.curve.get_baked_length()
	var step := clampf(length * 0.005, 0.25, 2.0)
	var ahead := minf(_distance + step, length)
	var behind := maxf(_distance - step, 0.0)
	var delta_local: Vector3
	if ahead - _distance >= 0.01 and _distance - behind >= 0.01:
		delta_local = path_node.curve.sample_baked(ahead) - path_node.curve.sample_baked(behind)
	elif ahead - _distance >= 0.01:
		delta_local = path_node.curve.sample_baked(ahead) - point
	else:
		delta_local = point - path_node.curve.sample_baked(behind)
	if delta_local.length_squared() < 0.000001:
		return
	var forward := (path_node.global_transform.basis * delta_local).normalized()
	if _has_facing and forward.dot(_last_forward) >= FACING_STRAIGHT_DOT:
		return
	_has_facing = true
	_last_forward = forward
	_visual_root.basis = Basis().looking_at(forward, _up_reference(forward))


func _up_reference(forward: Vector3) -> Vector3:
	## 水平段保持模型竖直（+Y 向上）；近垂直爬墙段沿路径向后取水平切线的反向作为「上」，
	## 与 approaching 竖直段时的连续极限一致，避免 looking_at 退化或朝向突变。
	var up := Vector3.UP - forward * forward.dot(Vector3.UP)
	if up.length_squared() > 0.04:
		return up.normalized()
	var length := path_node.curve.get_baked_length()
	for step: float in [4.0, 8.0, 16.0, 32.0, 64.0]:
		var d := _distance - step
		if d < 0.0:
			d = minf(_distance + step, length)
		if d <= 0.0 or d >= length:
			continue
		var a := path_node.curve.sample_baked(maxf(0.0, d - 1.0))
		var b := path_node.curve.sample_baked(minf(length, d + 1.0))
		var horizontal := path_node.global_transform.basis * (b - a)
		horizontal.y = 0.0
		if horizontal.length_squared() > 0.0001:
			return -horizontal.normalized()
	return Vector3.BACK


func _build_visual() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = _display_color()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.roughness = 0.9
	if has_trait("stealth"):
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = 0.45

	var body_shape := shape_type
	if not GameData.SHAPE_INFO.has(body_shape):
		push_error("未知敌人形状类型：%s，已回退为圆形" % body_shape)
		body_shape = "circle"
	var mesh: Mesh
	if body_shape == "circle":
		var sphere := SphereMesh.new()
		sphere.radius = radius
		sphere.height = radius * 2.0
		mesh = sphere
	else:
		# 俯视截面与图鉴平面图案共用 EnemyShape.polygon，局部 -Z 为前方。
		mesh = _build_prism_mesh(EnemyShape.polygon(body_shape, radius), radius * 2.0)

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var instance := MeshInstance3D.new()
	instance.name = "EnemyBody"
	instance.mesh = mesh
	instance.material_override = material
	_visual_root.add_child(instance)
	# 黑色整体轮廓直接画在模型上：反面剔除外扩壳（inverted hull），无需向玩家投影。
	_visual_root.add_child(_build_silhouette(mesh, material.albedo_color.a))
	# 黑色棱角轮廓：沿网格锐利棱边绘制与塔预览同粗细（GameData.OUTLINE_THICKNESS）的黑色棱边条。
	_visual_root.add_child(_build_edge_outlines(mesh, material.albedo_color.a))

	if has_trait("shield"):
		var shield_mesh := SphereMesh.new()
		shield_mesh.radius = radius * 1.25
		shield_mesh.height = shield_mesh.radius * 2.0
		var shield_mat := StandardMaterial3D.new()
		shield_mat.albedo_color = Color(0.45, 0.78, 1.0, 0.25)
		shield_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		shield_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var shield_instance := MeshInstance3D.new()
		shield_instance.name = "ShieldShell"
		shield_instance.mesh = shield_mesh
		shield_instance.material_override = shield_mat
		add_child(shield_instance)


func _display_color() -> Color:
	var acc: Color = Color(0.0, 0.0, 0.0, 0.0)
	var count := 0
	for c in colors.keys():
		if c != "white" and GameData.COLOR_INFO.has(c):
			acc += GameData.COLOR_INFO[c]["rgb"]
			count += 1
	if count > 0:
		return acc / float(count)
	return Color.WHITE


static func _add_tri(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, normal: Vector3) -> void:
	## Godot 以顺时针绕序为正面；右手叉积与外法线同向时反序输出。
	var cross := (p1 - p0).cross(p2 - p0)
	st.set_normal(normal)
	if cross.dot(normal) > 0.0:
		st.add_vertex(p0)
		st.add_vertex(p2)
		st.add_vertex(p1)
	else:
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(p2)


static func _build_prism_mesh(pts: PackedVector2Array, height: float) -> ArrayMesh:
	## 按 2D 多边形拉伸出上下封口的直棱柱：2D (x, y) 对应 3D (x, z)，-y 即 -Z 前方。
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := height * 0.5
	var n := pts.size()
	var centroid := Vector2.ZERO
	for p in pts:
		centroid += p
	centroid /= float(n)
	var top_center := Vector3(centroid.x, h, centroid.y)
	var bottom_center := Vector3(centroid.x, -h, centroid.y)
	for i in n:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % n]
		var a_top := Vector3(a.x, h, a.y)
		var b_top := Vector3(b.x, h, b.y)
		var a_bot := Vector3(a.x, -h, a.y)
		var b_bot := Vector3(b.x, -h, b.y)
		_add_tri(st, top_center, a_top, b_top, Vector3.UP)
		_add_tri(st, bottom_center, b_bot, a_bot, Vector3.DOWN)
		var mid := (a + b) * 0.5
		var out := Vector3(b.y - a.y, 0.0, -(b.x - a.x))
		if out.dot(Vector3(mid.x - centroid.x, 0.0, mid.y - centroid.y)) < 0.0:
			out = -out
		out = out.normalized()
		_add_tri(st, a_top, b_top, b_bot, out)
		_add_tri(st, a_top, b_bot, a_bot, out)
	return st.commit()


func _build_silhouette(mesh: Mesh, alpha: float) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.0, 0.0, 0.0, alpha)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_FRONT
	if alpha < 0.99:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var node := MeshInstance3D.new()
	node.name = "EnemySilhouette"
	node.mesh = mesh
	node.material_override = mat
	node.scale = Vector3.ONE * 1.06
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


static func _vertex_key(v: Vector3) -> String:
	return "%d,%d,%d" % [roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0)]


static func _sharp_edges(mesh: Mesh, angle_threshold_deg: float = 25.0) -> Array:
	## 提取相邻面法线夹角超过阈值的棱角（以及开放边界边），剔除共面三角剖分对角线。
	var faces := mesh.get_faces()
	var tri_count := int(faces.size() / 3)
	var edge_faces: Dictionary = {}
	for ti in tri_count:
		var a: Vector3 = faces[ti * 3]
		var b: Vector3 = faces[ti * 3 + 1]
		var c: Vector3 = faces[ti * 3 + 2]
		var normal := (b - a).cross(c - a)
		if normal.length_squared() < 0.000001:
			continue
		normal = normal.normalized()
		var tri := [a, b, c]
		for ei in 3:
			var p: Vector3 = tri[ei]
			var q: Vector3 = tri[(ei + 1) % 3]
			var kp := _vertex_key(p)
			var kq := _vertex_key(q)
			var ek := (kp + "|" + kq) if kp < kq else (kq + "|" + kp)
			if not edge_faces.has(ek):
				edge_faces[ek] = []
			edge_faces[ek].append([p, q, normal])
	var edges := []
	for ek in edge_faces.keys():
		var entries: Array = edge_faces[ek]
		var keep := entries.size() == 1
		if entries.size() == 2:
			var cos_angle := clampf(entries[0][2].dot(entries[1][2]), -1.0, 1.0)
			keep = rad_to_deg(acos(cos_angle)) >= angle_threshold_deg
		if keep:
			edges.append([entries[0][0], entries[0][1]])
	return edges


func _build_edge_outlines(mesh: Mesh, alpha: float) -> Node3D:
	var root := Node3D.new()
	root.name = "EnemyEdgeOutline"
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.0, 0.0, 0.0, alpha)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if alpha < 0.99:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var thickness := GameData.OUTLINE_THICKNESS
	var edges := _sharp_edges(mesh)
	if edges.is_empty():
		# 光滑球体没有锐利棱角，用两条正交大圆黑线保证棱角轮廓完整。
		var segments := 24
		for i in segments:
			var a0 := float(i) * TAU / float(segments)
			var a1 := float(i + 1) * TAU / float(segments)
			edges.append([
				Vector3(cos(a0) * radius, 0.0, sin(a0) * radius),
				Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
			])
			edges.append([
				Vector3(cos(a0) * radius, sin(a0) * radius, 0.0),
				Vector3(cos(a1) * radius, sin(a1) * radius, 0.0)
			])
	for pair in edges:
		var a: Vector3 = pair[0]
		var b: Vector3 = pair[1]
		var delta := b - a
		var length := delta.length()
		if length < 0.001:
			continue
		var bar := BoxMesh.new()
		bar.size = Vector3(thickness, thickness, length + thickness)
		var bar_node := MeshInstance3D.new()
		bar_node.mesh = bar
		bar_node.material_override = material
		var up := Vector3.UP if absf(delta.normalized().dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		bar_node.transform = Transform3D(Basis().looking_at(delta, up), (a + b) * 0.5)
		bar_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(bar_node)
	return root


func _bar_material(color: Color, alpha: float = 1.0) -> StandardMaterial3D:
	## 血条材质：不自发光贴图、双面可见；朝向由 _update_health_bar_facing 每帧对齐相机控制，
	## 不使用 billboard 着色器（billboard 会忽略节点缩放，导致红色血量条无法按比例缩短）。
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if alpha < 0.99:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


func _make_bar(name: String, width: float, height: float, color: Color, y: float, z: float) -> MeshInstance3D:
	## PlaneMesh 默认平躺在 XZ 平面（法线 +Y），绕 X 轴转 +90° 后立起为 XY 平面、正面法线 +Z，
	## 才能把整块面积正对玩家，而不是只把窄边对准玩家。
	var plane := PlaneMesh.new()
	plane.size = Vector2(width, height)
	var node := MeshInstance3D.new()
	node.name = name
	node.mesh = plane
	node.material_override = _bar_material(color)
	node.rotation_degrees.x = 90.0
	node.position = Vector3(0.0, y, z)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


func get_health_bar_world_position() -> Vector3:
	## 血条容器中心的世界坐标（用于关卡计算统一朝向）。
	if _health_bar_root != null:
		return _health_bar_root.global_position
	return global_position


func set_health_bar_facing(basis: Basis) -> void:
	## 关卡每帧传入相机基，使所有血条与画面平行（+X 屏幕右、+Y 屏幕上、+Z 朝向玩家）。
	if _health_bar_root == null or not is_inside_tree():
		return
	_health_bar_external_basis = true
	_health_bar_root.global_transform = Transform3D(
		basis.orthonormalized(),
		_health_bar_root.global_position
	)


func _update_health_bar_facing() -> void:
	## 未被关卡接管时的回退：血条朝向对齐当前相机，位置保持在敌人上方不变。
	if _health_bar_external_basis:
		return
	if _health_bar_root == null or not is_inside_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	_health_bar_root.global_transform = Transform3D(
		camera.global_transform.basis.orthonormalized(),
		_health_bar_root.global_position
	)


func _build_3d_health_bar() -> void:
	## 血条挂在敌人根节点的 HealthBarRoot 上（不随敌人模型旋转），每帧与相机平面平行。
	## 黑底条位置固定，红色血量条左端固定、按血量比例从左向右缩短，掉血时血条整体不移动。
	_bar_width = maxf(radius * 2.0, 4.0)
	var bar_h := maxf(2.4, radius * 0.4)
	var y := radius + bar_h * 2.2
	_health_bar_root = Node3D.new()
	_health_bar_root.name = "HealthBarRoot"
	add_child(_health_bar_root)
	_health_bar_root.add_child(_make_bar("HpBarBg", _bar_width + 0.8, bar_h + 0.8, Color.BLACK, y, 0.0))
	_health_bar_root.add_child(_make_bar("HpBarFill", _bar_width, bar_h, Color(0.92, 0.30, 0.30), y, 0.2))
	if has_trait("shield") and max_shield > 0.0:
		var sy := y + bar_h * 1.6
		_health_bar_root.add_child(_make_bar("ShieldBarBg", _bar_width + 0.8, bar_h + 0.8, Color.BLACK, sy, 0.0))
		_health_bar_root.add_child(_make_bar("ShieldBarFill", _bar_width, bar_h, Color(0.36, 0.72, 1.0), sy, 0.2))
	_update_health_bar_facing()


func _refresh_health_bar() -> void:
	if _health_bar_root == null:
		return
	var hp_fill: MeshInstance3D = _health_bar_root.get_node_or_null("HpBarFill") as MeshInstance3D
	if hp_fill != null:
		var ratio := clampf(health / maxf(1.0, max_health), 0.0, 1.0)
		hp_fill.visible = ratio > 0.0
		hp_fill.scale.x = maxf(ratio, 0.0001)
		hp_fill.position.x = -_bar_width * 0.5 + _bar_width * ratio * 0.5
	var shield_fill: MeshInstance3D = _health_bar_root.get_node_or_null("ShieldBarFill") as MeshInstance3D
	var shield_bg: MeshInstance3D = _health_bar_root.get_node_or_null("ShieldBarBg") as MeshInstance3D
	if shield_fill != null and shield_bg != null:
		var visible := shield > 0.0
		shield_fill.visible = visible
		shield_bg.visible = visible
		var s_ratio := clampf(shield / maxf(1.0, max_shield), 0.0, 1.0)
		shield_fill.scale.x = maxf(s_ratio, 0.0001)
		shield_fill.position.x = -_bar_width * 0.5 + _bar_width * s_ratio * 0.5
	var shield_node: Node3D = get_node_or_null("ShieldShell")
	if shield_node != null:
		shield_node.visible = shield > 0.0
