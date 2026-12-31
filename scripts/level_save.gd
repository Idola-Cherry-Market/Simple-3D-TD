extends Node
## 关卡存档：进度序列化/读取/恢复与通关、图鉴统计写入。

const SaveManager := preload("res://scripts/save_manager.gd")

const SPEED_OPTIONS := [1.0, 2.0, 3.0]

var _host: Node


func setup(p_host: Node) -> void:
	_host = p_host


func record_tower(tower_id: String) -> void:
	SaveManager.record_tower(_host._save_data, tower_id)


func record_enemy(enemy_id: String, killed: bool) -> void:
	SaveManager.record_enemy(_host._save_data, enemy_id, killed)


func record_clear() -> void:
	SaveManager.record_clear(_host._save_data, _host.level_id)
	SaveManager.save_data(_host._save_data)


func clear_game_state() -> void:
	SaveManager.clear_game_state(_host.level_id)

func save_game(show_notice: bool = false) -> void:
	## 保存当前关卡进度（金钱、生命、波次、所有塔及其等级/角色/经验）到统一存档。
	## 自定义关卡不写入玩家统一存档，避免污染内置关卡进度。
	if _host._is_custom_level:
		return
	var latest := SaveManager.load_data()
	for key in ["cleared_levels", "codex_towers", "codex_enemies", "best_wave", "settings",
			"completed_missions", "unlocked_towers", "bonus_config", "flow_line"]:
		if _host._save_data.has(key):
			latest[key] = _host._save_data[key]
	_host._save_data = latest
	if _host._game_over:
		SaveManager.save_data(latest)
		if show_notice:
			_host._show_notice("本局已结束，无法保存")
		return
	var towers_state: Array = []
	for t in _host._towers:
		if not is_instance_valid(t):
			continue
		towers_state.append({
			"tower_id": t.tower_id,
			"anchor": [t.anchor_cell.x, t.anchor_cell.y],
			"basis": [[t.basis_u.x, t.basis_u.y], [t.basis_v.x, t.basis_v.y]],
			"surface_normal": [t.surface_normal.x, t.surface_normal.y, t.surface_normal.z],
			"surface_origin": [t.surface_origin.x, t.surface_origin.y, t.surface_origin.z],
			"orientation": t.orientation_index,
			"route_levels": t.route_levels.duplicate(),
			"route_roles": t.route_roles.duplicate(),
			"total_invested": t.total_invested,
			"damage_dealt": t.damage_dealt,
			"experience": t.experience,
			"target_strategy": int(t.target_strategy),
			"fixed_dir_index": int(t.fixed_dir_index),
			"muzzle_kind": int(t.muzzle_kind),
			"muzzle_point_index": int(t.muzzle_point_index),
			"projectile_type": int(t.projectile_type)
		})
	SaveManager.save_game_state(_host.level_id, {
		"money": _host._money,
		"lives": _host._lives,
		"wave_index": maxi(0, _host._wave_index - (1 if _host._wave_active else 0)),
		"speed_index": _host._speed_option_index,
		"hero_tower_charges": _host._hero_tower_charges,
		"hero_id": _host._hero.hero_id,
		"hero_level": _host._hero.level,
		"hero_cooldowns": _host._hero.cooldown_state(),
		"shared_xp": _host._shared_xp,
		"pressure": _host._save_data.pressure,
		"bonus_config": _host._save_data.bonus_config,
		"stats": _host._mission_tracker.stats,
		"flow_line": _host._flow_line,
		"towers": towers_state
	}, latest)
	if show_notice:
		_host._show_notice("已保存进度")


func load_game() -> void:
	if _host._is_custom_level:
		return
	var state := SaveManager.load_game_state(_host.level_id)
	if state.is_empty():
		_host._show_notice("没有可用存档")
		return
	if str(state.get("flow_line", "normal")) != _host._flow_line:
		_host._show_notice("该进度存档属于其他流程线，无法读取")
		return
	_host._close_upgrade_panel()
	_host._clear_preview()
	for t in _host._towers:
		if is_instance_valid(t):
			t.queue_free()
	_host._towers.clear()
	for e in _host._enemies:
		if is_instance_valid(e):
			e.queue_free()
	_host._enemies.clear()
	_host._occupied_cells.clear()
	_host._placed_outlines.clear()
	for child in _host._placed_outlines_root.get_children():
		child.queue_free()
	_host._spawn_queue.clear()
	_host._wave_active = false
	_host._game_over = false
	_host._ui.clear_result()
	_host._money = int(state.get("money", 200))
	_host._lives = int(state.get("lives", 5))
	_host._wave_index = clampi(int(state.get("wave_index", 0)), 0, _host._level_cfg["waves"].size())
	_host._speed_option_index = clampi(int(state.get("speed_index", _host._speed_option_index)), 0, SPEED_OPTIONS.size() - 1)
	_host._hero_tower_charges = int(state.hero_tower_charges)
	_host._hero.restore(state.hero_id, int(state.hero_level), state.hero_cooldowns)
	_host._shared_xp = float(state.shared_xp)
	_host._mission_tracker.setup(_host, _host._lives)
	_host._mission_tracker.stats = state.stats.duplicate(true)
	Engine.time_scale = SPEED_OPTIONS[_host._speed_option_index]
	var towers_state: Array = state.get("towers", [])
	for ts in towers_state:
		if not (ts is Dictionary) or not (ts.has("anchor")):
			continue
		var anchor_arr: Array = ts["anchor"]
		if anchor_arr.size() < 2:
			continue
		_host._selected_tower_id = str(ts.get("tower_id", "basic_white"))
		_host._place_tower(Vector2i(int(anchor_arr[0]), int(anchor_arr[1])), int(ts.get("orientation", 0)), ts)
	_host._selected_tower_id = ""
	_host._update_hud()
	_host._update_wave_button()
	_host._update_selected_tower_label()
	_host._show_notice("已读取存档")
