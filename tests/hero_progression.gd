extends Node
## 双刀和狙击枪的独立关卡诊断。仅读写测试存档与测试地图目录。

const HeroRoster := preload("res://scripts/hero_roster.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const GameData := preload("res://scripts/game_data.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const Level := preload("res://scenes/level_0_0.tscn")
const TEST_SAVE := "user://lspt_hero_smoke_save.json"


func _ready() -> void:
	await get_tree().process_frame
	SaveManager.set_save_path_override(TEST_SAVE)
	CustomLevelStore.set_levels_dir_override(ProjectSettings.globalize_path("user://lspt_hero_smoke_levels"))
	print("HERO_DEFAULT ", SaveManager.normalize_game_state({}).hero_id,
		" invalid=", HeroRoster.normalize("unknown"))
	for id in HeroRoster.IDS:
		SaveManager.reset_all()
		var data := SaveManager.load_data()
		data.hero_id = id
		data.settings.sfx_enabled = false
		SaveManager.save_data(data)
		var game: Node = Level.instantiate()
		get_tree().root.add_child(game)
		_test_deployment(game)
		_test_skills(game)
		_test_restore(game)
		await _test_hud(game)
		game.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	if FileAccess.file_exists(TEST_SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SAVE))
	SaveManager.set_save_path_override("")
	CustomLevelStore.set_levels_dir_override("")
	print("HERO PROGRESSION DONE")
	get_tree().quit()


func _key(game: Node, key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	game._unhandled_input(event)


func _test_deployment(game: Node) -> void:
	var cells: Array[Vector2i] = []
	var origins: Array[Vector3i] = []
	for face in game._platform_faces.values():
		if face.normal == Vector3i.UP:
			var delta: Vector3i = face.voxel - face.origin
			cells.append(Vector2i(delta.x, delta.z))
			origins.append(face.origin)
		if cells.size() == 3:
			break
	print("HERO_START ", game._hero.hero_id, " towers=", game._hero_tower_charges, " money=", game._money,
		" price=", game._build_price(GameData.HERO_TOWER_ID), " xp=", game._shared_xp)
	for i in 2:
		_key(game, KEY_H)
		game._place_tower(cells[i], 0, {}, [], Vector3i.UP, origins[i])
		print("HERO_PLACED ", game._towers[i].display_name, " charges=", game._hero_tower_charges,
			" money=", game._money, " investment=", game._towers[i].total_invested,
			" attack=", game._towers[i].get_damage(), " range=", game._towers[i].range / GameData.U)
	game._money = 200
	_key(game, KEY_H)
	print("HERO_EMPTY charges=", game._hero_tower_charges, " selected=", game._selected_tower_id,
		" notice=", game._ui._notice_label.text)
	game._money = 0
	for wave in [1, 2]:
		game._wave_index = wave
		game._wave_active = true
		game._content._check_wave_clear()
		print("HERO_WAVE ", wave, " charges=", game._hero_tower_charges, " money=", game._money)
	_key(game, KEY_H)
	print("HERO_POOR selected=", game._selected_tower_id, " notice=", game._ui._notice_label.text)
	game._money = 100
	_key(game, KEY_H)
	game._money = 99
	game._place_tower(cells[2], 0, {}, [], Vector3i.UP, origins[2])
	print("HERO_CONFIRM_POOR charges=", game._hero_tower_charges, " money=", game._money,
		" towers=", game._towers.size())
	for i in 3:
		game._grant_hero_tower_charge()
	print("HERO_CAP charges=", game._hero_tower_charges)


func _test_skills(game: Node) -> void:
	var hero: Node = game._hero
	game._shared_xp = 0.0
	game._update_hud()
	_key(game, KEY_K)
	print("HERO_LOCKED ", hero.describe(), " key=", game._ui._notice_label.text,
		" button_disabled=", game._ui._hero_upgrade_button.disabled, " no_target=", hero.basic_attack())
	# 两个同向目标，一个侧向目标，分别检查近战、射线贯穿和爆破扩散。
	var origin: Vector3 = game._player_view.global_position
	var forward: Vector3 = game._player_view.get_look_forward()
	var side := forward.cross(Vector3.UP).normalized()
	for offset in [3 * forward, 5 * forward, 3 * forward + 2 * side]:
		game._spawn_enemy("basic_white")
		var enemy: Node3D = game._enemies.back()
		enemy.global_position = origin + offset * GameData.U
		enemy.health = 5000.0
		enemy.max_health = 5000.0
	print("HERO_LV1 basic=", hero.basic_attack(), " again=", hero.basic_attack(),
		" damage=", 5000.0 - game._enemies[0].health, " locked=", [hero.use_skill(0), hero.use_skill(1)])
	game._add_shared_xp(118.5)
	game._ui._hero_upgrade_button.pressed.emit()
	print("HERO_LV2 ", hero.level, " xp=", game._shared_xp, " skill1=", hero.use_skill(0))
	_key(game, KEY_K)
	_key(game, KEY_1)
	print("HERO_LV3 ", hero.level, " xp=", game._shared_xp, " cd=", hero.get_cooldown(0),
		" again=", hero.use_skill(0), " damage=", _damage(game), " skill2=", hero.use_skill(1))
	for i in 6:
		hero.try_level_up()
	print("HERO_LV9 ", hero.level, " xp=", game._shared_xp, " skill2=", hero.use_skill(1))
	_key(game, KEY_K)
	_key(game, KEY_2)
	print("HERO_LV10 ", hero.describe(), " xp=", game._shared_xp, " damage=", _damage(game),
		" slow=", game._enemies[0]._slow_factor, " total=", game._mission_tracker.stats.total_damage,
		" again=", hero.use_skill(1), " third=", hero.use_skill(2))


func _damage(game: Node) -> Array:
	var damage := []
	for enemy in game._enemies:
		damage.append(5000.0 - enemy.health)
	return damage


func _test_restore(game: Node) -> void:
	var hero: Node = game._hero
	game._save_game()
	hero.restore(hero.hero_id, 1)
	game._shared_xp = 0.0
	game._hero_tower_charges = 0
	game._load_game()
	print("HERO_RESTORE ", hero.describe(), " xp=", game._shared_xp, " charges=", game._hero_tower_charges,
		" money=", game._money, " towers=", game._towers.size(), " tower_name=", game._towers[0].display_name,
		" cooldowns=", hero.cooldown_state())
	hero._process(20.0)
	print("HERO_NO_TARGET ", hero.use_skill(0), " ", hero.use_skill(1), " cooldowns=", hero.cooldown_state())
	game._spawn_enemy("blue_shield")
	var target: Node3D = game._enemies[0]
	var forward: Vector3 = game._player_view.get_look_forward()
	var origin: Vector3 = game._player_view.global_position
	target.global_position = origin + forward * 20 * GameData.U
	target.health = 1.0
	target.shield = 3.0
	var before: float = game._mission_tracker.stats.total_damage
	var far: bool = hero.basic_attack()
	if not far:
		target.global_position = origin + forward * 4 * GameData.U
		hero.basic_attack()
	print("HERO_RANGE hit_at_20u=", far, " remaining=", game._enemies.size(),
		" effective=", game._mission_tracker.stats.total_damage - before)
	hero._process(2.0)
	game._spawn_enemy("basic_white")
	target = game._enemies[0]
	target.global_position = origin
	target.health = 1.0
	print("HERO_OVERLAP basic=", hero.basic_attack(), " remaining=", game._enemies.size())
	game._add_shared_xp(15000)
	for i in 100:
		hero.try_level_up()
	print("HERO_MAX ", hero.level, " cost=", hero.level_cost(), " xp=", game._shared_xp,
		" button_disabled=", game._ui._hero_upgrade_button.disabled, " another=", hero.try_level_up())
	game._open_upgrade_panel(game._towers[0])
	var allocate: Button = game._ui._upgrade_panel.find_child("AllocateExperience", true, false)
	for i in 10:
		allocate.pressed.emit()
	game._load_game()
	print("HERO_AFTER_MAX hero=", hero.level, " tower=", game._towers[0].get_exp_level(),
		" personal=", game._towers[0].experience, " shared=", game._shared_xp,
		" peak=", game._mission_tracker.stats.max_exp_level)


func _test_hud(game: Node) -> void:
	var ui: Node = game._ui
	var sidebar: Control = game.find_child("TowerSidebar", true, false)
	var bottom: Control = game.find_child("BottomRow", true, false)
	game._flow_line = "incremental"
	game._save_data.pressure = 3
	game._money = 1234567
	game._wave_index = game._level_cfg.waves.size() - 1
	game._update_hud()
	var window := get_window()
	var original_size := window.size
	for resolution in [Vector2i(1280, 720), Vector2i(1024, 576)]:
		window.size = resolution
		await get_tree().process_frame
		await get_tree().process_frame
		var rightmost: float = maxf(ui._bonus_label.get_global_rect().end.x,
			ui._hero_tower_label.get_global_rect().end.x)
		print("HERO_HUD ", resolution, " canvas=", get_viewport().get_visible_rect().size,
			" label=", ui._bonus_label.text, " right=", rightmost, " sidebar=", sidebar.get_global_rect(),
			" upgrade=", ui._hero_upgrade_button.get_global_rect(), " bottom=", bottom.get_global_rect())
	window.size = original_size
	game._flow_line = "challenge"
	game._game_over = true
	ui.finish_game_ui("胜利：守住了全部波次", true, {
		"degree": 0, "new_missions": MissionData.missions(), "career_text": "经验与资源"})
	await get_tree().process_frame
	await get_tree().process_frame
	print("HERO_RESULT rewards=", ui._reward_label.get_global_rect(),
		" content_height=", ui._reward_label.get_content_height(), " restart=", ui._restart_button.get_global_rect(),
		" bottom=", bottom.get_global_rect(), " text=", ui._reward_label.text.left(100).replace("\n", " "))
	ui.clear_result()
	print("HERO_CLEAR_RESULT visible=", [ui._reward_label.visible, ui._result_label.visible,
		ui._restart_button.visible, ui._next_level_button.visible])
