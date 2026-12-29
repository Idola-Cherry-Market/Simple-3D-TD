extends Node
## 无头弹道与体积受击诊断（只打印数值，不写断言）。
## 运行："./Godot_v4.8-stable_win64.exe" --headless --path . res://tests/ballistic_diag.tscn

const GameData := preload("res://scripts/game_data.gd")
const HitVolume := preload("res://scripts/hit_volume.gd")
const EnemyScript := preload("res://scripts/enemy.gd")
const ProjectileScript := preload("res://scripts/projectile.gd")
const TowerScript := preload("res://scripts/tower.gd")

const U := GameData.U

var _active_enemies: Array[Node3D] = []


func _make_enemy(shape: String, pos: Vector3, hp: float = 1000.0) -> Node3D:
	var curve := Curve3D.new()
	curve.add_point(Vector3.ZERO)
	curve.add_point(Vector3(0.0, 0.0, U))
	var path := Path3D.new()
	path.curve = curve
	add_child(path)
	var spec: Dictionary = (GameData.build_enemies()["basic_white"] as Dictionary).duplicate(true)
	spec["shape_type"] = shape
	spec["radius"] = 7.0
	spec["max_health"] = hp
	var e := EnemyScript.new()
	e.cell_size = U
	e.setup(spec, path, 0.0)
	add_child(e)
	e.global_position = pos
	if e._visual_root != null:
		e._visual_root.basis = Basis()
	return e


func _ready() -> void:
	await get_tree().process_frame
	print("=== VOLUME GEOMETRY ===")
	for shape in ["circle", "triangle", "square", "diamond", "star"]:
		var e := _make_enemy(shape, Vector3.ZERO)
		var vol: Dictionary = e.get_collision_volume()
		var center: Vector3 = e.get_center()
		var seg_hit: bool = HitVolume.segment_hits(Vector3(-30.0, 0.0, 0.0), Vector3(30.0, 0.0, 0.0), e, 0.0)
		var seg_miss: bool = HitVolume.segment_hits(Vector3(-30.0, 30.0, 0.0), Vector3(30.0, 30.0, 0.0), e, 0.0)
		var full: float = e.get_explosion_damage_scale(center, 40.0)
		var partial: float = e.get_explosion_damage_scale(center + Vector3(6.0, 0.0, 0.0), 7.5)
		var none: float = e.get_explosion_damage_scale(center + Vector3(100.0, 0.0, 0.0), 10.0)
		print("SHAPE ", shape, " kind=", vol["kind"], " tris=",
			(vol.get("triangles", []) as Array).size(),
			" seg_hit=", seg_hit, " seg_miss=", seg_miss,
			" coverage full=", full, " partial=", partial, " none=", none)
		e.free()

	print("=== PROJECTILE TYPES ===")
	var e_homing := _make_enemy("circle", Vector3(0.0, 0.0, 45.0))
	_active_enemies = [e_homing]
	var p_homing := ProjectileScript.new()
	p_homing.projectile_type = ProjectileScript.TYPE_HOMING
	p_homing.damage = 50.0
	p_homing.speed = 300.0
	add_child(p_homing)
	p_homing.launch(Vector3(4.0, 0.0, 0.0), e_homing, Callable(self, "_enemies"))
	for i in 10:
		if is_instance_valid(p_homing) and not p_homing._finished:
			p_homing._process(0.03)
	print("HOMING damage=", 1000.0 - e_homing.health)
	e_homing.free()

	var e_inst := _make_enemy("circle", Vector3(0.0, 0.0, 60.0))
	_active_enemies = [e_inst]
	var p_inst := ProjectileScript.new()
	p_inst.projectile_type = ProjectileScript.TYPE_INSTANT
	p_inst.damage = 50.0
	p_inst.max_range = 20.0 * U
	add_child(p_inst)
	p_inst.launch(Vector3(0.0, 0.0, 0.0), e_inst, Callable(self, "_enemies"))
	print("INSTANT damage=", 1000.0 - e_inst.health, " last=", e_inst.last_damage_taken)
	e_inst.free()

	var e_p1 := _make_enemy("square", Vector3(0.0, 0.0, 45.0))
	var e_p2 := _make_enemy("diamond", Vector3(0.0, 0.0, 75.0))
	var e_p3 := _make_enemy("star", Vector3(0.0, 0.0, 105.0))
	_active_enemies = [e_p1, e_p2, e_p3]
	var p_pierce := ProjectileScript.new()
	p_pierce.projectile_type = ProjectileScript.TYPE_PIERCING
	p_pierce.damage = 100.0
	p_pierce.speed = 300.0
	p_pierce.behaviors = {"pierce": 2}
	p_pierce.max_range = 20.0 * U
	add_child(p_pierce)
	p_pierce.launch(Vector3(0.0, 0.0, 0.0), e_p1, Callable(self, "_enemies"))
	for i in 24:
		if is_instance_valid(p_pierce) and not p_pierce._finished:
			p_pierce._process(0.02)
	print("PIERCING damages=", [1000.0 - e_p1.health, 1000.0 - e_p2.health, 1000.0 - e_p3.health],
		" expected=[100, 80, 64]")
	e_p1.free(); e_p2.free(); e_p3.free()

	_diagnose_pierce_end()
	_diagnose_beam(3.0, 0.1, 14, 100.0, 100)  # 目标先死亡
	_diagnose_beam(0.5, 0.1, 5, 1000.0, 50)  # 最后一帧恰好到期
	_diagnose_beam(0.55, 0.7, 1, 1000.0, 50)  # 单帧跨过到期时间，不计不足一个 tick 的尾数
	_diagnose_target_priority()

	# 爆炸覆盖率：完全覆盖 100%，部分覆盖 50%，不相交 0
	var e_full := _make_enemy("circle", Vector3(200.0, 0.0, 0.0), 1000.0)
	var e_cover := _make_enemy("square", Vector3(212.0, 0.0, 0.0), 1000.0)
	var e_part := _make_enemy("square", Vector3(225.0, 0.0, 0.0), 1000.0)
	var e_far := _make_enemy("triangle", Vector3(300.0, 0.0, 0.0), 1000.0)
	_active_enemies = [e_full, e_cover, e_part, e_far]
	var p_exp := ProjectileScript.new()
	p_exp.projectile_type = ProjectileScript.TYPE_INSTANT
	p_exp.damage = 100.0
	p_exp.max_range = 40.0 * U
	p_exp.behaviors = {"splash": 2.0 * U}
	add_child(p_exp)
	p_exp.launch(Vector3(200.0, 0.0, -60.0), e_full, Callable(self, "_enemies"))
	print("EXPLOSION main=", 1000.0 - e_full.health,
		" full_cover_splash=", 1000.0 - e_cover.health,
		" partial_cover_splash=", 1000.0 - e_part.health,
		" no_cover_splash=", 1000.0 - e_far.health)
	get_tree().quit()


func _diagnose_pierce_end() -> void:
	# 每帧前进 60，第二帧只应扫过 [60, 100]，不能漏判或打到射程之外。
	var inside := _make_enemy("circle", Vector3(0, 0, 95))
	var outside := _make_enemy("circle", Vector3(0, 0, 115))
	_active_enemies = [inside, outside]
	var bolt := ProjectileScript.new()
	bolt.projectile_type = ProjectileScript.TYPE_PIERCING
	bolt.damage = 100.0
	bolt.speed = 300.0
	bolt.behaviors = {"pierce": 1}
	bolt.max_range = 100.0
	add_child(bolt)
	bolt.launch(Vector3.ZERO, inside, Callable(self, "_enemies"))
	bolt._process(0.2)
	bolt._process(0.2)
	print("PIERCING END damages=", [inside.max_health - inside.health, outside.max_health - outside.health],
		" finished=", bolt._finished, " expected=[100, 0] true")
	inside.free()
	outside.free()


func _diagnose_beam(duration: float, step: float, frames: int, hp: float, expected_damage: int) -> void:
	var enemy := _make_enemy("circle", Vector3(0, 0, 60), hp)
	_active_enemies = [enemy]
	var beam := ProjectileScript.new()
	beam.projectile_type = ProjectileScript.TYPE_BEAM
	beam.damage = 100.0
	beam.beam_duration = duration
	add_child(beam)
	beam.launch(Vector3.ZERO, enemy, Callable(self, "_enemies"))
	for i in frames:
		if beam._finished:
			break
		beam._process(step)
	print("BEAM duration=", duration, " step=", step, " damage=", hp - enemy.health,
		" finished=", beam._finished, " expected=", expected_damage, " true")
	enemy.free()


func _diagnose_target_priority() -> void:
	var blocked := _make_enemy("circle", Vector3(10, 0, 0))
	var visible := _make_enemy("circle", Vector3(0, 0, 20))
	var tied := _make_enemy("circle", Vector3(0, 0, -20))
	var farther := _make_enemy("circle", Vector3(0, 0, 40))
	_active_enemies = [blocked, visible, tied, farther]
	var tower := TowerScript.new()
	add_child(tower)
	tower.target_strategy = TowerScript.TARGET_NEAREST
	tower._enemies_provider = Callable(self, "_enemies")
	var checked: Array[Vector3] = []
	tower._los_checker = func(_origin: Vector3, point: Vector3, _flying: bool) -> bool:
		checked.append(point)
		return point != blocked.global_position
	var chosen := tower._find_target()
	print("TARGET first_visible=", chosen == visible, " los_checks=", checked.size(), " expected=true 2")
	tower.free()
	for enemy in _active_enemies:
		enemy.free()


func _enemies() -> Array[Node3D]:
	return _active_enemies
