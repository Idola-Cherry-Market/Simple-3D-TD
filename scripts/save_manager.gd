extends RefCounted
## 本地 JSON 存档：通关记录、图鉴统计、设置与关卡内进度存档。
## 读取时统一执行版本迁移与字段清洗，使旧版本存档在新版本中仍可加载。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const MissionData := preload("res://scripts/mission_data.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")
const HeroRoster := preload("res://scripts/hero_roster.gd")
const Career := preload("res://scripts/career.gd")

const SAVE_PATH := "user://lspt_save.json"
const SAVE_VERSION := 8
const SPEED_OPTION_COUNT := 3

static var _path_override := ""  ## 测试专用路径覆盖，避免冒烟测试清空玩家真实存档
static var _tower_specs := GameData.build_towers()  # 清洗存档时只读，所有塔共用一份路线表。

const DEFAULT_SETTINGS := {
	"master_volume": 0.7,
	"sfx_enabled": true,
	"show_range": true,
	"show_grid": true,
	"antialiasing": true,
	"default_speed": 1
}


static func default_data() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"cleared_levels": [],
		"codex_towers": [],
		"codex_enemies": {},
		"best_wave": {},
		"settings": DEFAULT_SETTINGS.duplicate(true),
		"completed_missions": [],
		"unlocked_towers": [MissionData.DEFAULT_TOWER],
		"bonus_config": MissionData.normalize_config({}),
		"hero_id": HeroRoster.DEFAULT_ID,
		"pressure": 0,
		"career": Career.normalize({}, LevelData.level_ids(), FlowLines.ORDER),
		"flow_line": FlowLines.DEFAULT_ID,
		"game_states": {},
		"last_game_state": "",
		"pending_load": ""
	}


static func load_data() -> Dictionary:
	var parsed = _read_raw()
	if not (parsed is Dictionary):
		return default_data()
	return normalize_data(_migrate(parsed))


static func get_save_path() -> String:
	return _path_override if not _path_override.is_empty() else SAVE_PATH


static func set_save_path_override(path: String) -> void:
	## path 传空字符串可恢复默认真实存档路径。
	_path_override = path


static func save_data(data: Dictionary) -> void:
	## 始终写入当前版本号，保证旧存档一经保存即升级为最新格式。
	data["version"] = SAVE_VERSION
	var file := FileAccess.open(get_save_path(), FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data, "\t"))
	file.close()


static func _read_raw():
	var path := get_save_path()
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed


static func _migrate(raw: Dictionary) -> Dictionary:
	## 按存档版本逐级迁移。新增版本时在此追加 `if version < N` 分支。
	var data := raw.duplicate(true)
	var version := _as_int(data.get("version", 0), 0)
	if version < 1:
		# v0：早期无版本号存档，字段结构与 v1 兼容，仅补齐版本号。
		version = 1
	if version < 2:
		# v1 -> v2：统一字段类型与取值范围；结构清洗在 normalize_data 中完成。
		version = 2
	if version < 3:
		# v2 -> v3：新增画面抗锯齿开关 antialiasing（默认开启），由 normalize_data 补齐。
		version = 3
	if version < 4:
		# v3 -> v4：网格边长 U 减半（20→10）、关卡格数翻倍；旧存档塔锚点格坐标 ×2 以保持世界位置。
		_double_saved_tower_anchors(data)
		version = 4
	if version < 5:
		# v4 -> v5：最小单位 U 由 10 增至 15；旧存档塔锚点格坐标 ×(2/3) 以保持世界位置，
		# 并新增 platform surface_normal / surface_origin（缺失时按默认地面顶面处理）。
		_rescale_saved_tower_anchors(data, 2.0 / 3.0)
		version = 5
	if version < 6:
		# v5 -> v6：新增任务与解锁塔字段；旧存档无解锁门控，把已建造过的塔继承为已解锁，
		# 并补上默认 100% 加成启用程度。
		if not data.has("unlocked_towers"):
			var inherited: Array = [MissionData.DEFAULT_TOWER]
			var seen = data.get("codex_towers", [])
			if seen is Array:
				for raw_id in seen:
					var tid := str(raw_id)
					if _tower_specs.has(tid) and not inherited.has(tid):
						inherited.append(tid)
			data["unlocked_towers"] = inherited
		version = 6
	if version < 7:
		# v6 -> v7：新增三条流程线选择，旧存档按普通流程线处理。
		if not data.has("flow_line"):
			data["flow_line"] = FlowLines.DEFAULT_ID
		version = 7
	if version < 8:
		# 原任务及波次沿用；进度的百分比继承旧存档，新字段在 normalize_data 补齐。
		var states = data.get("game_states")
		if states is Dictionary:
			for state in states.values():
				if state is Dictionary:
					state["bonus_config"] = data.get("bonus_config", {})
		version = 8
	data["version"] = version
	return data


static func _double_saved_tower_anchors(data: Dictionary) -> void:
	## 仅用于 v3→v4 网格减半迁移：把旧存档中每座塔的锚点格坐标乘以 2。
	var raw_states = data.get("game_states", {})
	if not (raw_states is Dictionary):
		return
	for level_id in raw_states.keys():
		var state = raw_states[level_id]
		if not (state is Dictionary):
			continue
		var towers = state.get("towers", [])
		if not (towers is Array):
			continue
		for tower in towers:
			if not (tower is Dictionary):
				continue
			var anchor = tower.get("anchor", [])
			if anchor is Array and anchor.size() >= 2:
				anchor[0] = _as_int(anchor[0], 0) * 2
				anchor[1] = _as_int(anchor[1], 0) * 2
				tower["anchor"] = anchor


static func _rescale_saved_tower_anchors(data: Dictionary, factor: float) -> void:
	var raw_states = data.get("game_states", {})
	if not (raw_states is Dictionary):
		return
	for level_id in raw_states.keys():
		var state = raw_states[level_id]
		if not (state is Dictionary):
			continue
		var towers = state.get("towers", [])
		if not (towers is Array):
			continue
		for tower in towers:
			if not (tower is Dictionary):
				continue
			var anchor = tower.get("anchor", [])
			if anchor is Array and anchor.size() >= 2:
				anchor[0] = roundi(_as_int(anchor[0], 0) * factor)
				anchor[1] = roundi(_as_int(anchor[1], 0) * factor)
				tower["anchor"] = anchor


static func normalize_data(raw: Dictionary) -> Dictionary:
	## 用默认值兜底未知/缺失字段，并过滤已不存在的关卡、塔与敌人，避免版本变更导致读档异常。
	var result := default_data()
	var valid_levels: Array = LevelData.level_ids()

	var cleared: Array = []
	var raw_cleared = raw.get("cleared_levels", [])
	if raw_cleared is Array:
		for raw_id in raw_cleared:
			var level_id := str(raw_id)
			if valid_levels.has(level_id) and not cleared.has(level_id):
				cleared.append(level_id)
	result["cleared_levels"] = cleared

	var unlocked_towers: Array = []
	var raw_towers = raw.get("codex_towers", [])
	if raw_towers is Array:
		for raw_id in raw_towers:
			var tower_id := str(raw_id)
			if _tower_specs.has(tower_id) and not unlocked_towers.has(tower_id):
				unlocked_towers.append(tower_id)
	result["codex_towers"] = unlocked_towers

	var known_missions: Dictionary = {}
	for m in MissionData.missions():
		known_missions[str(m["id"])] = m
	var completed_missions: Array = []
	var raw_missions = raw.get("completed_missions", [])
	if raw_missions is Array:
		for raw_mid in raw_missions:
			var mid := str(raw_mid)
			if known_missions.has(mid) and not completed_missions.has(mid):
				completed_missions.append(mid)
	result["completed_missions"] = completed_missions

	var available_towers: Array = [MissionData.DEFAULT_TOWER]
	var raw_unlocked = raw.get("unlocked_towers", [])
	if raw_unlocked is Array:
		for raw_tid in raw_unlocked:
			var tid := str(raw_tid)
			if _tower_specs.has(tid) and not available_towers.has(tid):
				available_towers.append(tid)
	for mid in completed_missions:
		for tid in MissionData.reward_unlocks(known_missions[mid].get("reward", {})):
			if _tower_specs.has(str(tid)) and not available_towers.has(str(tid)):
				available_towers.append(str(tid))
	result["unlocked_towers"] = available_towers

	result["bonus_config"] = MissionData.normalize_config(raw.get("bonus_config",
		{"degree": raw.get("bonus_degree", 100)}))
	result["hero_id"] = HeroRoster.normalize(str(raw.get("hero_id", "")))
	result["pressure"] = clampi(_as_int(raw.get("pressure"), 0), 0, FlowLines.MAX_PRESSURE)
	result["career"] = Career.normalize(raw.get("career"), valid_levels, FlowLines.ORDER)
	result["flow_line"] = FlowLines.normalize(str(raw.get("flow_line", FlowLines.DEFAULT_ID)))

	var enemies_cfg: Dictionary = GameData.build_enemies()
	var codex_enemies := {}
	var raw_codex = raw.get("codex_enemies", {})
	if raw_codex is Dictionary:
		for raw_id in raw_codex.keys():
			var enemy_id := str(raw_id)
			var entry = raw_codex[raw_id]
			if not enemies_cfg.has(enemy_id) or not (entry is Dictionary):
				continue
			codex_enemies[enemy_id] = {
				"seen": maxi(0, _as_int(entry.get("seen", 0), 0)),
				"killed": maxi(0, _as_int(entry.get("killed", 0), 0))
			}
	result["codex_enemies"] = codex_enemies

	var best_wave := {}
	var raw_best = raw.get("best_wave", {})
	if raw_best is Dictionary:
		for raw_id in raw_best.keys():
			var level_id := str(raw_id)
			if valid_levels.has(level_id):
				best_wave[level_id] = maxi(0, _as_int(raw_best[raw_id], 0))
	result["best_wave"] = best_wave

	var raw_settings = raw.get("settings", {})
	if raw_settings is Dictionary:
		var settings: Dictionary = result["settings"]
		settings["master_volume"] = clampf(
			_as_float(raw_settings.get("master_volume", settings["master_volume"]), settings["master_volume"]),
			0.0, 1.0
		)
		for bool_key in ["sfx_enabled", "show_range", "show_grid", "antialiasing"]:
			settings[bool_key] = _as_bool(raw_settings.get(bool_key, settings[bool_key]), settings[bool_key])
		settings["default_speed"] = clampi(
			_as_int(raw_settings.get("default_speed", settings["default_speed"]), settings["default_speed"]),
			1, SPEED_OPTION_COUNT
		)

	var states := {}
	var raw_states = raw.get("game_states", {})
	if raw_states is Dictionary:
		for raw_id in raw_states.keys():
			var level_id := str(raw_id)
			var state = raw_states[raw_id]
			if valid_levels.has(level_id) and state is Dictionary:
				states[level_id] = normalize_game_state(state)
	result["game_states"] = states

	var last_level := str(raw.get("last_game_state", ""))
	result["last_game_state"] = last_level if states.has(last_level) else ""
	var pending_load := str(raw.get("pending_load", ""))
	result["pending_load"] = pending_load if states.has(pending_load) else ""
	return result


static func normalize_game_state(state: Dictionary) -> Dictionary:
	var towers: Array = []
	var raw_towers = state.get("towers", [])
	if raw_towers is Array:
		for raw_tower in raw_towers:
			if raw_tower is Dictionary:
				var tower_state := normalize_tower_state(raw_tower)
				if not tower_state.is_empty():
					towers.append(tower_state)
	var cooldowns := []
	var raw_cd = state.get("hero_cooldowns", [])
	if raw_cd is Array:
		for cd in raw_cd.slice(0, 3):
			cooldowns.append(clampf(_as_float(cd, 0.0), 0.0, 60.0))
	return {
		"money": maxi(0, _as_int(state.get("money", 200), 200)),
		"lives": clampi(_as_int(state.get("lives", 5), 5), 0, 999),
		"wave_index": maxi(0, _as_int(state.get("wave_index", 0), 0)),
		"speed_index": clampi(_as_int(state.get("speed_index", 0), 0), 0, SPEED_OPTION_COUNT - 1),
		"hero_tower_charges": clampi(_as_int(state.get("hero_tower_charges"), 2), 0, 3),
		"hero_id": HeroRoster.normalize(str(state.get("hero_id", ""))),
		"hero_level": clampi(_as_int(state.get("hero_level"), 1), 1, HeroRoster.MAX_LEVEL),
		"hero_cooldowns": cooldowns,
		"shared_xp": maxf(0.0, _as_float(state.get("shared_xp"), 0.0)),
		"pressure": clampi(_as_int(state.get("pressure"), 0), 0, FlowLines.MAX_PRESSURE),
		"bonus_config": MissionData.normalize_config(state.get("bonus_config")),
		"stats": _normalize_stats(state.get("stats")),
		"flow_line": FlowLines.normalize(str(state.get("flow_line", FlowLines.DEFAULT_ID))),
		"towers": towers
	}


static func _normalize_stats(raw: Variant) -> Dictionary:
	var stats := MissionData.default_stats()
	if raw is Dictionary:
		for key in ["starting_lives", "lives_lost", "enemies_killed", "towers_placed", "peak_towers", "max_exp_level"]:
			stats[key] = maxi(0, _as_int(raw.get(key), int(stats[key])))
		stats.total_damage = maxf(0, _as_float(raw.get("total_damage"), 0))
		if raw.get("tower_ids_used") is Array:
			for tid in _tower_specs:
				if raw.tower_ids_used.has(tid):
					stats.tower_ids_used.append(tid)
	return stats


static func normalize_tower_state(raw: Dictionary) -> Dictionary:
	## 校验单座塔的存档：未知塔丢弃；路线等级按动态升级限制裁剪，角色名额超限时回退默认角色。
	var tower_id := str(raw.get("tower_id", ""))
	if not _tower_specs.has(tower_id):
		return {}
	var anchor_raw = raw.get("anchor", [])
	if not (anchor_raw is Array) or anchor_raw.size() < 2:
		return {}
	var spec: Dictionary = _tower_specs[tower_id]
	var routes: Array = spec["routes"]
	var default_roles: Array = GameData.DEFAULT_ROUTE_ROLES
	var levels_raw = raw.get("route_levels", [])
	var roles_raw = raw.get("route_roles", [])

	var route_roles: Array = []
	for i in routes.size():
		var role: String = str(default_roles[i]) if i < default_roles.size() else "side"
		if roles_raw is Array and i < roles_raw.size():
			var candidate := str(roles_raw[i])
			if GameData.ROLE_ORDER.has(candidate):
				role = candidate
		route_roles.append(role)
	if not _roles_within_capacity(route_roles):
		route_roles = default_roles.slice(0, routes.size())

	var route_levels: Array = []
	for i in routes.size():
		var max_by_data := (routes[i]["levels"] as Array).size()
		var level := 0
		if levels_raw is Array and i < levels_raw.size():
			level = _as_int(levels_raw[i], 0)
		route_levels.append(clampi(level, 0, max_by_data))
	# 按动态升级限制收敛：任意两条达到 3 级时其余 ≤2，任意一条达到 4 级时其余 ≤3。
	for _pass in routes.size():
		for i in routes.size():
			var max_by_data := (routes[i]["levels"] as Array).size()
			var cap := GameData.route_max_level(route_levels, i, max_by_data)
			route_levels[i] = mini(int(route_levels[i]), cap)

	var basis := [[1, 0], [0, 1]]
	var basis_raw = raw.get("basis", [])
	if basis_raw is Array and basis_raw.size() >= 2 and basis_raw[0] is Array and basis_raw[1] is Array:
		if basis_raw[0].size() >= 2 and basis_raw[1].size() >= 2:
			var bu := Vector2i(_as_int(basis_raw[0][0], 0), _as_int(basis_raw[0][1], 0))
			var bv := Vector2i(_as_int(basis_raw[1][0], 0), _as_int(basis_raw[1][1], 0))
			if absi(bu.x) + absi(bu.y) == 1 and absi(bv.x) + absi(bv.y) == 1 and bu.x * bv.x + bu.y * bv.y == 0:
				basis = [[bu.x, bu.y], [bv.x, bv.y]]

	var surface_normal := [0, 1, 0]
	var sn_raw = raw.get("surface_normal", [])
	if sn_raw is Array and sn_raw.size() >= 3:
		var n := Vector3i(_as_int(sn_raw[0], 0), _as_int(sn_raw[1], 1), _as_int(sn_raw[2], 0))
		if absi(n.x) + absi(n.y) + absi(n.z) == 1:
			surface_normal = [n.x, n.y, n.z]
	var surface_origin := [0, -1, 0]
	var so_raw = raw.get("surface_origin", [])
	if so_raw is Array and so_raw.size() >= 3:
		surface_origin = [_as_int(so_raw[0], 0), _as_int(so_raw[1], -1), _as_int(so_raw[2], 0)]

	return {
		"tower_id": tower_id,
		"anchor": [_as_int(anchor_raw[0], 0), _as_int(anchor_raw[1], 0)],
		"basis": basis,
		"surface_normal": surface_normal,
		"surface_origin": surface_origin,
		"orientation": posmod(_as_int(raw.get("orientation", 0), 0), 8),
		"route_levels": route_levels,
		"route_roles": route_roles,
		"total_invested": maxi(0, _as_int(raw.get("total_invested", int(spec["price"])), int(spec["price"]))),
		"damage_dealt": maxf(0.0, _as_float(raw.get("damage_dealt", 0.0), 0.0)),
		"experience": maxf(-1.0, _as_float(raw.get("experience"), -1.0)),
		# 锁定目标策略 0..4、固定方向 0..5、发弹点 0..4、弹道类型 0..3；
		# 旧存档缺省保持默认第一 / +Z / 塔几何中心 / 追踪实体弹。
		"target_strategy": clampi(_as_int(raw.get("target_strategy", 0), 0), 0, 4),
		"fixed_dir_index": clampi(_as_int(raw.get("fixed_dir_index", 4), 4), 0, 5),
		"muzzle_kind": clampi(_as_int(raw.get("muzzle_kind", 0), 0), 0, 4),
		"muzzle_point_index": clampi(_as_int(raw.get("muzzle_point_index", -1), -1), -1, 255),
		"projectile_type": clampi(_as_int(raw.get("projectile_type", 0), 0), 0, 3)
	}


static func _roles_within_capacity(roles: Array) -> bool:
	var counts := {}
	for raw_role in roles:
		var role := str(raw_role)
		if not GameData.ROLE_CAPACITY.has(role):
			return false
		counts[role] = int(counts.get(role, 0)) + 1
		if int(counts[role]) > int(GameData.ROLE_CAPACITY[role]):
			return false
	return true


static func _as_int(value, fallback: int) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is String and value.is_valid_int():
		return value.to_int()
	return fallback


static func _as_float(value, fallback: float) -> float:
	if value is int or value is float:
		return float(value)
	return fallback


static func _as_bool(value, fallback: bool) -> bool:
	if value is bool:
		return value
	return fallback


static func record_tower(data: Dictionary, tower_id: String) -> void:
	var seen: Array = data.get("codex_towers", [])
	if not seen.has(tower_id):
		seen.append(tower_id)
		data["codex_towers"] = seen


static func record_enemy(data: Dictionary, enemy_id: String, killed: bool = false) -> void:
	var seen: Dictionary = data.get("codex_enemies", {})
	var entry: Dictionary = seen.get(enemy_id, {"seen": 0, "killed": 0})
	if killed:
		entry["killed"] = int(entry.get("killed", 0)) + 1
	else:
		entry["seen"] = int(entry.get("seen", 0)) + 1
	seen[enemy_id] = entry
	data["codex_enemies"] = seen


static func record_clear(data: Dictionary, level_id: String) -> void:
	var cleared: Array = data.get("cleared_levels", [])
	if not cleared.has(level_id):
		cleared.append(level_id)
	data["cleared_levels"] = cleared


static func get_bonus_degree(data: Dictionary = {}) -> int:
	if data.is_empty():
		data = load_data()
	var cfg = data.get("bonus_config", {})
	if cfg is Dictionary:
		return MissionData.normalize_degree(cfg.get("degree", MissionData.DEGREE_MAX))
	return MissionData.DEGREE_MAX


static func set_bonus_degree(degree: int) -> void:
	## 进关前选择加成启用程度（0~100%，步进 10），即时写入存档。
	var data := load_data()
	data["bonus_config"]["degree"] = MissionData.normalize_degree(degree)
	save_data(data)


static func get_flow_line(data: Dictionary = {}) -> String:
	var src: Dictionary = data if not data.is_empty() else load_data()
	return FlowLines.normalize(str(src.get("flow_line", FlowLines.DEFAULT_ID)))


static func set_flow_line(flow_id: String) -> void:
	## 进关前选择流程线（挑战/普通/增量），即时写入存档。
	var data := load_data()
	data["flow_line"] = FlowLines.normalize(flow_id)
	save_data(data)


static func get_effective_degree(data: Dictionary = {}) -> int:
	## 挑战线强制 0% 加成；其余按存档中的加成启用程度。
	var src: Dictionary = data if not data.is_empty() else load_data()
	return FlowLines.effective_degree(get_flow_line(src), get_bonus_degree(src))


static func get_effective_bonus(data: Dictionary = {}) -> Dictionary:
	var src: Dictionary = data if not data.is_empty() else load_data()
	var bonus := MissionData.aggregate(src.get("completed_missions", []), get_effective_degree(src),
		src.get("bonus_config", {}).get("rates", {}), src.get("career", {}).get("research", {}))
	bonus.unlock_towers = src.get("unlocked_towers", bonus.unlock_towers).duplicate()
	return bonus


static func complete_missions(mission_ids: Array, data: Dictionary = {}) -> Dictionary:
	## 写入新完成任务，并依任务奖励永久解锁新塔；返回新增任务与新增塔 ID。
	if data.is_empty():
		data = load_data()
	var completed: Array = data.get("completed_missions", [])
	var unlocked: Array = data.get("unlocked_towers", [MissionData.DEFAULT_TOWER])
	var new_ids: Array = []
	var new_towers: Array = []
	for raw_id in mission_ids:
		var mid := str(raw_id)
		if completed.has(mid):
			continue
		var m := MissionData.get_mission(mid)
		if m.is_empty():
			continue
		completed.append(mid)
		new_ids.append(mid)
		for raw_tid in MissionData.reward_unlocks(m.get("reward", {})):
			var tid := str(raw_tid)
			if not unlocked.has(tid):
				unlocked.append(tid)
				new_towers.append(tid)
	data["completed_missions"] = completed
	data["unlocked_towers"] = unlocked
	save_data(data)
	return {"new_ids": new_ids, "new_towers": new_towers}


static func unlock_towers(tower_ids: Array) -> void:
	## 供测试或调试直接解锁指定塔。
	var data := load_data()
	var unlocked: Array = data.get("unlocked_towers", [MissionData.DEFAULT_TOWER])
	for raw_tid in tower_ids:
		var tid := str(raw_tid)
		if not unlocked.has(tid):
			unlocked.append(tid)
	data["unlocked_towers"] = unlocked
	save_data(data)


static func save_game_state(level_id: String, state: Dictionary, data: Dictionary = {}) -> void:
	## 关卡可传入已合并图鉴和设置的快照，让统计与进度一次落盘。
	if data.is_empty():
		data = load_data()
	var states: Dictionary = data.get("game_states", {})
	states[level_id] = normalize_game_state(state)
	data["game_states"] = states
	data["last_game_state"] = level_id
	save_data(data)


static func load_game_state(level_id: String, data: Dictionary = {}) -> Dictionary:
	if data.is_empty():
		data = load_data()
	var states: Dictionary = data.get("game_states", {})
	var state = states.get(level_id, {})
	if not (state is Dictionary) or state.get("flow_line", FlowLines.DEFAULT_ID) != get_flow_line(data):
		return {}
	# 禁止先用低难度或完整加成打到最后一波，再切换条件领取限定任务。
	for key in ["hero_id", "pressure", "bonus_config"]:
		if state.get(key) != data.get(key):
			return {}
	return state


static func has_game_state(level_id: String, data: Dictionary = {}) -> bool:
	return not load_game_state(level_id, data).is_empty()


static func clear_game_state(level_id: String) -> void:
	var data := load_data()
	var states: Dictionary = data.get("game_states", {})
	states.erase(level_id)
	data["game_states"] = states
	if str(data.get("last_game_state", "")) == level_id:
		data["last_game_state"] = ""
	save_data(data)


static func latest_game_state(data: Dictionary = {}) -> String:
	if data.is_empty():
		data = load_data()
	var level_id := str(data.get("last_game_state", ""))
	return level_id if has_game_state(level_id, data) else ""


static func request_load(level_id: String) -> void:
	var data := load_data()
	data["pending_load"] = level_id
	save_data(data)


static func consume_pending_load() -> String:
	var data := load_data()
	var level_id := str(data.get("pending_load", ""))
	if level_id != "":
		data["pending_load"] = ""
		save_data(data)
	return level_id


static func reset_all() -> Dictionary:
	var fresh := default_data()
	save_data(fresh)
	return fresh
