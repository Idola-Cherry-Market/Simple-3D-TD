extends Node
## 串联地图交互、图鉴配置、三条流程线的真实刷怪与通关事件。
## 战斗伤害由测试注入，只诊断编排和结算，不代替塔与英雄的实战测试。
const Save := preload("res://scripts/save_manager.gd")
const Store := preload("res://scripts/custom_level_store.gd")
const Mission := preload("res://scripts/mission_data.gd")
const Levels := preload("res://scripts/level_data.gd")
const Flow := preload("res://scripts/flow_lines.gd")
const Career := preload("res://scripts/career.gd")
const Projectile := preload("res://scripts/projectile.gd")
const TEST_PATH := "user://lspt_campaign_test.json"


func _ready() -> void:
	Save.set_save_path_override(TEST_PATH)
	Store.set_levels_dir_override(ProjectSettings.globalize_path("user://lspt_campaign_maps"))
	await get_tree().process_frame
	_test_migration()
	await _test_ui()
	await _test_campaign()
	await _test_research()
	await _test_layout()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))
	Save.set_save_path_override("")
	Store.set_levels_dir_override("")
	print("CAMPAIGN DONE")
	get_tree().quit()


func _test_migration() -> void:
	var legacy := {"version": 7, "bonus_config": {"degree": 70},
		"completed_missions": ["m01_clear", "m03_kills"],
		"game_states": {"0.0": {"money": 253, "hero_tower_charges": 1, "flow_line": "normal"}}}
	var file := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	var data := Save.load_data()
	var state := Save.load_game_state("0.0", data)
	print("V7 -> ", data.version, " money=", state.money, " config=", state.bonus_config,
		" hero=", state.hero_id, "/", state.hero_level, " charges=", state.hero_tower_charges,
		" xp=", state.shared_xp, " unlocks=", data.unlocked_towers)
	for key in ["hero_id", "pressure", "bonus_config"]:
		var changed := data.duplicate(true)
		changed[key] = {"hero_id": "sniper", "pressure": 2, "bonus_config": {"degree": 0}}[key]
		print("RESUME BLOCK ", key, "=", not Save.has_game_state("0.0", changed))


func _click(point: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		get_viewport().push_input(event, true)


func _test_ui() -> void:
	var menu = load("res://scenes/level_select.tscn").instantiate()
	add_child(menu)
	for i in 4:
		await get_tree().process_frame
	var map = menu._map
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_WHEEL_UP
	event.position = map.size * 0.5
	event.pressed = true
	map._gui_input(event)
	var zoomed: float = map.zoom
	menu._scale_map(-0.25)
	print("MAP square=", map.size, " zoom=", zoomed, " -> ", map.zoom,
		" first=", menu._previous.disabled, " nodes=", map.buttons.size())
	_click(menu._next.get_global_rect().get_center())
	print("MAP page=", map.page, " visible=", map.buttons["0.0"].visible, " last=", menu._next.disabled)
	_click(menu._previous.get_global_rect().get_center())
	_click(map.buttons["0.0"].get_global_rect().get_center())
	for i in 4:
		await get_tree().process_frame
	print("INFO click=", menu._selected_id, " map_hidden=", not menu._map_page.visible,
		" saved=", menu._enter_button.text, " preview=", menu._preview.size)
	for flow in Flow.ORDER:
		menu._flow_buttons[flow].pressed.emit()
		await get_tree().process_frame
		print("BRIEF ", flow, " ", menu._stats_label.text, " ", menu._mission_count.text)
	menu._hero_buttons.sniper.pressed.emit()
	menu._pressure.value = 2
	menu._open_codex()
	var panel = menu._codex._bonus_panel
	panel._degree.value = 100
	panel._sliders.damage_mul.value = -20
	panel._sliders.money.value = 0
	panel._sliders.basic_white.value = 50
	for i in 4:
		await get_tree().process_frame
	print("CODEX embedded=", menu._codex.embedded, " size=", panel.size, " active=", panel._summary.text,
		" scroll=", panel._rows.get_parent().size)
	menu._codex._switch.pressed.emit()
	menu._codex._open_detail("tower", "basic_white")
	menu._codex._close_detail()
	menu._codex._back()
	await get_tree().process_frame
	print("RETURN hero=", menu._save_data.hero_id, " pressure=", menu._save_data.pressure, " ", menu._stats_label.text,
		" ", menu._bonus_summary_label.text, " restore=", menu._restore.visible)
	menu._restore.pressed.emit()
	print("RESTORE ", menu._enter_button.text, " ", menu._save_data.bonus_config)
	menu._go_back()
	print("BACK map=", menu._map_page.visible, " page=", map.page)
	menu.queue_free()
	await get_tree().process_frame


func _test_campaign() -> void:
	var data := Save.reset_all()
	data.settings.sfx_enabled = false
	Save.save_data(data)
	for stage in Levels.level_ids():
		for flow in Flow.ORDER:
			await _play(stage, flow, 0, false)
			await _play(stage, flow, 3, true)
	var final := Save.load_data()
	print("SETTLED missions=", final.completed_missions.size(), "/", Mission.missions().size(),
		" scores=", final.career.best, " states=", final.game_states.size(), " ", Career.summary(final.career))


func _play(stage: String, flow: String, pressure: int, penalty: bool) -> void:
	var data := Save.load_data()
	data.flow_line = flow
	data.pressure = pressure
	data.hero_id = "sniper" if penalty else "blades"
	data.bonus_config.rates = {"damage_mul": -10, "range_mul": -10} if penalty else {}
	Save.save_data(data)
	var game = load("res://scenes/level_%s.tscn" % stage.replace(".", "_")).instantiate()
	add_child(game)
	var before: int = data.completed_missions.size()
	var shot := Projectile.new()
	shot.damage = 100000.0
	shot.damage_reporter = game._on_damage_dealt
	for wave in game._level_cfg.waves.size():
		if flow == "normal":
			_deploy(game)
			if not game._towers.is_empty():
				shot.source_tower = game._towers[0]
		game._on_next_wave_pressed()
		var ticks := 0
		while game._wave_active and ticks < 100:
			game._content._update_spawn_queue(5.0)
			for enemy in game._enemies.duplicate():
				shot._damage_enemy(enemy, 1.0)
			game._content._check_wave_clear()
			ticks += 1
		if wave == 0:
			game._load_game()
	game._content._check_result()
	shot.free()
	var after := Save.load_data()
	var tasks: Array = []
	for m in Mission.missions_for_level(stage, flow):
		if m.id in after.completed_missions and m.id not in data.completed_missions:
			tasks.append(m.name)
	game._mission_tracker.settle(true)
	print("PLAY ", stage, " ", flow, " P", pressure, " waves=", game._wave_index,
		" kills=", game._mission_tracker.stats.enemies_killed, " XP=", game._shared_xp,
		" new=", after.completed_missions.size() - before, " ", tasks,
		" settled_once=", after.career == Save.load_data().career,
		" cleared=", after.cleared_levels.has(stage), " saved=", Save.has_game_state(stage, after))
	game.queue_free()
	await get_tree().process_frame


func _deploy(game: Node) -> void:
	# 在可建造顶面用本局收入部署，覆盖不同塔种、同时在场数量和单塔升级条件。
	for face in game._platform_faces.values():
		if face.normal != Vector3i.UP:
			continue
		if game._towers.size() >= 6:
			break
		var tid := "crimson" if game.level_id == "0.1" and game._towers.is_empty() else "basic_white"
		if game._money < game._build_price(tid):
			break
		var delta: Vector3i = face.voxel - face.origin
		var anchor := Vector2i(delta.x, delta.z)
		if game._is_valid_anchor(anchor, 0, tid, [], face.normal, face.origin):
			game._selected_tower_id = tid
			game._place_tower(anchor, 0, {}, [], face.normal, face.origin)


func _test_research() -> void:
	var panel = load("res://scripts/bonus_panel.gd").new()
	add_child(panel)
	var data := Save.load_data()
	data.flow_line = "normal"
	data.bonus_config.rates = {}
	Save.save_data(data)
	panel.refresh()
	var original := Save.get_effective_bonus()
	panel._upgrade("money")
	panel._upgrade("range_mul")
	panel._upgrade("hero_damage_mul")
	var researched := Save.load_data()
	var bonus := Save.get_effective_bonus(researched)
	print("RESEARCH ", researched.career.research, " ", Career.summary(researched.career),
		" delta=", [bonus.player.money - original.player.money, bonus.tower.range_mul - original.tower.range_mul,
		bonus.player.hero_damage_mul - original.player.hero_damage_mul])
	var base := Mission.tower_bonus(bonus, "basic_white")
	panel._sliders.basic_white.value = 0
	var off := Save.get_effective_bonus()
	print("UNIQUE full=", base, " off=", Mission.tower_bonus(off, "basic_white"),
		" other_unchanged=", Mission.tower_bonus(bonus, "azure") == Mission.tower_bonus(off, "azure"))
	var hard := Mission.get_mission("normal_0.0_pressure")
	var reduced := Mission.get_mission("normal_0.0_reduced")
	var stats := {"victory": true, "pressure": 1}
	var pressure_results := []
	for pressure in 4:
		stats.pressure = pressure
		pressure_results.append(Mission.evaluate(hard, stats))
	var reduced_results := []
	panel._sliders.damage_mul.value = -20
	for pct in [0, 40, 50, 100]:
		panel._degree.value = pct
		stats["tower"] = Save.get_effective_bonus().tower
		reduced_results.append(Mission.evaluate(reduced, stats))
	stats.victory = false
	print("GATES P0..3=", pressure_results, " dmg 0/-8/-10/-20=", reduced_results,
		" loss=", [Mission.evaluate(hard, stats), Mission.evaluate(reduced, stats)])
	panel._degree.value = 0
	print("MASTER off=", Mission.describe_bonuses(Save.get_effective_bonus()))
	panel._reset()
	var limited := Career.normalize({}, [], [])
	print("RESEARCH no_materials=", Career.upgrade(limited, "money"))
	print("BEST replay=", Career.award(researched.career, "0.2", "incremental", 0, false))
	panel.queue_free()
	await get_tree().process_frame


func _test_layout() -> void:
	# 全部任务和加成可见时，逐个核对各滚动区的内容宽度、按钮边界和卡片间距。
	var menu = load("res://scenes/level_select.tscn").instantiate()
	add_child(menu)
	for stage in Levels.level_ids():
		menu._select_level(stage)
		for flow in Flow.ORDER:
			menu._set_choice("flow_line", flow)
			for i in 4:
				await get_tree().process_frame
			var cards: VBoxContainer = menu._mission_list
			var gap := INF
			var end := -8.0
			for card in cards.get_children():
				gap = minf(gap, card.position.y - end)
				end = card.position.y + card.size.y
			var scroll: ScrollContainer = cards.get_parent()
			print("LAYOUT ", stage, "/", flow, " gap=", gap,
				" overflow_x=", maxf(0, cards.size.x - scroll.size.x),
				" info_in_view=", menu.get_global_rect().encloses(menu._info.get_global_rect()),
				" enter_in_view=", menu.get_global_rect().encloses(menu._enter_button.get_global_rect()))
	menu.queue_free()
	await get_tree().process_frame
