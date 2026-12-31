class_name LevelEngine
extends Node3D
## 关卡主控制器：持有共享状态与四个独立模块（公共元素 / UI / 内容 / 存档），
## 负责放塔交互、占位管理、经济与模块间协调。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const LevelWorld := preload("res://scripts/level_world.gd")
const LevelUI := preload("res://scripts/level_ui.gd")
const LevelContent := preload("res://scripts/level_content.gd")
const LevelSave := preload("res://scripts/level_save.gd")
const SoundPlayer := preload("res://scripts/sound_player.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const Tower := preload("res://scripts/tower.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const MissionTracker := preload("res://scripts/mission_tracker.gd")
const HeroRoster := preload("res://scripts/hero_roster.gd")
const HeroUnit := preload("res://scripts/hero_unit.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")

const U := GameData.U
const BASE_LIVES := 5
const BASE_MONEY := 200
const HERO_TOWER_INITIAL_CHARGES := 2
const HERO_TOWER_MAX_CHARGES := 3
const HERO_TOWER_WAVE_INTERVAL := 2  ## 每 2 个回合（波次）获得 1 次英雄塔部署机会
const SPEED_OPTIONS := [1.0, 2.0, 3.0]
const OUTLINE_GREEN := Color(0.25, 0.95, 0.45)

@export var level_id: String = "0.0"
@export var custom_level_path: String = ""  ## 非空时按自定义关卡运行；"@pending" 从编辑器待试玩配置读取

# 四个独立职责模块
var _world: LevelWorld
var _ui: LevelUI
var _content: LevelContent
var _save: LevelSave

# 关卡共享状态
var _level_cfg: Dictionary = {}
var _tower_specs: Dictionary  # 选定英雄后构建一次，放置预览与价格显示共用。
var _is_custom_level := false
var _save_data: Dictionary = {}
var _flow_line: String = FlowLines.DEFAULT_ID
var _bonus: Dictionary = {}
var _mission_tracker: Node
var _hero: HeroUnit
var _hero_tower_charges := HERO_TOWER_INITIAL_CHARGES
var _shared_xp := 0.0
var _sound: Node
var _lives: int = 5
var _money: int = 200
var _speed_option_index := 0
var _wave_index := 0
var _wave_active := false
var _spawn_queue: Array[Dictionary] = []
var _enemies: Array[Node3D] = []
var _towers: Array[Node3D] = []
var _occupied_cells: Dictionary = {}
var _placed_outlines: Dictionary = {}
var _game_over := false
var _show_range := true
var _show_grid := true
var _selected_tower_id := ""
var _preview_outline: Node3D
var _preview_anchor := Vector2i.ZERO
var _placement_basis: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1)]
var _preview_orientation := 0
var _preview_stage := 0
var _preview_surface_normal := Vector3i(0, 1, 0)
var _preview_surface_origin := Vector3i(0, -1, 0)

# 兼容访问：公共元素与 UI 内部节点仍可从关卡根读取
var _player_view: Node3D:
	get:
		return _world._player_view
var _camera: Camera3D:
	get:
		return _world._camera
var _platform_faces: Dictionary:
	get:
		return _world._platform_faces
var _placed_outlines_root: Node3D:
	get:
		return _world._placed_outlines_root
var _spawn_paths: Array[Path3D]:
	get:
		return _world._spawn_paths
var _spawn_cell_cursor: int:
	get:
		return _world._spawn_cell_cursor
var _upgrade_panel: Control:
	get:
		return _ui._upgrade_panel


func _ready() -> void:
	Engine.max_fps = 60
	Engine.time_scale = 1.0
	LevelData.ground_distance_limit = LevelData.MAX_GROUND_DISTANCE_CELLS
	_is_custom_level = custom_level_path != ""
	if _is_custom_level:
		var custom_cfg: Dictionary = {}
		if custom_level_path == "@pending":
			custom_cfg = CustomLevelStore.take_pending_play()
		else:
			var file := FileAccess.open(custom_level_path, FileAccess.READ)
			if file != null:
				var parsed = JSON.parse_string(file.get_as_text())
				file.close()
				if parsed is Dictionary:
					custom_cfg = CustomLevelStore.parse_cfg(parsed)
		_level_cfg = RoundGroups.apply_to_cfg(
		custom_cfg if not custom_cfg.is_empty() else CustomLevelStore.default_cfg())
		level_id = str(_level_cfg.get("id", "custom"))
	else:
		_level_cfg = RoundGroups.apply_to_cfg(LevelData.get_level(level_id))
	_save_data = SaveManager.load_data()
	DisplaySettings.apply(get_viewport(), _save_data)
	_flow_line = SaveManager.get_flow_line(_save_data)
	if not _is_custom_level:
		FlowLines.configure_waves(_level_cfg, _flow_line, int(_save_data.get("pressure", 0)))
	_bonus = SaveManager.get_effective_bonus(_save_data)
	var settings: Dictionary = _save_data["settings"]
	_show_range = bool(settings.get("show_range", true))
	_show_grid = bool(settings.get("show_grid", true))
	_lives = BASE_LIVES + int(_bonus.get("player", {}).get("lives", 0))
	_money = BASE_MONEY + int(_bonus.get("player", {}).get("money", 0))
	_mission_tracker = MissionTracker.new()
	_mission_tracker.name = "MissionTracker"
	add_child(_mission_tracker)
	_mission_tracker.setup(self, _lives)
	_hero = HeroUnit.new()
	_hero.name = "HeroUnit"
	add_child(_hero)
	_hero.setup(self, float(_bonus.get("player", {}).get("hero_damage_mul", 0.0)),
		str(_save_data.get("hero_id", HeroRoster.DEFAULT_ID)))
	_tower_specs = GameData.build_towers(_hero.hero_id)
	_hero_tower_charges = HERO_TOWER_INITIAL_CHARGES
	_speed_option_index = clampi(int(settings.get("default_speed", 1)) - 1, 0, SPEED_OPTIONS.size() - 1)
	Engine.time_scale = SPEED_OPTIONS[_speed_option_index]

	_sound = SoundPlayer.new()
	_sound.name = "SoundPlayer"
	add_child(_sound)
	_sound.configure(bool(settings.get("sfx_enabled", true)), float(settings.get("master_volume", 0.7)))

	_world = LevelWorld.new()
	_world.name = "LevelWorld"
	add_child(_world)
	_world.setup(self, _show_grid)
	_world.build(_level_cfg)

	_ui = LevelUI.new()
	_ui.name = "LevelUI"
	add_child(_ui)
	_ui.setup(self, _show_range)
	_ui._setup_ui()

	_content = LevelContent.new()
	_content.name = "LevelContent"
	add_child(_content)
	_content.setup(self)

	_save = LevelSave.new()
	_save.name = "LevelSave"
	add_child(_save)
	_save.setup(self)

	if not _is_custom_level and SaveManager.consume_pending_load() == level_id:
		_save.load_game()


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	if _save != null:
		_save.save_game()


func _process(delta: float) -> void:
	_content.update(delta)
	_ui.tick(delta)


func _play(key: String) -> void:
	if _sound != null:
		_sound.play(key)


func _show_notice(text: String) -> void:
	_ui.show_notice(text)


func _update_hud() -> void:
	_ui.update_hud()


func _update_wave_button() -> void:
	_ui.update_wave_button()


func _update_selected_tower_label() -> void:
	_ui.update_selected_tower_label()


func _refresh_upgrade_panel_affordability() -> void:
	_ui.refresh_upgrade_panel_affordability()


func _on_tower_experience_changed(tower: Node3D) -> void:
	if _mission_tracker != null:
		var stats: Dictionary = _mission_tracker.stats
		stats["max_exp_level"] = maxi(int(stats.get("max_exp_level", 0)), tower.get_exp_level())
	_ui.on_tower_experience_changed(tower)


func _on_damage_dealt(amount: float) -> void:
	if _mission_tracker != null:
		_mission_tracker.on_damage_dealt(amount)


func _add_shared_xp(amount: float) -> void:
	_shared_xp = maxf(0.0, _shared_xp + amount)
	_ui.refresh_shared_xp()


func _on_hero_upgrade_pressed() -> void:
	if _game_over:
		return
	if not _hero.try_level_up():
		_show_notice("英雄已满级" if _hero.level_cost() == 0 else "可分配经验不足")
		return
	_play("upgrade")
	var unlocked := HeroRoster.UNLOCK_LEVELS.find(_hero.level)
	_ui.update_hero_hud()
	if unlocked >= 0:
		_show_notice("英雄 Lv.%d · 已解锁 %s" % [_hero.level, _hero.skill_name(unlocked)])
	else:
		_show_notice("英雄升级至 Lv.%d" % _hero.level)
	_save.save_game()


func _build_price(tower_id: String) -> int:
	var bonus := MissionData.tower_bonus(_bonus, tower_id)
	var discount := clampf(float(bonus.get("price_discount", 0.0)), 0.0, 0.4)
	return maxi(1, roundi(float(_tower_specs[tower_id]["price"]) * (1.0 - discount)))


func _enter_hero_tower_mode() -> void:
	## H 键进入/退出英雄塔部署模式。只有确认建造时才扣金币和部署次数。
	if _game_over:
		return
	if _selected_tower_id == GameData.HERO_TOWER_ID:
		_selected_tower_id = ""
		_clear_preview()
		_ui.update_selected_tower_label()
		return
	if _hero_tower_charges <= 0:
		_ui.show_notice("英雄塔部署次数不足，每 %d 波获得 1 次" % HERO_TOWER_WAVE_INTERVAL)
		return
	var price := _build_price(GameData.HERO_TOWER_ID)
	if _money < price:
		_ui.show_notice("部署英雄塔需要 %d 金币" % price)
		return
	_close_upgrade_panel()
	_clear_preview()
	for id in _ui._tower_icons.keys():
		_ui._tower_icons[id].set_selected(false)
	_selected_tower_id = GameData.HERO_TOWER_ID
	_ui.update_selected_tower_label()
	_ui.show_notice("英雄塔部署模式：两次点击同一位置放下（H 取消）")


func _grant_hero_tower_charge() -> void:
	if _hero_tower_charges >= HERO_TOWER_MAX_CHARGES:
		return
	_hero_tower_charges += 1
	_ui.update_hero_hud()
	_show_notice("英雄塔部署次数 +1（按 H 部署，当前 %d）" % _hero_tower_charges)


func _change_money(delta: int) -> void:
	## 金币变化统一入口：刷新 HUD，并在升级面板打开时刷新升级按钮的可购买状态。
	if delta == 0:
		return
	_money += delta
	_ui.update_hud()
	_ui.refresh_upgrade_panel_affordability()


func _on_tower_icon_pressed(tower_id: String) -> void:
	_ui.on_tower_icon_pressed(tower_id)


func _on_next_wave_pressed() -> void:
	_content.on_next_wave_pressed()


func _spawn_enemy(enemy_id: String, start_distance: float = 0.0, path_override: Path3D = null) -> void:
	_content._spawn_enemy(enemy_id, start_distance, path_override)


func _on_speed_pressed() -> void:
	_speed_option_index = (_speed_option_index + 1) % SPEED_OPTIONS.size()
	Engine.time_scale = SPEED_OPTIONS[_speed_option_index]
	_ui.set_speed_button_text(_speed_option_index)


func _save_game(show_notice: bool = false) -> void:
	_save.save_game(show_notice)


func _load_game() -> void:
	_save.load_game()


func _refresh_tower_panel() -> void:
	_ui.refresh_tower_panel()


func _open_upgrade_panel(tower: Node3D) -> void:
	_ui.open_upgrade_panel(tower)


func _close_upgrade_panel() -> void:
	for t in _towers:
		if is_instance_valid(t) and t.has_method("cancel_muzzle_pick"):
			t.cancel_muzzle_pick()
	_ui.close_upgrade_panel()


func _select_placed_tower(tower: Node3D) -> void:
	_ui.select_placed_tower(tower)


func _update_range_shape() -> void:
	_ui.update_range_shape()


func _screen_pos_of_cell(cell: Vector2i) -> Vector2:
	return _world._screen_pos_of_surface_cell(cell, Vector3i(0, -1, 0), Vector3i(0, 1, 0))


func _screen_pos_of_surface_cell(cell: Vector2i, origin: Vector3i, normal: Vector3i) -> Vector2:
	return _world._screen_pos_of_surface_cell(cell, origin, normal)


func _view_placement_basis(around_cell: Vector2i, normal: Vector3i = Vector3i(0, 1, 0), origin: Vector3i = Vector3i(0, -1, 0)) -> Array[Vector2i]:
	return _world._view_placement_basis(around_cell, normal, origin)


func _raycast_terrain_face(origin: Vector3, direction: Vector3) -> Dictionary:
	return _world._raycast_terrain_face(origin, direction)


func _raycast_platform_face(origin: Vector3, direction: Vector3) -> Dictionary:
	return _world._raycast_platform_face(origin, direction)


func _has_line_of_sight(from: Vector3, to: Vector3, ignore_terrain: bool = false) -> bool:
	return _world._has_line_of_sight(from, to, ignore_terrain)


func _get_enemies() -> Array[Node3D]:
	return _enemies


func _on_back_pressed() -> void:
	_ui._on_back_pressed()

func _tower_rect(tower_id: String, orientation: int) -> Vector2i:
	var fp: Array = _tower_specs[tower_id]["footprint"]
	if orientation % 4 == 1 or orientation % 4 == 3:
		return Vector2i(fp[1], fp[0])
	return Vector2i(fp[0], fp[1])


static func _to_grid_axis(raw) -> Vector2i:
	if raw is Vector2i:
		return raw
	if raw is Array and raw.size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i.ZERO


func _basis_of(basis: Array = []) -> Array[Vector2i]:
	if basis.size() >= 2:
		var u := _to_grid_axis(basis[0])
		var v := _to_grid_axis(basis[1])
		if absi(u.x) + absi(u.y) == 1 and absi(v.x) + absi(v.y) == 1 and u.x * v.x + u.y * v.y == 0:
			return [u, v]
	return [Vector2i(1, 0), Vector2i(0, 1)]


func _cells_for(
	tower_id: String,
	anchor: Vector2i,
	orientation: int,
	basis: Array = []
) -> Array[Vector2i]:
	var rect := _tower_rect(tower_id, orientation)
	var b := _basis_of(basis)
	var cells: Array[Vector2i] = []
	for x in rect.x:
		for z in rect.y:
			cells.append(anchor + b[0] * x + b[1] * z)
	return cells


func _is_valid_anchor(
	anchor: Vector2i,
	orientation: int,
	tower_id: String = _selected_tower_id,
	basis: Array = [],
	surface_normal: Vector3i = Vector3i(0, 1, 0),
	surface_origin: Vector3i = Vector3i(0, -1, 0)
) -> bool:
	if tower_id == "":
		return false
	var tangents: Array[Vector3i] = GameData.face_tangents(surface_normal)
	for cell in _cells_for(tower_id, anchor, orientation, basis):
		var voxel := surface_origin + tangents[0] * cell.x + tangents[1] * cell.y
		var key := GameData.face_key(voxel, surface_normal)
		if not _platform_faces.has(key) or _occupied_cells.has(key):
			return false
	return true


func _handle_world_click(mouse_position: Vector2) -> void:
	if _game_over or _world._camera == null:
		return
	var origin := _world._camera.project_ray_origin(mouse_position)
	var direction := _world._camera.project_ray_normal(mouse_position)
	if _selected_tower_id == "":
		var terrain := _world._raycast_terrain_face(origin, direction)
		var clicked: Node3D = null
		if not terrain.is_empty():
			clicked = _get_tower_at(terrain["voxel"], terrain["normal"])
		if clicked != null and is_instance_valid(clicked):
			_open_upgrade_panel(clicked)
		else:
			_ui.close_upgrade_panel()
		return

	var face := _world._raycast_platform_face(origin, direction)
	if face.is_empty():
		# 只有未命中平台时才投影到基准平面，仰视天花板时射线可能永远不经过 y=0。
		var ground_hit = Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)
		if ground_hit == null:
			return
		face = {"local": Vector2i(floori(ground_hit.x / U), floori(ground_hit.z / U)),
			"normal": Vector3i.UP, "origin": Vector3i.DOWN, "hit": ground_hit}
	var placement := _resolve_placement(face["local"], face["normal"], face["origin"], face["hit"])
	if placement.is_empty():
		_ui.show_notice("平台空间不足")
		_clear_preview()
		return
	var anchor: Vector2i = placement["anchor"]
	var basis: Array = placement["basis"]
	var surface_normal: Vector3i = placement["normal"]
	var surface_origin: Vector3i = placement["origin"]
	if _preview_stage == 1 and anchor == _preview_anchor and basis == _placement_basis \
		and surface_normal == _preview_surface_normal and surface_origin == _preview_surface_origin:
		_place_tower(anchor, _preview_orientation, {}, basis, surface_normal, surface_origin)
	else:
		_show_gold_preview(anchor, _preview_orientation, basis, surface_normal, surface_origin)


func _resolve_placement(
	cell: Vector2i, preferred_normal: Vector3i, preferred_origin: Vector3i, hit: Vector3
) -> Dictionary:
	## 点击与旋转共用同一结果，局部格坐标必须和对应平台面的原点、法线及投影轴一起使用。
	var basis := _view_placement_basis(cell, preferred_normal, preferred_origin)
	if _is_valid_anchor(cell, _preview_orientation, _selected_tower_id, basis, preferred_normal, preferred_origin):
		return {"anchor": cell, "normal": preferred_normal, "origin": preferred_origin, "basis": basis}
	var best := {}
	var best_score := INF
	for entry in _platform_faces.values():
		var normal: Vector3i = entry["normal"]
		var origin: Vector3i = entry["origin"]
		var voxel: Vector3i = entry["voxel"]
		var score := hit.distance_to(GameData.face_center(voxel, normal))
		if normal == preferred_normal and origin == preferred_origin:
			score -= 0.001
		if score >= best_score:
			continue
		var tangents: Array[Vector3i] = GameData.face_tangents(normal)
		var offset: Vector3i = voxel - origin
		var candidate := Vector2i(LevelWorld._dot3i(offset, tangents[0]), LevelWorld._dot3i(offset, tangents[1]))
		var axes := _view_placement_basis(candidate, normal, origin)
		if not _is_valid_anchor(candidate, _preview_orientation, _selected_tower_id, axes, normal, origin):
			continue
		best_score = score
		best = {"anchor": candidate, "normal": normal, "origin": origin, "basis": axes}
	return best


func _get_tower_at(voxel: Vector3i, normal: Vector3i) -> Node3D:
	return _occupied_cells.get(GameData.face_key(voxel, normal), null)


func _show_gold_preview(
	anchor: Vector2i,
	orientation: int,
	basis: Array = [],
	surface_normal: Vector3i = Vector3i(0, 1, 0),
	surface_origin: Vector3i = Vector3i(0, -1, 0)
) -> void:
	_clear_preview()
	var b := _basis_of(basis)
	_placement_basis = b
	_preview_anchor = anchor
	_preview_surface_normal = surface_normal
	_preview_surface_origin = surface_origin
	_preview_stage = 1
	var cells := _cells_for(_selected_tower_id, anchor, orientation, b)
	var height_cells := int(_tower_specs[_selected_tower_id]["height"])
	_preview_outline = _world._create_preview_outlines(
		cells, anchor, height_cells, surface_origin, surface_normal)
	add_child(_preview_outline)


func _clear_preview() -> void:
	_preview_stage = 0
	if _preview_outline != null:
		_preview_outline.queue_free()
		_preview_outline = null


func _refresh_preview() -> void:
	if _preview_stage != 1:
		return
	var tangents := GameData.face_tangents(_preview_surface_normal)
	var voxel := _preview_surface_origin + tangents[0] * _preview_anchor.x + tangents[1] * _preview_anchor.y
	var placement := _resolve_placement(_preview_anchor, _preview_surface_normal,
		_preview_surface_origin, GameData.face_center(voxel, _preview_surface_normal))
	if placement.is_empty():
		_clear_preview()
		return
	_show_gold_preview(placement["anchor"], _preview_orientation, placement["basis"],
		placement["normal"], placement["origin"])


func _place_tower(
	anchor: Vector2i,
	orientation: int,
	preset: Dictionary = {},
	basis: Array = [],
	surface_normal: Vector3i = Vector3i(0, 1, 0),
	surface_origin: Vector3i = Vector3i(0, -1, 0)
) -> void:
	var tower_id: String = str(preset.get("tower_id", _selected_tower_id))
	if not _tower_specs.has(tower_id):
		push_warning("未知塔 id：%s，已回退为基础白塔" % tower_id)
		tower_id = "basic_white"
	var is_hero_tower := tower_id == GameData.HERO_TOWER_ID
	var restoring := not preset.is_empty()
	if not restoring and is_hero_tower and _hero_tower_charges <= 0:
		_ui.show_notice("英雄塔部署次数不足，每 %d 波获得 1 次" % HERO_TOWER_WAVE_INTERVAL)
		return
	if not restoring and not is_hero_tower:
		var unlocked: Array = _save_data.get("unlocked_towers", [MissionData.DEFAULT_TOWER])
		if not unlocked.has(tower_id):
			_ui.show_notice("该塔尚未解锁：" + MissionData.unlock_hint(tower_id))
			return
	var price := _build_price(tower_id)
	if not restoring and _money < price:
		_ui.show_notice("金钱不足")
		return
	var tower_basis: Array = preset.get("basis", basis)
	var tower_normal := surface_normal
	var tower_origin := surface_origin
	if restoring:
		var sn = preset.get("surface_normal", [])
		if sn is Array and sn.size() >= 3:
			var n := Vector3i(int(sn[0]), int(sn[1]), int(sn[2]))
			if absi(n.x) + absi(n.y) + absi(n.z) == 1:
				tower_normal = n
		var so = preset.get("surface_origin", [])
		if so is Array and so.size() >= 3:
			tower_origin = Vector3i(int(so[0]), int(so[1]), int(so[2]))
	var tower := Tower.new()
	tower.hero_id = _hero.hero_id
	add_child(tower)
	tower.setup(
		anchor, U, orientation, tower_id,
		self, Callable(self, "_get_enemies"), Callable(self, "_has_line_of_sight"),
		_sound, tower_basis, tower_normal, tower_origin
	)
	tower.set_bonus_multipliers(MissionData.tower_bonus(_bonus, tower_id))
	tower.hero_damage_mul = float(_bonus.get("player", {}).get("hero_damage_mul", 0.0))
	if is_hero_tower:
		tower.recompute()
	for key in tower.get_occupied_face_keys():
		_occupied_cells[key] = tower
	_towers.append(tower)
	tower.experience_changed.connect(_on_tower_experience_changed)
	if restoring:
		var lv_arr: Array = preset.get("route_levels", [0, 0, 0, 0])
		for i in range(mini(tower.route_levels.size(), lv_arr.size())):
			tower.route_levels[i] = int(lv_arr[i])
		var roles_arr: Array = preset.get("route_roles", GameData.DEFAULT_ROUTE_ROLES)
		for i in range(mini(tower.route_roles.size(), roles_arr.size())):
			tower.route_roles[i] = str(roles_arr[i])
		tower.total_invested = int(preset.get("total_invested", price))
		tower.damage_dealt = float(preset.get("damage_dealt", 0.0))
		tower.set_target_strategy(int(preset.get("target_strategy", Tower.TARGET_FIRST)))
		tower.set_fixed_dir_index(int(preset.get("fixed_dir_index", 4)))
		tower.set_muzzle_kind(int(preset.get("muzzle_kind", Tower.MUZZLE_CENTER)))
		tower.muzzle_point_index = int(preset.get("muzzle_point_index", -1))
		tower.recompute()
		tower.set_projectile_type(int(preset.get("projectile_type", Tower.PROJ_HOMING)))
		tower.sync_experience(float(preset.get("experience", -1.0)))
	else:
		tower.total_invested = price
		_change_money(-price)
		SaveManager.record_tower(_save_data, tower_id)
		_mission_tracker.on_tower_placed(tower)
		if is_hero_tower:
			_hero_tower_charges = maxi(0, _hero_tower_charges - 1)
			_ui.show_notice("英雄塔已部署，剩余 %d 次" % _hero_tower_charges)
		_save.save_game()
	_play("place")
	_clear_preview()

	var green_outline := _world._create_outline(tower.get_occupied_cells(), OUTLINE_GREEN, 0.9,
		GameData.OUTLINE_THICKNESS, tower.surface_origin, tower.surface_normal)
	_world._placed_outlines_root.add_child(green_outline)
	_placed_outlines[tower] = green_outline
	_ui.update_hud()
	# 放塔后退出建造模式，方便紧接着点击塔打开升级界面
	_selected_tower_id = ""
	for id in _ui._tower_icons.keys():
		_ui._tower_icons[id].set_selected(false)
	_ui.update_selected_tower_label()


func _total_route_levels(tower: Node3D) -> int:
	var total := 0
	for lv in tower.route_levels:
		total += int(lv)
	return total


func _on_role_cycle_pressed(tower: Node3D, route_index: int) -> void:
	if not is_instance_valid(tower):
		return
	var current: String = tower.route_roles[route_index]
	var idx := GameData.ROLE_ORDER.find(current)
	for step in range(1, GameData.ROLE_ORDER.size() + 1):
		var candidate: String = GameData.ROLE_ORDER[(idx + step) % GameData.ROLE_ORDER.size()]
		if tower.set_route_role(route_index, candidate):
			_play("ui")
			break
	_ui.refresh_tower_panel()


func _on_upgrade_pressed(tower: Node3D, route_index: int) -> void:
	if not is_instance_valid(tower) or not tower.can_upgrade_route(route_index):
		return
	var lv: int = tower.route_levels[route_index]
	var cost := GameData.upgrade_cost(tower.price, lv + 1)
	if _money < cost:
		_ui.show_notice("金钱不足")
		return
	_change_money(-cost)
	tower.total_invested += cost
	tower.upgrade_route(route_index)
	_play("upgrade")
	_ui.update_range_shape()
	_ui.refresh_tower_panel()
	_save.save_game()


func _on_sell_pressed(tower: Node3D) -> void:
	if not is_instance_valid(tower):
		return
	_ui.close_upgrade_panel()
	var refund_mul := clampf(float(_bonus.get("player", {}).get("sell_refund_mul", 0.0)), 0.0, 0.6)
	var refund: int = int(round(tower.get_refund_value() * (1.0 + refund_mul)))
	_change_money(refund)
	for key in tower.get_occupied_face_keys():
		_occupied_cells.erase(key)
	if _placed_outlines.has(tower):
		var outline: Node3D = _placed_outlines[tower]
		outline.queue_free()
		_placed_outlines.erase(tower)
	_towers.erase(tower)
	tower.queue_free()
	_ui.select_placed_tower(null)
	_play("sell")
	_ui.show_notice("已出售，返还 %d 金钱" % refund)
	_ui.refresh_tower_panel()
	_save.save_game()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		for t in _towers:
			if is_instance_valid(t) and t.has_method("cancel_muzzle_pick"):
				t.cancel_muzzle_pick()
		if _upgrade_panel != null:
			_ui.close_upgrade_panel()
		else:
			_ui._on_back_pressed()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		# 发弹点手动选点优先：点击塔上任一发光候选点即固定，不再触发世界放置/选中。
		for t in _towers:
			if not is_instance_valid(t) or not t.has_method("is_muzzle_pick_active"):
				continue
			if not t.is_muzzle_pick_active():
				continue
			var cam := _world._camera
			if cam != null:
				var ro := cam.project_ray_origin(event.position)
				var rd := cam.project_ray_normal(event.position)
				if t.pick_muzzle_point(ro, rd):
					_ui.show_notice("已指定发弹点 #%d" % (int(t.muzzle_point_index) + 1))
				else:
					_ui.show_notice("请点击塔上的发光点指定发弹点")
				_ui.refresh_tower_panel()
				get_viewport().set_input_as_handled()
			return
		_handle_world_click(event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		var mirrored := _preview_orientation >= 4
		if event.keycode == KEY_R:
			_preview_orientation = ((_preview_orientation % 4) + 1) % 4 + (4 if mirrored else 0)
			_refresh_preview()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_M:
			_preview_orientation = (_preview_orientation + 4) % 8
			_refresh_preview()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_H:
			_enter_hero_tower_mode()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_J:
			if _hero != null:
				_hero.basic_attack()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_K:
			_on_hero_upgrade_pressed()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_1 or event.keycode == KEY_2:
			if _hero != null and not _game_over:
				var index: int = event.keycode - KEY_1
				if _hero.use_skill(index):
					_show_notice("英雄技能：%s" % _hero.skill_name(index))
					_ui.update_hero_hud()
				elif _hero.level < HeroRoster.UNLOCK_LEVELS[index]:
					_show_notice("%s 在 Lv.%d 解锁" % [_hero.skill_name(index), HeroRoster.UNLOCK_LEVELS[index]])
				elif _hero.get_cooldown(index) <= 0.0:
					_show_notice("技能范围内没有目标")
			get_viewport().set_input_as_handled()
