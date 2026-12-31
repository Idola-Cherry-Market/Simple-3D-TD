extends RefCounted
## 自定义关卡存储：以 JSON 保存在游戏项目文件夹内的 custom_levels/，与 LevelData 的关卡配置同构。
## 同时负责配置校验、内置关卡转模板，以及编辑器到试玩场景的数据传递。

const GameData := preload("res://scripts/game_data.gd")
const LevelData := preload("res://scripts/level_data.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const AirRoute := preload("res://scripts/air_route.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")

const LEVELS_FOLDER := "custom_levels"
const CUSTOM_SCENE := "res://scenes/custom_level.tscn"
const EDITOR_SCENE := "res://scenes/level_editor.tscn"

static var _pending_play_cfg: Dictionary = {}
static var _levels_abs_dir_cache := ""
static var _levels_dir_override := ""
static var _enemy_ids_cache: Dictionary = {}
static var _builtin_ids_cache: Dictionary = {}


static func _levels_abs_dir() -> String:
	## 地图文件固定落在游戏项目文件夹内，而不是 user:// 应用数据目录。
	## 源码运行时 res:// 即项目根；导出版 exe 从所在目录向上找 project.godot，
	## 找不到项目文件时退回到 exe 所在文件夹，保证单文件分发也能就地读写。
	if not _levels_dir_override.is_empty():
		return _levels_dir_override
	if not _levels_abs_dir_cache.is_empty():
		return _levels_abs_dir_cache
	var res_dir := ProjectSettings.globalize_path("res://").trim_suffix("/")
	if FileAccess.file_exists(res_dir.path_join("project.godot")):
		_levels_abs_dir_cache = res_dir.path_join(LEVELS_FOLDER)
		return _levels_abs_dir_cache
	var cursor := OS.get_executable_path().get_base_dir()
	for _i in 5:
		if FileAccess.file_exists(cursor.path_join("project.godot")):
			_levels_abs_dir_cache = cursor.path_join(LEVELS_FOLDER)
			return _levels_abs_dir_cache
		var parent := cursor.get_base_dir()
		if parent.is_empty() or parent == cursor:
			break
		cursor = parent
	_levels_abs_dir_cache = OS.get_executable_path().get_base_dir().path_join(LEVELS_FOLDER)
	return _levels_abs_dir_cache


static func levels_abs_dir() -> String:
	return _levels_abs_dir()


static func set_levels_dir_override(path: String) -> void:
	## 测试会话可指定独立的自定义关卡目录，避免读写真实地图；传空字符串恢复默认目录。
	_levels_dir_override = path
	_levels_abs_dir_cache = ""


static func _ensure_dir() -> void:
	var abs_dir := _levels_abs_dir()
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)


static func id_to_file(id: String) -> String:
	var safe := ""
	for c in id:
		if (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") \
				or c == "." or c == "_" or c == "-":
			safe += c
		else:
			safe += "_"
	if safe.is_empty():
		safe = "untitled"
	return _levels_abs_dir().path_join(safe + ".json")


static func list_ids() -> Array[String]:
	_ensure_dir()
	var out: Array[String] = []
	var dir := DirAccess.open(_levels_abs_dir())
	if dir == null:
		return out
	for name in dir.get_files():
		if not name.ends_with(".json"):
			continue
		var id := name.substr(0, name.length() - 5)
		if not id.is_empty():
			out.append(id)
	out.sort()
	return out


static func serialize_cfg(cfg: Dictionary) -> Dictionary:
	## 将 Vector3 字段序列化为数组，供 JSON 持久化。
	var out: Dictionary = {
		"id": str(cfg.get("id", "")),
		"name": str(cfg.get("name", "")),
		"desc": str(cfg.get("desc", "")),
		"ground": [],
		"player_spawn": _vec_to_arr(cfg.get("player_spawn", Vector3.ZERO)),
		"path": [],
		"waves": [],
		"markers": []
	}
	for entry in cfg.get("markers", []):
		var m := PathMarkers.from_cfg(entry)
		if PathMarkers.is_valid(m):
			out["markers"].append(PathMarkers.to_cfg(m))
	for box in cfg.get("ground", []):
		if not (box is Dictionary):
			continue
		out["ground"].append({
			"x": int(box.get("x", 0)), "y": int(box.get("y", -1)), "z": int(box.get("z", 0)),
			"w": int(box.get("w", 1)), "h": int(box.get("h", 1)), "d": int(box.get("d", 1))
		})
	for pt in cfg.get("path", []):
		out["path"].append(_vec_to_arr(pt))
	for wave in cfg.get("waves", []):
		if not (wave is Dictionary):
			continue
		var groups: Array = []
		for g in wave.get("groups", []):
			if not (g is Dictionary):
				continue
			groups.append({
				"enemy": str(g.get("enemy", "basic_white")),
				"count": int(g.get("count", 1)),
				"interval": float(g.get("interval", 0.8)),
				"delay": float(g.get("delay", 0.0))
			})
		out["waves"].append({"reward": int(wave.get("reward", 0)), "groups": groups})
	return out


static func parse_cfg(raw: Dictionary) -> Dictionary:
	## 从 JSON 对象还原为 LevelEngine / LevelData 所需的配置（Vector3 类型）。
	var out: Dictionary = {
		"id": str(raw.get("id", "")),
		"name": str(raw.get("name", "")),
		"desc": str(raw.get("desc", "")),
		"ground": [],
		"player_spawn": _arr_to_vec(raw.get("player_spawn", [0, 0, 0])),
		"path": [],
		"waves": [],
		"markers": []
	}
	for entry in raw.get("markers", []):
		if not (entry is Dictionary):
			return {}
		var m := PathMarkers.from_cfg(entry)
		if PathMarkers.is_valid(m):
			out["markers"].append(PathMarkers.to_cfg(m))
		elif AirRoute.is_air(int(entry.get("kind", -1))):
			return {}  # 不得静默丢弃无效航段后按纯地面地图导入。
	for box in raw.get("ground", []):
		if not (box is Dictionary):
			continue
		out["ground"].append({
			"x": int(box.get("x", 0)), "y": int(box.get("y", -1)), "z": int(box.get("z", 0)),
			"w": int(box.get("w", 1)), "h": int(box.get("h", 1)), "d": int(box.get("d", 1))
		})
	for pt in raw.get("path", []):
		out["path"].append(_arr_to_vec(pt))
	for wave in raw.get("waves", []):
		if not (wave is Dictionary):
			continue
		var groups: Array = []
		for g in wave.get("groups", []):
			if not (g is Dictionary):
				continue
			groups.append({
				"enemy": str(g.get("enemy", "basic_white")),
				"count": maxi(1, int(g.get("count", 1))),
				"interval": maxf(0.05, float(g.get("interval", 0.8))),
				"delay": maxf(0.0, float(g.get("delay", 0.0)))
			})
		out["waves"].append({"reward": maxi(0, int(wave.get("reward", 0))), "groups": groups})
	return out


static func _vec_to_arr(v) -> Array:
	if v is Vector3:
		return [v.x, v.y, v.z]
	if v is Array and v.size() >= 3:
		return [float(v[0]), float(v[1]), float(v[2])]
	return [0.0, 0.0, 0.0]


static func _arr_to_vec(v) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and v.size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return Vector3.ZERO


static func load_cfg(id: String) -> Dictionary:
	var path := id_to_file(id)
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	return parse_cfg(parsed)


static func import_from_file(file_path: String) -> Dictionary:
	## 从玩家在文件对话框中选定的任意路径导入地图 JSON，写入规范化后的内容到关卡目录。
	## 非法 ID 先按文件名或唯一前缀修正；若会覆盖另一张已存在的地图则自动改用唯一 ID。
	if not FileAccess.file_exists(file_path):
		return {}
	var file := FileAccess.open(file_path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var cfg := parse_cfg(parsed)
	if cfg.is_empty():
		return {}
	var id := str(cfg.get("id", ""))
	if not is_valid_id(id):
		var stem := file_path.get_file().get_basename()
		id = stem if is_valid_id(stem) else _unique_id("imported")
	cfg["id"] = id
	_ensure_dir()
	var target := id_to_file(id)
	if FileAccess.file_exists(target) \
			and file_path.simplify_path().to_lower() != target.simplify_path().to_lower():
		id = _unique_id(id)
		cfg["id"] = id
	if validate(cfg).is_empty() and save_cfg(cfg):
		return cfg
	return {}


static func _write_text_atomic(path: String, text: String) -> bool:
	## 先写同目录临时文件并校验字节数，再替换目标文件，避免中途异常留下半截 JSON。
	var tmp_path := path + ".tmp"
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	if FileAccess.get_file_as_bytes(tmp_path).size() != text.to_utf8_buffer().size():
		DirAccess.remove_absolute(tmp_path)
		return false
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if DirAccess.rename_absolute(tmp_path, path) != OK:
		DirAccess.remove_absolute(tmp_path)
		return false
	return true


static func save_cfg(cfg: Dictionary) -> bool:
	var id := str(cfg.get("id", ""))
	if not is_valid_id(id):
		return false
	_ensure_dir()
	return _write_text_atomic(id_to_file(id), JSON.stringify(serialize_cfg(cfg), "\t"))


static func delete_level(id: String) -> bool:
	var path := id_to_file(id)
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(path) == OK


static func is_valid_id(id: String) -> bool:
	if id.is_empty() or id == "." or id == "..":
		return false
	if _builtin_ids_cache.is_empty():
		for bid in LevelData.level_ids():
			_builtin_ids_cache[str(bid)] = true
	if _builtin_ids_cache.has(id):
		return false
	for c in id:
		if not ((c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") \
				or c == "." or c == "_" or c == "-"):
			return false
	var base := id.get_slice(".", 0).to_upper()
	if ["CON", "PRN", "AUX", "NUL"].has(base):
		return false
	if (base.begins_with("COM") or base.begins_with("LPT")) and base.length() == 4 \
			and ["1", "2", "3", "4", "5", "6", "7", "8", "9"].has(base.substr(3, 1)):
		return false
	return true


static func default_cfg() -> Dictionary:
	## 新建关卡的空白模板：进入编辑器时默认只有 10×10 支撑方块，无地面/路径/波次。
	var u := LevelData.U
	var id := _unique_id("custom_1")
	return {
		"id": id,
		"name": "自定义关卡 · %s" % id,
		"desc": "在关卡编辑器中创建的关卡。",
		"ground": [],
		"player_spawn": Vector3(3.2 * u, 14.5 * u, -2.5 * u),
		"path": [],
		"waves": [],
		"markers": []
	}


static func _unique_id(prefix: String) -> String:
	# 由文件系统判断大小写等价性，避免 Windows 上 Foo.json 被 foo 覆盖。
	var candidate := prefix
	var n := 1
	while not is_valid_id(candidate) or FileAccess.file_exists(id_to_file(candidate)):
		n += 1
		candidate = "%s_%d" % [prefix, n]
	return candidate


static func from_builtin(level_id: String) -> Dictionary:
	var base: Dictionary = LevelData.get_level(level_id).duplicate(true)
	var id := _unique_id("custom_" + level_id.replace(".", "_"))
	base["id"] = id
	base["name"] = str(base.get("name", level_id)) + " · 副本"
	return base


static func validate(cfg: Dictionary,
		ground_limit: float = LevelData.MAX_GROUND_DISTANCE_CELLS) -> Array[String]:
	## 返回错误列表；为空表示可安全保存与试玩。
	## ground_limit 为试玩/正式关卡的地面裁剪口径（默认 MAX_GROUND_DISTANCE_CELLS），
	## 显式传参，不受编辑器预览放宽地面裁剪的临时全局设置影响。
	var errors: Array[String] = []
	var id := str(cfg.get("id", ""))
	if not is_valid_id(id):
		errors.append("关卡 ID 须为字母/数字/点/下划线/连字符，且不能与内置关卡重复")
	if str(cfg.get("name", "")).strip_edges().is_empty():
		errors.append("关卡名称不能为空")
	var ground: Array = cfg.get("ground", [])
	if ground.is_empty():
		errors.append("至少需要一个地面盒")
	else:
		for i in ground.size():
			if not (ground[i] is Dictionary):
				errors.append("地面盒 %d 的数据格式非法" % (i + 1))
				continue
			var box: Dictionary = ground[i]
			if int(box.get("w", 0)) <= 0 or int(box.get("h", 0)) <= 0 or int(box.get("d", 0)) <= 0:
				errors.append("地面盒 %d 的宽/高/深必须大于 0" % (i + 1))
	var path: Array = cfg.get("path", [])
	var marker_route := PathMarkers.has_marker_path(cfg)
	var flight := AirRoute.resolve(cfg.get("markers", []), ground if errors.is_empty() else [])
	if flight.has("error"):
		errors.append(flight["error"])
	if path.size() < 2 and not marker_route and flight.is_empty():
		errors.append("怪物路径至少需要 2 个控制点，或放置出怪口与路径物件")
	elif path.size() >= 2:
		if not LevelData.is_integer_grid_point(path[0]):
			errors.append("路径首点必须位于整数格（格线或格中心）")
		if not LevelData.is_integer_grid_point(path[path.size() - 1]):
			errors.append("路径末点必须位于整数格（格线或格中心）")
		var first: Vector3 = path[0]
		var second: Vector3 = path[1]
		if absf(first.y - second.y) > 0.01 or Vector2(first.x - second.x, first.z - second.z).length() < 0.01:
			errors.append("路径首段必须是水平直线，且长度为正（出生区按首段方向生成）")
		var last: Vector3 = path[path.size() - 1]
		var prev: Vector3 = path[path.size() - 2]
		if absf(last.y - prev.y) > 0.01 or Vector2(last.x - prev.x, last.z - prev.z).length() < 0.01:
			errors.append("路径末段必须是水平直线（终点区按末段方向生成）")
		for i in range(1, path.size()):
			if Vector3(path[i]).distance_to(Vector3(path[i - 1])) < 0.01:
				errors.append("路径第 %d 与第 %d 个控制点重合" % [i, i + 1])
	if ground.size() > 0 and (path.size() >= 2 or marker_route):
		if LevelData.ground_voxels(cfg, ground_limit).is_empty():
			errors.append("地面块距路径过远（超过 %d 格），会被全部裁剪" % int(ground_limit))
	for entry in cfg.get("markers", []):
		if not (entry is Dictionary):
			errors.append("存在非法的方向物件配置")
			break
		var m := PathMarkers.from_cfg(entry)
		if not PathMarkers.is_valid(m):
			errors.append("方向物件配置非法（法线/方向须为相互垂直的单位轴）")
			break
		if PathMarkers.is_spawn(int(m["kind"])):
			var rg := str(m.get("round_group", ""))
			if not rg.is_empty() and not RoundGroups.has(rg):
				errors.append("出怪口引用了不存在的固定回合组：" + rg)
			elif not rg.is_empty():
				var total: int = (RoundGroups.get_group(rg).get("waves", []) as Array).size()
				var start := int(m.get("round_start", 1))
				var count := int(m.get("round_count", 0))
				if start < 1 or start > total:
					errors.append("出怪口起始回合超出回合组范围：%d（1–%d）" % [start, total])
				if count < 0 or (count > 0 and start + count - 1 > total):
					errors.append("出怪口截取回合数超出回合组范围：%d" % count)
	if _enemy_ids_cache.is_empty():
		for eid in GameData.build_enemies().keys():
			_enemy_ids_cache[eid] = true
	var group_id := RoundGroups.spawn_group_id(cfg)
	var use_fixed_group := not group_id.is_empty() and RoundGroups.has(group_id)
	var waves: Array = RoundGroups.apply_to_cfg(cfg)["waves"] if use_fixed_group \
		else cfg.get("waves", [])
	if waves.is_empty() and not use_fixed_group:
		errors.append("至少需要配置 1 波敌人，或为出怪口绑定固定回合组")
	for i in waves.size():
		if not (waves[i] is Dictionary):
			errors.append("第 %d 波的数据格式非法" % (i + 1))
			continue
		var wave: Dictionary = waves[i]
		var groups: Array = wave.get("groups", [])
		if groups.is_empty():
			errors.append("第 %d 波没有敌人分组" % (i + 1))
		for g in groups:
			if not (g is Dictionary):
				errors.append("第 %d 波含非法的敌人分组" % (i + 1))
				continue
			var eid := str(g.get("enemy", ""))
			if not _enemy_ids_cache.has(eid):
				errors.append("第 %d 波含未知敌人：%s" % [i + 1, eid])
			if int(g.get("count", 0)) <= 0:
				errors.append("第 %d 波的敌人数量必须大于 0" % (i + 1))
	return errors


static func request_play(cfg: Dictionary) -> void:
	_pending_play_cfg = cfg.duplicate(true)


static func take_pending_play() -> Dictionary:
	var cfg := _pending_play_cfg.duplicate(true)
	_pending_play_cfg.clear()
	return cfg
