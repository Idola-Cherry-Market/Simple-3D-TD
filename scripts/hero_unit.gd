extends Node3D
## 第一人称英雄。双刀直接结算近战伤害，狙击枪使用瞬间射线。技能和普攻独立冷却。

const GameData := preload("res://scripts/game_data.gd")
const Projectile := preload("res://scripts/projectile.gd")
const HeroRoster := preload("res://scripts/hero_roster.gd")

const U := GameData.U
const FROST_SLOW := 0.6
const FROST_DURATION := 3.0
const LEVEL_DAMAGE_STEP := 0.04

var hero_id := HeroRoster.DEFAULT_ID
var level := 1
var damage_mul := 1.0
var _bonus_mul := 1.0
var _spec: Dictionary = HeroRoster.HEROES[HeroRoster.DEFAULT_ID]
var _host: Node
var _cooldowns: Array[float] = [0.0, 0.0]
var _attack_timer := 0.0


func setup(p_host: Node, bonus_damage_mul: float = 0.0, id: String = HeroRoster.DEFAULT_ID) -> void:
	_host = p_host
	_bonus_mul = 1.0 + maxf(0.0, bonus_damage_mul)
	restore(id, 1)


func restore(id: String, saved_level: int, cooldowns: Array = []) -> void:
	hero_id = HeroRoster.normalize(id)
	_spec = HeroRoster.HEROES[hero_id]
	level = clampi(saved_level, 1, HeroRoster.MAX_LEVEL)
	_update_damage()
	_attack_timer = _saved_timer(cooldowns, 0, float(_spec["interval"]))
	for i in _cooldowns.size():
		_cooldowns[i] = _saved_timer(cooldowns, i + 1, float(_spec["skills"][i]["cooldown"]))


func _saved_timer(values: Array, index: int, limit: float) -> float:
	if index >= values.size() or not (values[index] is float or values[index] is int):
		return 0.0
	return clampf(float(values[index]), 0.0, limit)


func cooldown_state() -> Array:
	return [_attack_timer, _cooldowns[0], _cooldowns[1]]


func _update_damage() -> void:
	damage_mul = _bonus_mul * (1.0 + LEVEL_DAMAGE_STEP * (level - 1))


func level_cost() -> int:
	return 5 + 2 * (level - 1) if level < HeroRoster.MAX_LEVEL else 0


func try_level_up() -> bool:
	var cost := level_cost()
	if _host == null or _host._game_over or cost == 0 or _host._shared_xp < cost:
		return false
	level += 1
	_update_damage()
	_host._add_shared_xp(-cost)
	return true


func _process(delta: float) -> void:
	_attack_timer = maxf(0.0, _attack_timer - delta)
	for i in _cooldowns.size():
		_cooldowns[i] = maxf(0.0, _cooldowns[i] - delta)


func get_cooldown(index: int) -> float:
	if index < 0 or index >= _cooldowns.size():
		return 0.0
	return _cooldowns[index]


func skill_name(index: int) -> String:
	return str(_spec["skills"][index]["name"])


func basic_attack() -> bool:
	if _host == null or _host._game_over or _attack_timer > 0.0:
		return false
	var reach := float(_spec["range"]) * U
	var enemy := _find_target(reach)
	if enemy == null:
		return false
	_attack_timer = float(_spec["interval"])
	var damage := float(_spec["damage"]) * damage_mul
	if hero_id == HeroRoster.BLADES:
		_melee(enemy, damage, 2)
		_slash(enemy.get_center(), 1.3 * U)
	else:
		_shoot(enemy, damage, reach, {})
	_host._play("shoot")
	return true


func use_skill(index: int) -> bool:
	if _host == null or _host._game_over or index < 0 or index >= _cooldowns.size():
		return false
	if level < HeroRoster.UNLOCK_LEVELS[index] or _cooldowns[index] > 0.0:
		return false
	var skill: Dictionary = _spec["skills"][index]
	var reach := float(skill["range"]) * U
	var enemy := _find_target(reach)
	if enemy == null:
		return false
	_cooldowns[index] = float(skill["cooldown"])
	var damage := float(_spec["damage"]) * float(skill["multiplier"]) * damage_mul
	if hero_id == HeroRoster.SNIPER:
		_shoot(enemy, damage, reach, {"pierce": 3} if index == 0 else {"splash": 5.0 * U})
	elif index == 0:
		var center: Vector3 = _host._player_view.global_position
		# 死亡与分裂信号会同步增删敌人，按挥刀瞬间的名单结算。
		for other in _host._enemies.duplicate():
			if is_instance_valid(other) and other.get_center().distance_to(center) <= reach:
				_melee(other, damage, 1)
		_slash(center, reach)
	else:
		enemy.apply_slow(FROST_SLOW, FROST_DURATION)
		_melee(enemy, damage, 4)
		_slash(enemy.get_center(), 2.0 * U, Color(0.45, 0.85, 1.0, 0.75))
	_host._play("shoot")
	return true


func describe() -> String:
	var parts: Array[String] = ["%s Lv.%d" % [HeroRoster.name_of(hero_id), level],
		"J %s" % ("双击" if hero_id == HeroRoster.BLADES else "狙击")]
	for i in _cooldowns.size():
		var status := "就绪" if _cooldowns[i] <= 0.0 else "%.1fs" % _cooldowns[i]
		if level < HeroRoster.UNLOCK_LEVELS[i]:
			status = "Lv.%d 解锁" % HeroRoster.UNLOCK_LEVELS[i]
		parts.append("%d %s %s" % [i + 1, skill_name(i), status])
	return " · ".join(parts) + " · 伤害 ×%.2f" % damage_mul


func _find_target(max_range: float) -> Node3D:
	## 按视线方向与距离选取英雄攻击目标，视野内无目标时退化为最近敌人。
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
		if not is_instance_valid(enemy) or enemy.is_queued_for_deletion():
			continue
		var to: Vector3 = enemy.get_center() - origin
		var dist := to.length()
		if dist > max_range:
			continue
		if dist < fallback_dist:
			fallback_dist = dist
			fallback = enemy
		var dot := to.normalized().dot(forward)
		if dot < 0.70:
			continue
		var score := dist * (2.0 - dot)
		if score < best_score:
			best_score = score
			best = enemy
	return best if best != null else fallback


func _melee(enemy: Node3D, damage: float, hits: int) -> void:
	for i in hits:
		if enemy.is_queued_for_deletion() or enemy.health <= 0.0:
			break
		var before := float(enemy.health) + float(enemy.shield)
		enemy.take_damage(damage, _spec["colors"])
		_host._on_damage_dealt(before - maxf(0.0, float(enemy.health)) - float(enemy.shield))


func _shoot(target: Node3D, damage: float, reach: float, behaviors: Dictionary) -> void:
	var proj := Projectile.new()
	proj.projectile_type = Projectile.TYPE_INSTANT
	proj.damage = damage
	proj.max_range = reach
	proj.tower_colors = _spec["colors"]
	proj.cell_size = U
	proj.behaviors = behaviors
	proj.visual_color = Color(1.0, 0.86, 0.42)
	proj.sound_player = _host._sound
	proj.damage_reporter = Callable(_host, "_on_damage_dealt")
	_host.add_child(proj)
	proj.launch(_host._player_view.global_position, target, Callable(_host, "_get_enemies"))


func _slash(center: Vector3, radius: float, tint := Color(1.0, 0.48, 0.35, 0.7)) -> void:
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.inner_radius = maxf(0.1, radius - 1.5)
	mesh.outer_radius = radius
	mesh.rings = 24
	mesh.ring_segments = 6
	ring.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(ring)
	ring.global_position = center
	var tween := _host.create_tween()
	tween.tween_property(ring, "scale", Vector3.ONE * 1.12, 0.25)
	tween.tween_callback(ring.queue_free)
