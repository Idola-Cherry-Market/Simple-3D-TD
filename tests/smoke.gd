extends Node
## 无头玩法冒烟测试：逐关跑通放塔、开波、弹道命中、升级、角色切换、出售、存档与设置。
## 只用于回归检测崩溃/脚本异常，不写死任何数值、文案或结构断言。
## 运行：Godot_v4.8-stable_win64.exe --headless --path . res://tests/smoke.tscn

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const VoxelOps := preload("res://scripts/voxel_ops.gd")
const TEST_SAVE_PATH := "user://lspt_save_test.json"

var _level: Node


func _ready() -> void:
	await get_tree().process_frame
	# 独立测试存档，避免冒烟测试清空玩家的真实存档与设置。
	SaveManager.set_save_path_override(TEST_SAVE_PATH)
	CustomLevelStore.set_levels_dir_override(ProjectSettings.globalize_path("user://lspt_smoke_levels"))
	_remove_file(TEST_SAVE_PATH)
	SaveManager.reset_all()
	Engine.time_scale = 4.0
	_test_rules()
	_test_save_migration()
	await _test_missions_and_preview()
	await _test_tower_visual()
	await _test_experience()
	await _test_codex()
	await _test_settings()
	await _test_custom_placement()
	for level_id in LevelData.level_ids():
		await _test_level(level_id)
	await _test_degree_effect()
	await _test_flow_lines()
	Engine.time_scale = 1.0
	_remove_file(TEST_SAVE_PATH)
	SaveManager.set_save_path_override("")
	CustomLevelStore.set_levels_dir_override("")
	# 自制关卡 1.2：斜坡端点保留精确棱边坐标，敌人折线可连续从斜坡走上高台平面路
	var c12 := CustomLevelStore.load_cfg("custom_1_2")
	var c12_chain := PathMarkers.build_enemy_polyline(c12.get("markers", []))
	var c12_clipped := PathMarkers.clip_polyline_outside_solids(c12_chain,
		VoxelOps.voxels_from_boxes(c12.get("ground", [])))
	print("RAMP_TO_PLANE chain=", c12_chain.size(), " clipped=", c12_clipped.size(),
		" last=", c12_clipped[c12_clipped.size() - 1] if not c12_clipped.is_empty() else Vector3.ZERO)
	for i in 4:
		await get_tree().process_frame
	print("SMOKE TEST PASSED")
	get_tree().quit()


func _remove_file(path: String) -> void:
	var dir := DirAccess.open(path.get_base_dir())
	if dir != null and FileAccess.file_exists(path):
		dir.remove(path.get_file())


func _empty_enemies() -> Array[Node3D]:
	return []


func _test_rules() -> void:
	var gd = load("res://scripts/game_data.gd")
	var enemy_script = load("res://scripts/enemy.gd")
	var tower_script = load("res://scripts/tower.gd")
	var enemy_cfg: Dictionary = gd.build_enemies()
	for enemy_id in gd.ENEMY_ORDER:
		var e = enemy_script.new()
		e.setup(enemy_cfg[enemy_id], null)
		e._build_visual()
		e.take_damage(20.0, {"white": 1.0})
		e.take_damage(20.0, {"red": 1.0}, {"triangle": 0.5})
		e.free()

	var t = tower_script.new()
	get_tree().root.add_child(t)
	t.setup(Vector2i(2, 4), gd.U, 0, "basic_white", self, Callable(self, "_empty_enemies"), Callable())
	t.upgrade_route(0)
	t.upgrade_route(0)
	t.set_route_role(0, "sub")
	t.set_route_role(0, "side")
	t.queue_free()
	await get_tree().process_frame


func _test_save_migration() -> void:
	## 旧版本（v1）存档应能迁移并清洗，不因异常字段崩溃。
	var raw := {
		"version": 1,
		"cleared_levels": ["0.0", "0.0", "9.9"],
		"codex_towers": ["basic_white", "removed_tower", "basic_white"],
		"codex_enemies": {
			"basic_white": {"seen": 3, "killed": 2},
			"removed_enemy": {"seen": 1, "killed": 0}
		},
		"settings": {"master_volume": "bad", "sfx_enabled": false, "unknown_option": true},
		"game_states": {
			"0.0": {
				"money": 321.0, "lives": 4.0, "wave_index": 2.0, "speed_index": 7.0,
				"towers": [
					{"tower_id": "removed_tower", "anchor": [2, 4]},
					{
						"tower_id": "basic_white", "anchor": [2.0, 4.0], "orientation": 11,
						"route_levels": [9, 7, -2, 1],
						"route_roles": ["main", "sub", "side", "side"],
						"total_invested": 150.0, "damage_dealt": 42.0
					}
				]
			}
		}
	}
	var file := FileAccess.open(SaveManager.get_save_path(), FileAccess.WRITE)
	file.store_string(JSON.stringify(raw))
	file.close()
	SaveManager.load_data()
	SaveManager.load_game_state("0.0")


func _test_missions_and_preview() -> void:
	var mission_script = load("res://scripts/mission_data.gd")
	var sample := ["m01_clear", "m02_no_leak", "m03_kills", "m21_clear"]
	for degree in [0, 50, 100]:
		var bonus: Dictionary = mission_script.aggregate(sample, degree)
		print("MISSION_BONUS degree=", degree, " player=", bonus["player"],
			" tower=", bonus["tower"], " unlocks=", bonus["unlock_towers"])
	var result := SaveManager.complete_missions(["m01_clear", "m03_kills"])
	print("MISSION_COMPLETE ", result, " saved=", SaveManager.load_data()["completed_missions"])
	SaveManager.set_bonus_degree(70)
	print("BONUS_DEGREE ", SaveManager.get_bonus_degree(),
		" effective=", SaveManager.get_effective_bonus()["player"])
	SaveManager.set_bonus_degree(100)

	var select = load("res://scenes/level_select.tscn").instantiate()
	get_tree().root.add_child(select)
	await get_tree().process_frame
	for level_id in LevelData.level_ids():
		select._select_level(level_id)
		await get_tree().process_frame
		print("LEVEL_PREVIEW ", level_id, " missions=", select._mission_list.get_child_count(),
			" stats=", select._stats_label.text)
	select._open_codex()
	select._codex._bonus_panel._degree.value = 60
	select._codex._back()
	await get_tree().process_frame
	print("LEVEL_PREVIEW_DEGREE ", SaveManager.get_bonus_degree(), " ", select._bonus_summary_label.text)
	var right_children: Array = []
	for child in select._preview.get_parent().get_parent().get_parent().get_children():
		right_children.append(child.get_size())
	print("LEVEL_PREVIEW_LAYOUT root=", select.get_size(), " preview=", select._preview.get_size(),
		" missions=", select._mission_list.get_size(),
		" scroll=", select._mission_list.get_parent().get_size(),
		" right_children=", right_children,
		" pressure=", select._pressure.get_size())
	select.queue_free()
	await get_tree().process_frame
	SaveManager.set_bonus_degree(100)
	SaveManager.unlock_towers(GameData.TOWER_ORDER)


func _test_tower_visual() -> void:
	var gd = load("res://scripts/game_data.gd")
	var pattern = load("res://scripts/tower_pattern.gd")
	var tower_script = load("res://scripts/tower.gd")
	var towers_cfg: Dictionary = gd.build_towers()
	for tid in gd.TOWER_ORDER:
		var spec: Dictionary = towers_cfg[tid]
		pattern.initial_color(spec)
		pattern.get_face_texture(spec)
	var t = tower_script.new()
	get_tree().root.add_child(t)
	t.setup(Vector2i(2, 4), gd.U, 0, "basic_white", self, Callable(self, "_empty_enemies"), Callable())
	var counts: Array[int] = []
	for k in range(1, 5):
		counts.append(t.get_muzzle_candidates(k).size())
	print("TOWER_MUZZLE_CANDIDATES 1x1=", counts,
		" default=", t.get_target_strategy_name(), "/", t.get_muzzle_name())
	for s in range(5):
		t.set_target_strategy(s)
		t.set_muzzle_kind(s)
		t.get_muzzle_position(Vector3(100.0, 0.0, 0.0))
	t.set_target_strategy(0)
	t.set_muzzle_kind(0)
	t.queue_free()
	# 棱镜塔的四个方块体心和对应发弹点都应贴合各自的占格，含反向与换轴视角。
	var cases := 0
	var max_error := 0.0
	for normal in [Vector3i.UP, Vector3i.DOWN, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		var tangents := GameData.face_tangents(normal)
		for axes in [[Vector2i.RIGHT, Vector2i.DOWN], [Vector2i.UP, Vector2i.LEFT]]:
			var prism = tower_script.new()
			add_child(prism)
			prism.setup(Vector2i(2, 4), GameData.U, 0, "prism", self, Callable(self, "_empty_enemies"),
				Callable(), null, axes, normal, Vector3i.ZERO)
			var cells: Array = prism.get_occupied_cells()
			var points: Array = prism.get_muzzle_candidates_world(prism.MUZZLE_CELL_CENTER)
			var center := Vector3.ZERO
			for i in cells.size():
				var voxel: Vector3i = tangents[0] * cells[i].x + tangents[1] * cells[i].y
				var expected := GameData.face_center(voxel, normal) + Vector3(normal) * GameData.U * 0.5
				center += expected
				max_error = maxf(max_error, expected.distance_to(points[i]))
				max_error = maxf(max_error, expected.distance_to(prism._visual_root.get_child(i).global_position))
			max_error = maxf(max_error, prism.get_center().distance_to(center / cells.size()))
			cases += 1
			prism.free()
	print("TOWER_SURFACES cases=", cases, " max_error=", max_error)
	await get_tree().process_frame


func _test_experience() -> void:
	var tower_script = load("res://scripts/tower.gd")
	var t = tower_script.new()
	get_tree().root.add_child(t)
	t.setup(Vector2i(2, 4), LevelData.U, 0, "basic_white", self, Callable(self, "_empty_enemies"), Callable())
	t.add_damage_dealt(25.0)
	t.add_damage_dealt(75.0)
	t.damage_dealt = 130.0
	t.sync_experience()
	t.upgrade_route(0)
	t.queue_free()
	await get_tree().process_frame


func _test_codex() -> void:
	var codex = load("res://scenes/codex.tscn").instantiate()
	get_tree().root.add_child(codex)
	await get_tree().process_frame
	var icons: Array = []
	_collect_icons(codex, icons)
	codex._detail_lines("tower", load("res://scripts/game_data.gd").build_towers()["basic_white"], {})
	codex._open_detail("tower", "basic_white")
	codex._close_detail()
	codex.queue_free()
	await get_tree().process_frame


func _test_settings() -> void:
	var page = load("res://scenes/settings.tscn").instantiate()
	get_tree().root.add_child(page)
	await get_tree().process_frame
	var save_btn = _find_button_with_text(page, "保存设置")
	var checks: Array = []
	_collect_check_buttons(page, checks)
	if save_btn != null and not checks.is_empty():
		checks[0].button_pressed = not checks[0].button_pressed
		save_btn.pressed.emit()
		checks[0].button_pressed = not checks[0].button_pressed
		save_btn.pressed.emit()
	page.queue_free()
	await get_tree().process_frame


func _test_level(level_id: String) -> void:
	get_tree().root.msaa_3d = Viewport.MSAA_DISABLED
	var scene: PackedScene = load("res://scenes/level_%s.tscn" % level_id.replace(".", "_"))
	_level = scene.instantiate()
	get_tree().root.add_child(_level)
	await get_tree().process_frame
	await get_tree().process_frame

	var cfg: Dictionary = LevelData.get_level(level_id)
	var pv = _level._player_view
	var spawn_pos: Vector3 = pv.position
	pv.apply_movement(Vector3(1.0, 0.0, 0.0), 10000.0)
	pv.position = spawn_pos
	pv.apply_movement(Vector3(-1.0, 0.0, 0.0), 10000.0)
	pv.position = spawn_pos
	pv.apply_movement(Vector3(0.0, 1.0, 0.0), 10000.0)
	pv.position = spawn_pos
	pv.apply_movement(Vector3(0.0, -1.0, 0.0), 10000.0)
	pv.position = spawn_pos
	pv.apply_movement(Vector3(0.0, 0.0, 1.0), 10000.0)
	pv.position = spawn_pos
	pv.apply_movement(Vector3(0.0, 0.0, -1.0), 10000.0)
	pv.position = spawn_pos
	pv.yaw += 0.5
	pv.pitch = deg_to_rad(-20.0)
	pv._update_camera()
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	pv._unhandled_input(wheel_up)
	var wheel_down_shift := InputEventMouseButton.new()
	wheel_down_shift.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down_shift.pressed = true
	wheel_down_shift.shift_pressed = true
	pv._unhandled_input(wheel_down_shift)
	pv.yaw = 0.0
	pv.pitch = 0.0
	pv._update_camera()

	var top_cells: Array[Vector2i] = []
	var tangents: Array[Vector3i] = GameData.face_tangents(Vector3i(0, 1, 0))
	for entry in _level._platform_faces.values():
		if entry["normal"] != Vector3i(0, 1, 0):
			continue
		var offset: Vector3i = entry["voxel"] - entry["origin"]
		top_cells.append(Vector2i(
			offset.x * tangents[0].x + offset.y * tangents[0].y + offset.z * tangents[0].z,
			offset.x * tangents[1].x + offset.y * tangents[1].y + offset.z * tangents[1].z))
	var clicked: Vector2i = top_cells[0]
	var basis: Array = _level._view_placement_basis(clicked)
	_level._selected_tower_id = "basic_white"
	_level._money = 1200
	_level._clear_preview()
	_level._handle_world_click(_level._screen_pos_of_cell(clicked))
	_level._show_gold_preview(clicked, 0, basis)
	_level._clear_preview()
	_level._place_tower(clicked, 0, {}, basis)

	if top_cells.size() > 4:
		_level._selected_tower_id = "crimson"
		_level._place_tower(top_cells[4], 0)

	_level._on_next_wave_pressed()
	for i in 160:
		await get_tree().process_frame

	var tower = _level._towers[0]
	_level._open_upgrade_panel(tower)
	if _level._upgrade_panel != null:
		var panel_root: Control = _level._upgrade_panel.get_node_or_null("UpgradePanel") as Control
		if panel_root != null:
			var upgrade_grid: GridContainer = _find_by_name(panel_root, "UpgradeGrid") as GridContainer
			var info_btn := _find_by_name(panel_root, "InfoButton") as Button
			if upgrade_grid != null and upgrade_grid.get_child_count() > 0:
				var first_btn: Button = _find_by_name(upgrade_grid.get_child(0), "UpgradeButton0") as Button
				if first_btn != null:
					first_btn.mouse_entered.emit()
					await get_tree().process_frame
					first_btn.mouse_exited.emit()
					await get_tree().process_frame
			if info_btn != null:
				info_btn.pressed.emit()
				await get_tree().process_frame
				info_btn.pressed.emit()
				await get_tree().process_frame
			var t_opt := _find_by_name(panel_root, "TargetStrategyOption") as OptionButton
			var d_opt := _find_by_name(panel_root, "FixedDirOption") as OptionButton
			var m_opt := _find_by_name(panel_root, "MuzzleOption") as OptionButton
			var p_opt := _find_by_name(panel_root, "ProjectileTypeOption") as OptionButton
			if t_opt != null and d_opt != null and m_opt != null and p_opt != null:
				t_opt.emit_signal("item_selected", 4)
				d_opt.emit_signal("item_selected", 0)
				m_opt.emit_signal("item_selected", 2)
				p_opt.emit_signal("item_selected", 1)
				await get_tree().process_frame
				print("TOWER_CONFIG_UI ", tower.get_target_strategy_name(), " ",
					tower.get_fixed_dir_name(), " / ", tower.get_muzzle_name(),
					" / ", tower.get_projectile_name())
				m_opt.emit_signal("item_selected", 4)
				var glow_node: Node = tower.get_node_or_null("MuzzleGlow")
				var glow_n: int = glow_node.get_child_count() if glow_node != null else 0
				var pts: Array[Vector3] = tower.get_muzzle_candidates_world(4)
				if not pts.is_empty():
					tower.pick_muzzle_point(pts[0] + Vector3(0.0, 0.0, -20.0), Vector3(0.0, 0.0, 1.0))
				print("TOWER_MUZZLE_PICK glow=", glow_n, " index=", tower.muzzle_point_index,
					" active=", tower.is_muzzle_pick_active())
				tower.set_muzzle_kind(0)
				p_opt.emit_signal("item_selected", 0)
	_level._on_upgrade_pressed(tower, 0)
	_level._on_role_cycle_pressed(tower, 0)
	_level._close_upgrade_panel()
	_level._select_placed_tower(tower)
	_level._update_range_shape()

	if top_cells.size() > 8:
		_level._selected_tower_id = "azure"
		_level._place_tower(top_cells[8], 0)
	for spec_id in ["purple_splitter", "yellow_flyer", "healer_duo", "white_stealth", "boss_prism", "green_runner"]:
		_level._spawn_enemy(spec_id)
	await get_tree().process_frame
	if not _level._enemies.is_empty():
		var cam_basis: Basis = _level._camera.global_transform.basis.orthonormalized()
		var bar = _level._enemies[0].get_node_or_null("HealthBarRoot")
		if bar != null:
			var bb: Basis = (bar as Node3D).global_transform.basis.orthonormalized()
			var fill := (bar as Node3D).get_node_or_null("HpBarFill") as MeshInstance3D
			var plane_normal := Vector3.UP
			var plane_width := Vector3.RIGHT
			var plane_height := Vector3.BACK
			if fill != null:
				var fb: Basis = fill.global_transform.basis.orthonormalized()
				plane_normal = fb * Vector3.UP
				plane_width = fb * Vector3.RIGHT
				plane_height = fb * Vector3.BACK
			print("HEALTH_BAR_ALIGN ", level_id,
				" rootX=", snappedf(bb.x.dot(cam_basis.x), 0.001),
				" rootY=", snappedf(bb.y.dot(cam_basis.y), 0.001),
				" rootZ=", snappedf(bb.z.dot(cam_basis.z), 0.001),
				" planeNormal=", snappedf(plane_normal.dot(cam_basis.z), 0.001),
				" planeWidth=", snappedf(plane_width.dot(cam_basis.x), 0.001),
				" planeHeight=", snappedf(absf(plane_height.dot(cam_basis.y)), 0.001))
	_level._on_next_wave_pressed()
	for i in 120:
		await get_tree().process_frame

	# 四类弹道在真实关卡流程中运行：追踪 / 瞬间 / 穿透 / 持续（只跑流程不写断言）
	var proj_script = load("res://scripts/projectile.gd")
	var provider := Callable(_level, "_get_enemies")
	for ptype in range(4):
		for enemy in _level._enemies:
			var proj = proj_script.new()
			proj.projectile_type = ptype
			proj.damage = 5.0
			proj.speed = 20.0 * LevelData.U
			proj.max_range = 12.0 * LevelData.U
			proj.behaviors = {"pierce": 1, "splash": 2.0 * LevelData.U}
			_level.add_child(proj)
			proj.launch(Vector3(0.0, 15.0, 0.0), enemy, provider)
	for i in 20:
		await get_tree().process_frame
	print("PROJECTILE_TYPES ", proj_script.TYPE_NAMES)

	# 英雄普通攻击、两项技能、冷却与英雄塔部署（只跑流程，不写断言）
	var hero: Node = _level._hero
	hero.restore(hero.hero_id, 10)
	hero.basic_attack()
	for s in range(2):
		hero.use_skill(s)
	var key_j := InputEventKey.new()
	key_j.keycode = KEY_J
	key_j.pressed = true
	_level._unhandled_input(key_j)
	for s in range(2):
		var key_s := InputEventKey.new()
		key_s.keycode = KEY_1 + s
		key_s.pressed = true
		_level._unhandled_input(key_s)
	print("HERO_STATE ", hero.describe(), " damage_mul=", hero.damage_mul)
	_level._money = maxi(_level._money, _level._build_price(GameData.HERO_TOWER_ID))
	_level._hero_tower_charges = 1
	var key_h := InputEventKey.new()
	key_h.keycode = KEY_H
	key_h.pressed = true
	_level._unhandled_input(key_h)
	var hero_cell: Vector2i = top_cells[6] if top_cells.size() > 6 else clicked
	var hero_basis: Array = _level._view_placement_basis(hero_cell)
	_level._place_tower(hero_cell, 0, {}, hero_basis)
	print("HERO_TOWER charges=", _level._hero_tower_charges,
		" towers=", _level._towers.size(),
		" damage=", _level._towers[_level._towers.size() - 1].get_damage(),
		" price=", _level._towers[_level._towers.size() - 1].get_build_price())
	_level._unhandled_input(key_h)
	_level._clear_preview()
	_level._selected_tower_id = ""
	_level._grant_hero_tower_charge()

	_level._on_sell_pressed(tower)
	if not _level._towers.is_empty():
		var keep = _level._towers[_level._towers.size() - 1]
		keep.set_target_strategy(2)
		keep.set_fixed_dir_index(1)
		keep.set_muzzle_kind(3)
		keep.set_projectile_type(2)
		print("TOWER_CONFIG_SAVE ", keep.get_target_strategy_name(), " / ", keep.get_muzzle_name(),
			" / ", keep.get_projectile_name())
	_level._save_game()
	_level._money = 0
	_level._lives = 1
	if not _level._towers.is_empty():
		_level._towers[0].queue_free()
		_level._towers.pop_front()
	_level._load_game()
	print("HERO_TOWER_RESTORE charges=", _level._hero_tower_charges)
	for rt in _level._towers:
		if int(rt.target_strategy) != 0 or int(rt.muzzle_kind) != 0 or int(rt.projectile_type) != 0:
			print("TOWER_CONFIG_RESTORE ", rt.get_target_strategy_name(), " ",
				rt.get_fixed_dir_name(), " / ", rt.get_muzzle_name(),
				" / ", rt.get_projectile_name())
	# 任务结算与塔解锁门控（只跑流程，不写断言）
	_level._save_data["unlocked_towers"] = ["basic_white"]
	_level._selected_tower_id = "prism"
	_level._place_tower(clicked, 0, {}, basis)
	_level._selected_tower_id = ""
	var tracker: Node = _level._mission_tracker
	tracker.stats["enemies_killed"] = 25
	tracker.stats["total_damage"] = 2000.0
	tracker.stats["peak_towers"] = 3
	tracker.stats["tower_ids_used"] = ["basic_white", "crimson", "azure"]
	tracker.stats["lives_lost"] = 0
	var settlement: Dictionary = tracker.settle(true)
	_level._ui.finish_game_ui("胜利：守住了全部波次", true, settlement)
	_level._save_data = SaveManager.load_data()
	print("MISSION_SETTLE ", level_id, " new=", settlement["new_missions"].size(),
		" towers=", settlement["new_towers"],
		" saved=", SaveManager.load_data()["completed_missions"],
		" bonus_degree=", _level._bonus["degree"])
	_level.queue_free()
	await get_tree().process_frame


func _test_custom_placement() -> void:
	# 试玩用首关的 10×10 地形，保留一条内置关卡的待加载记录。
	SaveManager.save_game_state("0.0", {"money": 321, "flow_line": "normal"})
	SaveManager.request_load("0.0")
	var before := FileAccess.get_file_as_string(TEST_SAVE_PATH)
	var cfg := LevelData.get_level("0.0")
	cfg["id"] = "placement_smoke"
	CustomLevelStore.request_play(cfg)
	var level: Node = load("res://scenes/custom_level.tscn").instantiate()
	get_tree().root.add_child(level)
	var camera: Camera3D = level._camera
	camera.global_position = Vector3(75, 200, 75)
	camera.look_at(Vector3(75, 0, 75), Vector3.FORWARD)
	level._money = 1200
	level._on_tower_icon_pressed("prism")
	var edge: Vector2 = level._screen_pos_of_surface_cell(Vector2i(9, 9), Vector3i.ZERO, Vector3i.UP)
	level._handle_world_click(edge)
	var anchor: Vector2i = level._preview_anchor
	for key in [KEY_R, KEY_M]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = true
		level._unhandled_input(event)
	print("PLACEMENT_EDGE anchor=", anchor, " stage=", level._preview_stage,
		" stable=", anchor == level._preview_anchor, " orientation=", level._preview_orientation)
	level._handle_world_click(edge)
	level._on_tower_icon_pressed("basic_white")
	level._handle_world_click(edge)
	print("PLACEMENT_OCCUPIED towers=", level._towers.size(), " cells=", level._occupied_cells.size(),
		" fallback=", level._preview_stage == 1 and (level._preview_anchor != Vector2i(9, 9)
			or level._preview_surface_normal != Vector3i.UP))
	level._on_tower_icon_pressed("crimson")
	print("PLACEMENT_SWITCH stage=", level._preview_stage)
	var counts: Dictionary = level._save_data["codex_enemies"].get("basic_white", {}).duplicate()
	level._spawn_enemy("basic_white")
	level._enemies[0].take_damage(100000.0, {"white": 1.0})
	level._wave_index = level._level_cfg["waves"].size()
	level._content._check_result()
	var updated: Dictionary = level._save_data["codex_enemies"]["basic_white"]
	print("CUSTOM_SETTLE finished=", level._game_over,
		" seen_delta=", updated["seen"] - counts.get("seen", 0),
		" killed_delta=", updated["killed"] - counts.get("killed", 0))
	level.queue_free()
	await get_tree().process_frame
	print("CUSTOM_SAVE unchanged=", before == FileAccess.get_file_as_string(TEST_SAVE_PATH),
		" pending=", SaveManager.consume_pending_load())


func _test_degree_effect() -> void:
	## 验证进关前加成启用程度对初始生命/金钱、塔伤害与建造价格的实际影响（不写断言）。
	var mission_script = load("res://scripts/mission_data.gd")
	SaveManager.complete_missions(mission_script.mission_ids())
	var scene: PackedScene = load("res://scenes/level_0_0.tscn")
	for degree in [0, 50, 100]:
		SaveManager.set_bonus_degree(int(degree))
		var lvl = scene.instantiate()
		get_tree().root.add_child(lvl)
		await get_tree().process_frame
		var top_cells: Array[Vector2i] = []
		var tangents: Array[Vector3i] = GameData.face_tangents(Vector3i(0, 1, 0))
		for entry in lvl._platform_faces.values():
			if entry["normal"] != Vector3i(0, 1, 0):
				continue
			var offset: Vector3i = entry["voxel"] - entry["origin"]
			top_cells.append(Vector2i(
				offset.x * tangents[0].x + offset.y * tangents[0].y + offset.z * tangents[0].z,
				offset.x * tangents[1].x + offset.y * tangents[1].y + offset.z * tangents[1].z))
		var clicked: Vector2i = top_cells[0]
		var basis: Array = lvl._view_placement_basis(clicked)
		lvl._selected_tower_id = "basic_white"
		lvl._place_tower(clicked, 0, {}, basis)
		var tower = lvl._towers[0]
		print("DEGREE_EFFECT ", degree, " lives=", lvl._lives, " money=", lvl._money,
			" damage=", tower.get_damage(), " build_price=", tower.get_build_price(),
			" hero_mul=", lvl._hero.damage_mul, " bonus=", lvl._bonus["player"])
		lvl.queue_free()
		await get_tree().process_frame
	SaveManager.set_bonus_degree(100)


func _test_flow_lines() -> void:
	## 验证三条流程线的加成禁用、敌人属性倍率与存档记录（不写断言）。
	var flow_script = load("res://scripts/flow_lines.gd")
	SaveManager.set_bonus_degree(100)
	for fid in flow_script.ORDER:
		var flow_id := str(fid)
		SaveManager.set_flow_line(flow_id)
		var data := SaveManager.load_data()
		var bonus := SaveManager.get_effective_bonus(data)
		print("FLOW_LINE id=", flow_id, " name=", flow_script.name_of(flow_id),
			" stored=", SaveManager.get_flow_line(data),
			" degree=", SaveManager.get_effective_degree(data),
			" bonus_lives=", bonus["player"]["lives"],
			" mul_r1=", flow_script.enemy_stat_multiplier(flow_id, 1),
			" mul_r2=", flow_script.enemy_stat_multiplier(flow_id, 2),
			" mul_r6=", flow_script.enemy_stat_multiplier(flow_id, 6),
			" mul_r21=", flow_script.enemy_stat_multiplier(flow_id, 21))
	SaveManager.set_flow_line("incremental")
	var scene: PackedScene = load("res://scenes/level_0_0.tscn")
	var lvl = scene.instantiate()
	get_tree().root.add_child(lvl)
	await get_tree().process_frame
	lvl._wave_index = 6
	lvl._update_hud()
	lvl._content._spawn_enemy("blue_shield")
	var spawned = lvl._enemies[lvl._enemies.size() - 1]
	print("FLOW_ENEMY health=", spawned.max_health, " shield=", spawned.max_shield,
		" flow_hud=", lvl._ui._bonus_label.text)
	lvl.queue_free()
	await get_tree().process_frame
	var same_line := SaveManager.has_game_state("0.0")
	SaveManager.set_flow_line("challenge")
	var other_line := SaveManager.has_game_state("0.0")
	var other_continue := SaveManager.latest_game_state()
	SaveManager.set_flow_line("incremental")
	print("FLOW_SAVE same=", same_line, " other=", other_line,
		" continue_hidden=", other_continue.is_empty(), " restored=", SaveManager.latest_game_state())
	SaveManager.set_flow_line("normal")


func _collect_icons(node: Node, out: Array) -> void:
	for child in node.get_children():
		var scr = child.get_script()
		if scr != null and str(scr.resource_path).ends_with("codex_icon.gd"):
			out.append(child)
		else:
			_collect_icons(child, out)


func _collect_check_buttons(node: Node, out: Array) -> void:
	if node is CheckButton:
		out.append(node)
	for child in node.get_children():
		_collect_check_buttons(child, out)


func _find_button_with_text(node: Node, text: String):
	if node is Button and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found = _find_button_with_text(child, text)
		if found != null:
			return found
	return null


func _find_by_name(node: Node, target: String) -> Node:
	if node.name == target:
		return node
	for child in node.get_children():
		var found := _find_by_name(child, target)
		if found != null:
			return found
	return null
