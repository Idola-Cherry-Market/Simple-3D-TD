extends Node3D
## 英雄单位：玩家以第一人称视角作为英雄参战，拥有普通攻击（J）与三个主动技能（1/2/3），
## 均带冷却；伤害计入局内任务统计，并受任务奖励中的英雄伤害加成缩放。

const GameData := preload("res://scripts/game_data.gd")
const Projectile := preload("res://scripts/projectile.gd")

const U := GameData.U
const ATTACK_RANGE_U := 15.0
const SKILL_RANGE_U := 20.0
const FROST_RADIUS_U := 10.0
const FROST_SLOW := 0.45
const FROST_DURATION := 3.0

const SKILLS := [
	{"name": "穿刺射击", "desc": "瞬间直线贯穿多个敌人", "cooldown": 6.0, "damage_mul": 2.2},
	{"name": "爆裂轰击", "desc": "命中后按覆盖率结算爆炸伤害", "cooldown": 10.0, "damage_mul": 1.8},
	{"name": "寒霜脉冲", "desc": "范围内伤害并减速 45% / 3 秒", "cooldown": 14.0, "damage_mul": 1.2}
]

var attack_damage := 22.0
var attack_interval := 0.5
var damage_mul := 1.0  ## 1 + 任务奖励英雄伤害加成（按进关前启用程度缩放）
var hero_colors := {"white": 0.70, "yellow": 0.30}

var _host: Node
var _cooldowns: Array[float] = [0.0, 0.0, 0.0]
var _attack_timer := 0.0


func setup(p_host: Node, bonus_damage_mul: float = 0.0) -> void:
	_host = p_host
	damage_mul = 1.0 + maxf(0.0, bonus_damage_mul)


func _process(delta: float) -> void:
	_attack_timer = maxf(0.0, _attack_timer - delta)
	for i in _cooldowns.size():
		_cooldowns[i] = maxf(0.0, _cooldowns[i] - delta)


func get_cooldown(index: int) -> float:
	if index < 0 or index >= _cooldowns.size():
		return 0.0
	return _cooldowns[index]


func basic_attack() -> bool:
	if _attack_timer > 0.0 or _host == null:
		return false
	var enemy := _find_target(ATTACK_RANGE_U * U, 0.70)
	if enemy == null:
		return false
	_attack_timer = attack_interval
	_spawn_projectile(Projectile.TYPE_HOMING, enemy, attack_damage, {}, 24.0 * U)
	return true


func use_skill(index: int) -> bool:
	if index < 0 or index >= SKILLS.size() or _host == null:
		return false
	if _cooldowns[index] > 0.0:
		return false
	var enemy := _find_target(SKILL_RANGE_U * U, 0.60)
	if enemy == null:
		return false
	var skill: Dictionary = SKILLS[index]
	_cooldowns[index] = float(skill["cooldown"])
	var dmg := attack_damage * float(skill["damage_mul"])
	match index:
		0:
			_spawn_projectile(Projectile.TYPE_PIERCING, enemy, dmg, {"pierce": 3}, 42.0 * U)
		1:
			_spawn_projectile(Projectile.TYPE_HOMING, enemy, dmg, {"splash": 5.0 * U}, 22.0 * U)
		2:
			var center: Vector3 = enemy.get_center()
			var radius := FROST_RADIUS_U * U
			for other in _host._enemies:
				if not is_instance_valid(other):
					continue
				if other.get_center().distance_to(center) > radius:
					continue
				other.take_damage(dmg * damage_mul, hero_colors)
				_report_damage(other)
				if other.has_method("apply_slow"):
					other.apply_slow(FROST_SLOW, FROST_DURATION)
			_spawn_pulse_visual(center, radius)
	return true


func describe() -> String:
	## 供关卡 HUD 直接显示的简短英雄状态。
	var parts: Array[String] = ["J 攻击"]
	for i in SKILLS.size():
		var cd := _cooldowns[i]
		parts.append("%d %s%s" % [i + 1, str(SKILLS[i]["name"]),
			"就绪" if cd <= 0.0 else " %.1fs" % cd])
	return "英雄 · " + " · ".join(parts) + " · 伤害 ×%.2f" % damage_mul


func _find_target(max_range: float, min_dot: float) -> Node3D:
	## 按视线方向与距离选取英雄攻击目标；视野内无目标时退化为近身最近敌人。
	var view: Node3D = _host._player_view
	if view == null:
		return null
	var origin: Vector3 = view.global_position
	var forward: Vector3 = view.get_look_forward()
	var best: Node3D = null
	var best_score := INF
	var fallback: Node3D = null
	var fallback_dist := INF
	for enemy in _host._enemies:
		if not is_instance_valid(enemy):
			continue
		var to: Vector3 = enemy.get_center() - origin
		var dist := to.length()
		if dist > max_range or dist < 0.001:
			continue
		if dist < fallback_dist:
			fallback_dist = dist
			fallback = enemy
		var dot := to.normalized().dot(forward)
		if dot < min_dot:
			continue
		var score := dist * (2.0 - dot)
		if score < best_score:
			best_score = score
			best = enemy
	return best if best != null else fallback


func _spawn_projectile(ptype: int, target: Node3D, base_damage: float,
		behaviors: Dictionary, speed: float) -> void:
	var view: Node3D = _host._player_view
	var origin: Vector3 = view.global_position + view.get_look_forward() * (2.0 * U) \
		if view != null else target.get_center() - Vector3(0.0, 0.0, 3.0 * U)
	var proj := Projectile.new()
	proj.projectile_type = ptype
	proj.damage = base_damage * damage_mul
	proj.speed = speed
	proj.max_range = SKILL_RANGE_U * U
	proj.tower_colors = hero_colors
	proj.cell_size = U
	proj.behaviors = behaviors.duplicate(true)
	proj.visual_color = Color(1.0, 0.86, 0.42)
	proj.sound_player = _host._sound
	proj.damage_reporter = Callable(_host, "_on_damage_dealt")
	_host.add_child(proj)
	proj.launch(origin, target, Callable(_host, "_get_enemies"))
	if _host.has_method("_play"):
		_host._play("shoot")


func _report_damage(enemy: Node3D) -> void:
	if _host.has_method("_on_damage_dealt"):
		_host._on_damage_dealt(float(enemy.get("last_damage_taken")))


func _spawn_pulse_visual(center: Vector3, radius: float) -> void:
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.inner_radius = maxf(0.1, radius - 1.5)
	mesh.outer_radius = radius
	mesh.rings = 24
	mesh.ring_segments = 6
	ring.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.85, 1.0, 0.65)
	mat.emission_enabled = true
	mat.emission = Color(0.25, 0.65, 1.0)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(ring)
	ring.global_position = center
	var tween := _host.create_tween()
	tween.tween_property(ring, "scale", Vector3.ONE * 1.12, 0.35)
	tween.tween_callback(ring.queue_free)
