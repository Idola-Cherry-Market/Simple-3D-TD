extends Node3D
## 弹道系统：追踪实体弹（30°/秒追踪）、瞬间弹道（发射即射线扫描命中）、
## 穿透弹道（直线贯穿多个敌人、逐次伤害衰减）、持续弹道（持续光束、按 tick 伤害，
## 目标死亡/超距/超时结束）。所有命中均按弹道/爆炸体积与敌人碰撞体积接触判定。

const GameData := preload("res://scripts/game_data.gd")
const HitVolume := preload("res://scripts/hit_volume.gd")

const MAX_TURN_RATE := deg_to_rad(30.0)
const PROJECTILE_RADIUS := 3.2  ## 实体弹自身体积半径（扫掠胶囊半径）
const BEAM_RADIUS := 2.0        ## 光束体积半径
const BEAM_TICK := 0.1          ## 持续弹道伤害结算间隔（秒）
const BEAM_TIME_EPS := 1e-9     ## 累计时间落在 tick 边界时的浮点误差（秒）
const INSTANT_TRACE_TIME := 0.12  ## 瞬间弹道射线残影时长
const PIERCE_ATTENUATION := 0.8  ## 穿透/扫描命中多个敌人时每次命中的伤害衰减系数
const CHAIN_RADIUS_U := 8.0  ## 连携搜索半径（U），乘以塔的 cell_size 换算为世界距离
const CHAIN_SPEED_MULTIPLIER := 1.5  ## 连携弹道相对原弹道的速度倍率

const TYPE_HOMING := 0    ## 追踪实体弹（现有）
const TYPE_INSTANT := 1   ## 瞬间弹道（发射即命中/命中扫描）
const TYPE_PIERCING := 2  ## 穿透弹道（直线贯穿、可衰减）
const TYPE_BEAM := 3      ## 持续弹道（持续光束、按 tick 伤害）
const TYPE_NAMES := ["追踪实体弹", "瞬间弹道", "穿透弹道", "持续弹道"]

var target: Node3D
var speed := 16.0 * GameData.U
var damage := 10.0
var tower_colors := {"white": 1.0}
var shape_bonus: Dictionary = {}
var behaviors: Dictionary = {}
var cell_size := GameData.U
var visual_color := Color(1.0, 0.92, 0.55)
var sound_player: Node = null
var source_tower: Node = null  ## 发射此弹道的塔，用于按实际伤害累计经验
var damage_reporter: Callable  ## 实际伤害回调（塔与英雄共用，用于局内任务伤害统计）
var projectile_type := TYPE_HOMING
var max_range := 12.0 * GameData.U
var beam_duration := 2.0
var pierce_attenuation := PIERCE_ATTENUATION

var _direction := Vector3.FORWARD
var _lifetime := 5.0
var _pierce_left := 0
var _chain_left := 0
var _hit_ids: Array[int] = []
var _enemies_provider: Callable
var _start_pos := Vector3.ZERO
var _prev_pos := Vector3.ZERO
var _pierce_distance := 0.0
var _hit_count := 0
var _beam_ticks := 0
var _beam_elapsed := 0.0
var _trace_elapsed := 0.0
var _finished := false
var _beam_visual: MeshInstance3D = null


func launch(from: Vector3, target_enemy: Node3D, enemies_provider: Callable = Callable()) -> void:
	global_position = from
	_start_pos = from
	_prev_pos = from
	target = target_enemy
	_enemies_provider = enemies_provider
	_pierce_left = int(behaviors.get("pierce", 0))
	_chain_left = int(behaviors.get("chain", 0))
	if target != null and is_instance_valid(target):
		_direction = (target.get_center() - from).normalized()
	if _direction.length_squared() < 0.000001:
		_direction = Vector3.FORWARD
	_face_direction()
	match projectile_type:
		TYPE_INSTANT:
			_fire_instant()
		TYPE_PIERCING:
			_build_bolt_visual()
		TYPE_BEAM:
			_build_beam_visual()
		_:
			_build_body_visual()


func _process(delta: float) -> void:
	if _finished:
		return
	match projectile_type:
		TYPE_INSTANT:
			_update_trace(delta)
		TYPE_BEAM:
			_update_beam(delta)
		TYPE_PIERCING:
			_update_piercing(delta)
		_:
			_update_homing(delta)


func _update_homing(delta: float) -> void:
	_lifetime -= delta
	if _lifetime <= 0.0:
		_finish()
		return
	if target == null or not is_instance_valid(target):
		_finish()
		return
	_prev_pos = global_position
	var to_target: Vector3 = target.get_center() - global_position
	if to_target.length_squared() <= 1e-8 and not _hit_ids.has(target.get_instance_id()):
		_resolve_hit(target, 1.0)
		return
	var desired: Vector3 = to_target.normalized()
	if desired == Vector3.ZERO:
		desired = _direction
	var angle := _direction.angle_to(desired)
	var max_turn := MAX_TURN_RATE * delta
	if angle > max_turn:
		var axis := _direction.cross(desired)
		if axis.length_squared() > 0.000001:
			_direction = _direction.rotated(axis.normalized(), max_turn)
		else:
			_direction = desired
	else:
		_direction = desired
	global_position += _direction * speed * delta
	_face_direction()
	if not _hit_ids.has(target.get_instance_id()) and HitVolume.segment_hits(_prev_pos, global_position, target, PROJECTILE_RADIUS):
		_resolve_hit(target, 1.0)
		return
	_try_hit_nearby()


func _try_hit_nearby() -> bool:
	if not _enemies_provider.is_valid():
		return false
	for enemy in _enemies_provider.call():
		if not is_instance_valid(enemy) or _hit_ids.has(enemy.get_instance_id()):
			continue
		if HitVolume.segment_hits(_prev_pos, global_position, enemy, PROJECTILE_RADIUS):
			_resolve_hit(enemy, 1.0)
			return true
	return false


func _update_piercing(delta: float) -> void:
	## 直线贯穿：不追踪，扫掠体积依次命中路径上的敌人并逐次衰减伤害。
	_prev_pos = global_position
	# 跨过射程或寿命终点的帧仍要扫过终点以内的最后一段。
	_pierce_distance = minf(max_range, _pierce_distance + speed * minf(delta, _lifetime))
	_lifetime -= delta
	global_position = _start_pos + _direction * _pierce_distance
	if _enemies_provider.is_valid():
		_sweep_piercing()
	if _pierce_distance >= max_range or _lifetime <= 0.0:
		_finish()


func _sweep_piercing() -> void:
	var candidates: Array[Dictionary] = []
	for enemy in _enemies_provider.call():
		if not is_instance_valid(enemy) or _hit_ids.has(enemy.get_instance_id()):
			continue
		if HitVolume.segment_hits(_prev_pos, global_position, enemy, PROJECTILE_RADIUS):
			var t: float = (enemy.get_center() - _prev_pos).dot(_direction)
			candidates.append({"enemy": enemy, "t": t})
	candidates.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))
	for entry in candidates:
		if _finished:
			return
		var enemy: Node3D = entry["enemy"]
		if _hit_ids.has(enemy.get_instance_id()):
			continue  # 同一帧中可能已经被上一击的溅射击中
		_hit_count += 1
		_resolve_hit(enemy, pow(pierce_attenuation, float(_hit_count - 1)))


func _fire_instant() -> void:
	## 瞬间弹道：发射即沿射线扫描，按由近及远命中体积接触到的敌人（无飞行时间）。
	var scan_end := global_position + _direction * max_range
	var hits: Array[Dictionary] = []
	if _enemies_provider.is_valid():
		for enemy in _enemies_provider.call():
			if not is_instance_valid(enemy) or _hit_ids.has(enemy.get_instance_id()):
				continue
			if HitVolume.segment_hits(global_position, scan_end, enemy, 0.0):
				var t: float = (enemy.get_center() - global_position).dot(_direction)
				hits.append({"enemy": enemy, "t": t})
	hits.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))
	var allow := 1 + _pierce_left
	var end_point: Vector3 = target.get_center() if target != null and is_instance_valid(target) else scan_end
	for hit in hits:
		if _hit_count >= allow:
			break
		var enemy: Node3D = hit["enemy"]
		if _hit_ids.has(enemy.get_instance_id()):
			continue
		_hit_ids.append(enemy.get_instance_id())
		var scale: float = pow(pierce_attenuation, float(_hit_count))
		_hit_count += 1
		_apply_hit_effects(enemy, scale)
		end_point = enemy.get_center()
	_build_trace_visual(global_position, end_point)


func _update_trace(delta: float) -> void:
	_trace_elapsed += delta
	if _trace_elapsed >= INSTANT_TRACE_TIME:
		_finish()
		return
	if _beam_visual != null:
		var mat: StandardMaterial3D = _beam_visual.material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color.a = 1.0 - _trace_elapsed / INSTANT_TRACE_TIME


func _update_beam(delta: float) -> void:
	## 持续弹道：按 tick 结算伤害；目标死亡、超距或超时即结束。
	if target == null or not is_instance_valid(target) or float(target.get("health")) <= 0.0:
		_finish()
		return
	var end_point: Vector3 = target.get_center()
	if global_position.distance_to(end_point) > max_range:
		_finish()
		return
	_update_beam_visual(end_point)
	# 按实际存续时间结算完整 tick，包括恰好落在持续时间终点的一次。
	_beam_elapsed = minf(_beam_elapsed + delta, beam_duration)
	var ticks_due := floori((_beam_elapsed + BEAM_TIME_EPS) / BEAM_TICK)
	while _beam_ticks < ticks_due and not _finished:
		_beam_ticks += 1
		if HitVolume.segment_hits(global_position, end_point, target, BEAM_RADIUS):
			_apply_hit_effects(target, BEAM_TICK, false)
			if float(target.get("health")) <= 0.0:
				_finish()
				return
	if _beam_elapsed + BEAM_TIME_EPS >= beam_duration:
		_finish()


func _resolve_hit(enemy: Node3D, damage_scale: float) -> void:
	if _finished:
		return
	_hit_ids.append(enemy.get_instance_id())
	_apply_hit_effects(enemy, damage_scale)
	if projectile_type == TYPE_PIERCING:
		if _pierce_left > 0:
			_pierce_left -= 1
			return
		_finish()
		return
	if _pierce_left > 0:
		_pierce_left -= 1
		return
	_finish()


func _apply_hit_effects(enemy: Node3D, damage_scale: float, play_sound: bool = true) -> void:
	if enemy.is_queued_for_deletion():
		return
	_damage_enemy(enemy, damage_scale)
	var slow: Dictionary = behaviors.get("slow", {})
	if float(slow.get("factor", 0.0)) > 0.0 and enemy.has_method("apply_slow"):
		enemy.apply_slow(float(slow["factor"]), float(slow.get("duration", 2.0)))
	if play_sound:
		_play("hit")

	# 溅射/爆炸按覆盖率结算：完全覆盖敌人身体 100%，部分覆盖 50%，不相交 0。
	var splash_radius := float(behaviors.get("splash", 0.0))
	if splash_radius > 0.0 and _enemies_provider.is_valid():
		var hit_pos: Vector3 = enemy.get_center()
		# 死亡或分裂会同步改动关卡敌人表，以命中时的快照结算这次爆炸。
		var nearby: Array = _enemies_provider.call().duplicate()
		for other in nearby:
			if not is_instance_valid(other) or other == enemy or _hit_ids.has(other.get_instance_id()):
				continue
			var coverage := HitVolume.explosion_coverage(hit_pos, splash_radius, other)
			if coverage <= 0.0:
				continue
			_hit_ids.append(other.get_instance_id())
			_damage_enemy(other, damage_scale * coverage)

	if _chain_left > 0 and _enemies_provider.is_valid():
		var next_enemy := _find_chain_target(enemy)
		if next_enemy != null:
			_chain_left -= 1
			var chained = get_script().new()
			chained.projectile_type = TYPE_HOMING
			chained.speed = speed * CHAIN_SPEED_MULTIPLIER
			chained.damage = damage * damage_scale * float(behaviors.get("chain_scale", 1.0))
			chained.tower_colors = tower_colors
			chained.shape_bonus = shape_bonus
			chained.behaviors = behaviors.duplicate(true)
			chained.cell_size = cell_size
			chained.visual_color = visual_color
			chained.sound_player = sound_player
			chained.source_tower = source_tower
			chained.damage_reporter = damage_reporter
			chained.max_range = max_range
			get_parent().add_child(chained)
			chained.launch(enemy.get_center(), next_enemy, _enemies_provider)
			chained._chain_left = _chain_left
			chained._hit_ids = _hit_ids.duplicate()


func _find_chain_target(from_enemy: Node3D) -> Node3D:
	var best: Node3D = null
	var best_dist := CHAIN_RADIUS_U * cell_size
	var origin: Vector3 = from_enemy.get_center()
	for enemy in _enemies_provider.call():
		if not is_instance_valid(enemy) or enemy == from_enemy or _hit_ids.has(enemy.get_instance_id()):
			continue
		var dist := origin.distance_to(enemy.get_center())
		if dist < best_dist:
			best_dist = dist
			best = enemy
	return best


func _damage_enemy(enemy: Node3D, scale_factor: float) -> void:
	# 以实际命中的敌人为准，逐个判断穿透、溅射、弹射和光束的条件被动。
	if enemy.is_queued_for_deletion() or enemy.health <= 0.0:
		return
	if behaviors.has("execute") and enemy.health <= enemy.max_health * 0.5:
		scale_factor *= 1.0 + float(behaviors["execute"])
	if behaviors.has("anti_air") and enemy.has_trait("flying"):
		scale_factor *= 1.0 + float(behaviors["anti_air"])
	if behaviors.has("anti_shield") and enemy.shield > 0.0:
		scale_factor *= 1.0 + float(behaviors["anti_shield"])
	if behaviors.has("multi_color") and enemy.colors.size() > 1:
		scale_factor *= 1.0 + float(behaviors["multi_color"])
	if behaviors.has("long_shot") and _start_pos.distance_to(enemy.get_center()) >= 8.0 * cell_size:
		scale_factor *= 1.0 + float(behaviors["long_shot"])
	if behaviors.has("close_strike") and _start_pos.distance_to(enemy.get_center()) <= 3.0 * cell_size:
		scale_factor *= 1.0 + float(behaviors["close_strike"])
	var before := float(enemy.health) + float(enemy.shield)
	enemy.take_damage(damage * scale_factor, tower_colors, shape_bonus)
	# 以实际损失计算经验，不把过量伤害或已死亡目标的上一次受击重复计入。
	var dealt := before - maxf(0.0, float(enemy.health)) - float(enemy.shield)
	if dealt <= 0.0:
		return
	if source_tower != null and is_instance_valid(source_tower):
		if source_tower.has_method("add_damage_dealt"):
			source_tower.add_damage_dealt(dealt)
	if damage_reporter.is_valid():
		damage_reporter.call(dealt)


func _play(key: String) -> void:
	if sound_player != null and sound_player.has_method("play"):
		sound_player.play(key)


func _face_direction() -> void:
	if absf(_direction.dot(Vector3.UP)) > 0.999:
		look_at(global_position + _direction, Vector3.FORWARD)
	else:
		look_at(global_position + _direction, Vector3.UP)


func _finish() -> void:
	if _finished:
		return
	_finished = true
	if _beam_visual != null and is_instance_valid(_beam_visual):
		_beam_visual.queue_free()
		_beam_visual = null
	queue_free()


func _make_material(alpha: float = 1.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(visual_color.r, visual_color.g, visual_color.b, alpha)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = visual_color
	mat.emission_energy = 0.7
	if alpha < 0.99:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


func _build_body_visual() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = PROJECTILE_RADIUS
	sphere.height = PROJECTILE_RADIUS * 2.0
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = sphere
	mesh_instance.material_override = _make_material()
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_instance)


func _build_bolt_visual() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(PROJECTILE_RADIUS * 0.9, PROJECTILE_RADIUS * 0.9, PROJECTILE_RADIUS * 3.6)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = box
	mesh_instance.material_override = _make_material()
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_instance)


static func _span_transform(a: Vector3, b: Vector3) -> Transform3D:
	# 零距离命中仍给出有效朝向，缩放局部 Z 轴，保持斜射光束连接两个端点。
	var delta := b - a
	var dir := delta.normalized() if delta.length_squared() > 1e-8 else Vector3.FORWARD
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	var basis := Basis.looking_at(dir, up)
	basis.z *= maxf(0.01, delta.length())
	return Transform3D(basis, (a + b) * 0.5)


func _span_visual(a: Vector3, b: Vector3, thickness: float, alpha: float) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = Vector3(thickness, thickness, 1.0)
	var inst := MeshInstance3D.new()
	inst.mesh = box
	inst.material_override = _make_material(alpha)
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.transform = _span_transform(a, b)
	if inst.get_parent() == null:
		var parent := get_parent()
		if parent != null:
			parent.add_child(inst)
		else:
			add_child(inst)
	return inst


func _build_trace_visual(a: Vector3, b: Vector3) -> void:
	_beam_visual = _span_visual(a, b, BEAM_RADIUS * 0.6, 0.95)


func _build_beam_visual() -> void:
	_beam_visual = _span_visual(global_position, global_position + _direction, BEAM_RADIUS * 1.2, 0.75)


func _update_beam_visual(end_point: Vector3) -> void:
	if _beam_visual == null:
		_beam_visual = _span_visual(global_position, end_point, BEAM_RADIUS * 1.2, 0.75)
		return
	_beam_visual.transform = _span_transform(global_position, end_point)
