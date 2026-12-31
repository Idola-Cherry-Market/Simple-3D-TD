extends Node
## 经验、被动及波次诊断。按项目约定打印观测值，读写均限于隔离测试目录。

const GameData := preload("res://scripts/game_data.gd")
const Tower := preload("res://scripts/tower.gd")
const Growth := preload("res://scripts/tower_growth.gd")
const Enemy := preload("res://scripts/enemy.gd")
const Projectile := preload("res://scripts/projectile.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const TEST_SAVE := "user://lspt_tower_growth_test.json"
const U := GameData.U

var _shared_xp := 0.0
var _enemies: Array[Node3D] = []


func _ready() -> void:
	SaveManager.set_save_path_override(TEST_SAVE)
	CustomLevelStore.set_levels_dir_override(ProjectSettings.globalize_path("user://lspt_tower_growth_levels"))
	SaveManager.reset_all()
	_test_thresholds()
	_test_damage()
	for id in GameData.TOWER_ORDER:
		_test_passive(id)
	for hero in ["blades", "sniper"]:
		_test_passive(GameData.HERO_TOWER_ID, hero)
	await _test_level()
	await get_tree().process_frame
	if FileAccess.file_exists(TEST_SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SAVE))
	SaveManager.set_save_path_override("")
	CustomLevelStore.set_levels_dir_override("")
	print("TOWER GROWTH DONE")
	get_tree().quit()


func _add_shared_xp(amount: float) -> void:
	_shared_xp += amount


func _targets() -> Array[Node3D]:
	return _enemies


func _tower(id: String, hero: String = "blades") -> Tower:
	var t := Tower.new()
	t.hero_id = hero
	add_child(t)
	t.setup(Vector2i.ZERO, U, 0, id, self, _targets, func(_a, _b, _c): return true)
	t.set_process(false)
	return t


func _target(id: String, pos: Vector3) -> Enemy:
	var enemy := Enemy.new()
	enemy.setup(GameData.build_enemies()[id], null)
	add_child(enemy)
	enemy.global_position = pos
	_enemies.append(enemy)
	return enemy


func _clear_target_nodes() -> void:
	for enemy in _enemies:
		enemy.queue_free()
	_enemies.clear()
	for child in get_children():
		if child is Projectile:
			child.queue_free()


func _test_thresholds() -> void:
	var t := _tower("basic_white")
	var costs := []
	for level in range(1, 11):
		t.sync_experience(Growth.threshold(level))
		costs.append(t.get_xp_needed())
	print("GROWTH costs=", costs, " cap=", t.get_exp_level(), " progress=", t.get_exp_progress())
	t.sync_experience(0)
	t.add_damage_dealt(9)
	t.add_damage_dealt(1)
	print("SPLIT damage=", t.damage_dealt, " personal=", t.experience, " shared=", _shared_xp)
	t.set_projectile_type(Tower.PROJ_BEAM)
	t.add_damage_dealt(190)
	print("LEVEL UP personal=", t.experience, " shared=", _shared_xp, " level=", t.get_exp_level(),
		" damage=", t.get_damage(), " rate=", t.fire_rate, " projectile=", t.projectile_type)
	t.add_damage_dealt(8810)
	print("OVERFLOW personal=", t.experience, " shared=", _shared_xp, " level=", t.get_exp_level())
	t.add_damage_dealt(100)
	print("CAPPED personal=", t.experience, " shared=", _shared_xp, " spend=", t.allocate_experience(999))
	t.damage_dealt = 424
	t.sync_experience()
	print("LEGACY personal=", t.experience, " shared=", _shared_xp)
	t.sync_experience(0)
	t.upgrade_route(0)
	t.set_bonus_multipliers({"damage_mul": -0.4, "range_mul": -0.2, "fire_rate_mul": -0.1})
	print("MALUS route=1 damage=", t.get_damage(), " range=", t.range / U, " rate=", t.fire_rate)
	t.queue_free()


func _test_damage() -> void:
	var t := _tower("basic_white")
	var e := _target("blue_shield", t.get_center() + Vector3.RIGHT * U)
	var p := Projectile.new()
	add_child(p)
	p.source_tower = t
	p.damage = 1000.0
	p._apply_hit_effects(e, 1.0)
	p._apply_hit_effects(e, 1.0)
	print("EFFECTIVE shield+hp=", e.max_health + e.max_shield, " credited=", t.damage_dealt)
	t.queue_free()
	_clear_target_nodes()


func _test_passive(id: String, hero: String = "blades") -> void:
	var t := _tower(id, hero)
	var variants := {
		"basic_white": "white_stealth", "violet": "yellow_flyer",
		"amber": "blue_shield", "spectrum": "healer_duo"
	}
	var base := [t.get_damage(), t.fire_rate, t.range / U, t.projectile_type]
	print("TOWER ", t.display_name, " stats=", base)
	for level in [1, 10]:
		t.sync_experience(Growth.threshold(level))
		var origin := t.get_center()
		var distance := 6.0
		if id == GameData.HERO_TOWER_ID:
			distance = 9.0 if hero == "sniper" else 2.0
		var main := _target(variants.get(id, "basic_white"), origin + Vector3.RIGHT * distance * U)
		main.max_health = 2000
		main.health = 1000 if id == "verdant" else 2000
		var before := main.health + main.shield
		var secondary := _target("basic_white", main.get_center() + Vector3.BACK * 1.3 * U)
		secondary.max_health = 1000
		secondary.health = 1000
		var revealed := t._find_target() == main
		# 同一瞬间弹道，避开飞行时间差异。棱镜折射生成的实体弹另推进一帧。
		t.set_projectile_type(Tower.PROJ_INSTANT)
		var passive := t.get_passive_text()
		var raw := t.get_damage()
		t._fire(main)
		for node in get_children():
			if node is Projectile and not node.is_queued_for_deletion() and node.projectile_type == Tower.PROJ_HOMING:
				node._process(0.25)
		print("PASSIVE ", id, " Lv.", level, " ", passive,
			" raw=", raw, " hit=", before - main.health - main.shield, " side=", 1000 - secondary.health,
			" slow=", main._slow_factor, " first_target=", revealed)
		_clear_target_nodes()
	if id == GameData.HERO_TOWER_ID:
		t.sync_experience(Growth.threshold(10))
		t.add_damage_dealt(2000)
		print("HERO TOWER ", hero, " level=", t.get_exp_level(), " next=", t.get_xp_needed(),
			" passive=", t.get_passive_text())
		t.upgrade_route(3)
		t.upgrade_route(3)
		print("PIERCE ROUTE ", hero, " pierce=", t.behaviors.pierce, " radius=", t.behaviors.splash / U)
	t.queue_free()


func _test_level() -> void:
	var level = load("res://scenes/level_0_0.tscn").instantiate()
	add_child(level)
	level._sound.configure(false, 0.0)
	await get_tree().process_frame
	level._selected_tower_id = "basic_white"
	for entry in level._platform_faces.values():
		if entry.normal == Vector3i.UP:
			var offset: Vector3i = entry.voxel - entry.origin
			level._place_tower(Vector2i(offset.x, offset.z), 0, {}, [], entry.normal, entry.origin)
			break
	var t: Tower = level._towers[0]
	level._open_upgrade_panel(t)
	var panel = level._ui._upgrade_panel
	var button: Button = panel.find_child("AllocateExperience", true, false)
	print("PANEL initial disabled=", button.disabled)
	t.add_damage_dealt(110)
	button.pressed.emit()
	await get_tree().process_frame
	print("PANEL personal=", t.experience, " shared=", level._shared_xp, " button=", button.text,
		" caption=", panel._xp_label.text, " passive=", panel.find_child("Passive", true, false).text,
		" size=", panel._panel.size, " content=", panel._vbox.size)
	level._save.load_game()
	t = level._towers[0]
	t.add_damage_dealt(10)
	print("RELOAD personal=", t.experience, " shared=", level._shared_xp, " damage=", t.damage_dealt)
	level._level_cfg["waves"] = [{"reward": 0, "groups": []}, {"reward": 25, "groups": []}]
	for wave in 2:
		var prior := Vector2(level._money, level._shared_xp)
		level._on_next_wave_pressed()
		level._content._check_wave_clear()
		level._content._check_wave_clear()
		print("WAVE ", wave + 1, " gold/xp=", Vector2(level._money, level._shared_xp) - prior)
	level._wave_active = true
	level._lives = 0
	var lost := Vector2(level._money, level._shared_xp)
	level._content._check_wave_clear()
	print("DEFEAT gold/xp=", Vector2(level._money, level._shared_xp) - lost)
	level.queue_free()
	await get_tree().process_frame
