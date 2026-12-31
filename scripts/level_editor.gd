class_name LevelEditor
extends Node3D
## 《我的世界》式第一人称关卡编辑器：鼠标指向射线、两点框选批量放置/删除、方向物件预览与撤销/重做。
## 方块默认须贴合已有方块（含编辑器专属支撑方块）；经 X/Y/Z 延长后的区域可任意放置。
## 复用 LevelWorld 实时预览并分层刷新，相机与场景容器常驻；支撑方块只在编辑器出现，不写入关卡配置。

const LevelWorld := preload("res://scripts/level_world.gd")
const LevelData := preload("res://scripts/level_data.gd")
const VoxelOps := preload("res://scripts/voxel_ops.gd")
const EditorSupport := preload("res://scripts/editor_support.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const AirRoute := preload("res://scripts/air_route.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const LevelEditorUI := preload("res://scripts/level_editor_ui.gd")
const EditorCamera := preload("res://scripts/editor_camera.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")
const SpawnPointScene := preload("res://scenes/spawn_point.tscn")
const GoalPointScene := preload("res://scenes/goal_point.tscn")

const U := LevelData.U
const EDITOR_GROUND_LIMIT := INF  ## 编辑器不裁剪地面，保证任意位置放置的方块都可见且可拾取
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"
const HISTORY_LIMIT := 40

const MODE_SELECT := 0
const MODE_PLACE := 1
const MODE_DELETE := 2
const MODE_MARKER := 3
const KIND_GROUND := 0
const KIND_SUPPORT := 1
const KIND_MARKER_OFFSET := 2
const KIND_SPAWN := 2
const KIND_PATH := 3
const KIND_CORNER := 4
const KIND_GOAL := 5
const KIND_RAMP := 6
# 前两项为方块种类，后五项与 PathMarkers.KIND_NAMES 顺序一致。
const KIND_NAMES := ["地面方块", "支撑方块"] + PathMarkers.KIND_NAMES
const MAX_REGION_CELLS := 4096
const MAX_PICK_CELLS := 4096  ## DDA 拾取最大步进格数，覆盖远距离俯视
const RED_OUTLINE := Color(1.0, 0.25, 0.25)
const BLUE_OUTLINE := Color(0.25, 0.55, 1.0)
const PURPLE_OUTLINE := Color(0.72, 0.30, 1.0)

var level_id := "custom"  ## 供 LevelWorld 构建日志读取
var _level_cfg: Dictionary = {}
var _ground_voxels_cache: Dictionary = {}
var _ground_cache_dirty := true
var _geometry_revision := 0
var _support_voxels: Dictionary = {}
var _support_root: Node3D
var _ui: LevelEditorUI
var _world: LevelWorld
var _editor_camera: EditorCamera
var _mouse_pos := Vector2.ZERO
var _mode := MODE_SELECT
var _selected_kind := KIND_GROUND  ## 放置/删除共用的当前操作种类
var _air_height := 6  ## 空中编辑平面的世界格 Y，路径两次点击之间可以切换高度。
var _pick_stage := 0  # 0=无选区，1=第一次点击，2=第二次点击并确定区域
var _anchor_voxel: Vector3i = Vector3i.ZERO
var _second_voxel: Vector3i = Vector3i.ZERO
var _blue_voxel: Vector3i = Vector3i.ZERO  ## 当前蓝色轮廓所在格（仅显示，不参与区域计算）
var _second_screen_pos := Vector2.ZERO
var _region: Dictionary = {}
var _pending_extend_axis := -1
var _pending_extend_reverse := false
var _region_extended := false  ## 使用过 X/Y/Z 延长后允许任意位置放置，不再受贴合限制
var _extend_ray_point := Vector3.ZERO  ## 延长时鼠标射线与锚点垂直视线平面的交点
var _red_outline: Node3D
var _blue_outline: Node3D
var _region_outlines: Node3D
var _purple_multimeshes: Array[MultiMesh] = []
var _history: Array[Dictionary] = []
var _future: Array[Dictionary] = []
var _saved_fingerprint := ""
var _last_ui_load_serial := -1
var _world_build_count := 0  ## 诊断计数：用于确认元数据/支撑变更不会触发世界重建
var _right_press_pos := Vector2.ZERO
var _right_down := false
var _marker_kind := PathMarkers.KIND_SPAWN
var _marker_dir := Vector3i(0, 0, 1)
var _marker_mirror := false
var _marker_preview: Dictionary = {}
var _marker_preview_key := ""
var _marker_preview_node: Node3D = null
var _path_start_hit: Dictionary = {}
var _ramp_start_valid := false
var _ramp_start_point := Vector3.ZERO
var _ramp_start_side := Vector3i.ZERO
var _ramp_start_normal := Vector3i(0, 1, 0)
var _live_purple_active := false
var _live_purple_blue := Vector3i.ZERO
var _round_group_id: String = RoundGroups.DEFAULT_ID
var _round_start: int = 1
var _round_count: int = 0  ## 0 表示沿用回合组默认截取长度
var _hit_cache: Dictionary = {}
var _hit_cache_frame := -1
var _hit_cache_serial := -1
var _hit_cache_pos := Vector2(-1.0e9, -1.0e9)
var _hit_cache_cam_origin := Vector3.INF
var _hit_cache_cam_basis := Basis()

static var _resume_state: Dictionary = {}  ## 试玩返回编辑器时一次性恢复的编辑现场




func _ready() -> void:
	Engine.max_fps = 60
	Engine.time_scale = 1.0
	LevelData.ground_distance_limit = EDITOR_GROUND_LIMIT
	_mouse_pos = get_viewport().get_visible_rect().size * 0.5
	_support_voxels = EditorSupport.default_voxels()
	DisplaySettings.apply(get_viewport(), SaveManager.load_data())
	_ui = LevelEditorUI.new()
	_ui.name = "EditorUI"
	add_child(_ui)
	_ui.setup(self)

	var resume := _resume_state
	_resume_state = {}
	if not resume.is_empty():
		_ui.load_cfg(resume.get("cfg", CustomLevelStore.default_cfg()),
			str(resume.get("opened_file_id", "")))
		_support_voxels = EditorSupport.array_to_voxels(resume.get("support", []))
		_round_group_id = str(resume.get("round_group_id", RoundGroups.DEFAULT_ID))
		_round_start = int(resume.get("round_start", 1))
		_round_count = int(resume.get("round_count", 0))
		_air_height = int(resume.get("air_height", 6))
		for item in resume.get("history", []):
			if item is Dictionary:
				_history.append(item)
		for item in resume.get("future", []):
			if item is Dictionary:
				_future.append(item)
		_saved_fingerprint = str(resume.get("saved_fingerprint", ""))
	else:
		_ui.load_cfg(CustomLevelStore.default_cfg())
	_last_ui_load_serial = _ui.get_load_serial()
	_level_cfg = _ui.get_cfg()
	_ground_cache_dirty = true
	_sync_ground_cache()
	_create_persistent_scene()
	if not resume.is_empty() and resume.has("camera"):
		var cam_state: Dictionary = resume["camera"]
		_editor_camera.view_position = cam_state.get("pos", _editor_camera.view_position)
		_editor_camera.yaw = float(cam_state.get("yaw", _editor_camera.yaw))
		_editor_camera.pitch = float(cam_state.get("pitch", _editor_camera.pitch))
		_editor_camera.zoom = float(cam_state.get("zoom", _editor_camera.zoom))
		_editor_camera.update_transform()
	_rebuild_world_geometry()
	_sync_round_state_from_cfg()
	_refresh_round_ui()
	_refresh_validation()
	_ui.set_mode(MODE_PLACE if _mode == MODE_MARKER else _mode)
	if _saved_fingerprint.is_empty():
		mark_saved()
	_update_mode_info()


func _exit_tree() -> void:
	LevelData.ground_distance_limit = LevelData.MAX_GROUND_DISTANCE_CELLS


func on_mode_pressed(mode: int) -> void:
	_clear_preview()
	_clear_selection()
	if mode == MODE_PLACE:
		_enter_place_for_kind(_selected_kind)
		return
	_mode = mode if mode in [MODE_SELECT, MODE_DELETE] else MODE_SELECT
	_ui.set_mode(_mode)
	_ui.set_place_kind(_selected_kind if _selected_kind <= KIND_SUPPORT else -1)
	_ui.set_marker_kind(_selected_kind - KIND_MARKER_OFFSET if _selected_kind >= KIND_MARKER_OFFSET else -1)
	if _mode == MODE_DELETE:
		_ui.set_status("删除模式：只删除「%s」，框选区域后点「确定」" % KIND_NAMES[_selected_kind])
	else:
		_ui.set_status("选择模式：两次点击框选区域（不改动方块）")
	_update_mode_info()


func on_kind_pressed(kind: int) -> void:
	## 底部种类按钮：选中一种方块或方向物件；放置模式进入对应放置流程，
	## 删除模式仅切换删除目标种类，操作只作用于该种类。
	_clear_preview()
	_clear_selection()
	_selected_kind = clampi(kind, KIND_GROUND, KIND_NAMES.size() - 1)
	if _mode == MODE_PLACE or _mode == MODE_MARKER:
		_enter_place_for_kind(_selected_kind)
		return
	_ui.set_place_kind(_selected_kind if _selected_kind <= KIND_SUPPORT else -1)
	_ui.set_marker_kind(_selected_kind - KIND_MARKER_OFFSET if _selected_kind >= KIND_MARKER_OFFSET else -1)
	_ui.set_status(("删除种类：" if _mode == MODE_DELETE else "已选种类：")
		+ KIND_NAMES[_selected_kind] + ("（只删除该种类）" if _mode == MODE_DELETE else ""))
	_update_mode_info()


func _enter_place_for_kind(kind: int) -> void:
	## 按选中种类进入方块框选放置或方向物件专属放置流程（左侧「放置」按钮保持高亮）。
	_selected_kind = clampi(kind, KIND_GROUND, KIND_NAMES.size() - 1)
	if _selected_kind <= KIND_SUPPORT:
		_mode = MODE_PLACE
		_ui.set_place_kind(_selected_kind)
		_ui.set_marker_kind(-1)
		_ui.set_mode(MODE_PLACE)
		_ui.set_status("放置种类：%s（只作用于框选区域内的该种类）" % KIND_NAMES[_selected_kind])
	else:
		_marker_kind = _selected_kind - KIND_MARKER_OFFSET
		_mode = MODE_MARKER
		_ui.set_place_kind(-1)
		_ui.set_mode(MODE_PLACE)
		_ui.set_marker_kind(_marker_kind)
		if AirRoute.is_air(_marker_kind):
			_ui.set_status("空中路径：先点起点，再点终点，可跨高度" if _marker_kind == AirRoute.PATH
				else "单击放置或移动" + PathMarkers.KIND_NAMES[_marker_kind])
			_update_mode_info()
			return
		var start_end_hint := " · 同一平面：左键起点，移动鼠标预览，再次单击终点覆盖完整格子放置（右键取消）"
		_ui.set_status("方向物件：" + PathMarkers.KIND_NAMES[_marker_kind]
			+ (start_end_hint if _marker_kind == PathMarkers.KIND_PATH
				else " · 吸附正方体棱边，先起点边再终点边（右键取消）"
				if _marker_kind == PathMarkers.KIND_RAMP
				else " · 左键预览/放置，R 旋转 90°，Q 对称；不得穿入实心方块"))
	_update_mode_info()


func on_place_kind_pressed(kind: int) -> void:
	## 兼容入口：底部方块按钮直接进入该种类的放置模式。
	_mode = MODE_PLACE
	on_kind_pressed(kind)


func on_marker_kind_pressed(kind: int) -> void:
	## 兼容入口：底部方向物件按钮直接进入该物件的放置模式。
	_mode = MODE_PLACE
	on_kind_pressed(kind + KIND_MARKER_OFFSET)


func toggle_menu() -> void:
	_clear_preview()
	_clear_selection()
	_ui.toggle_menu()
	_apply_camera_input_state()


func _view_focus() -> Vector3:
	if (_level_cfg.get("ground", []) as Array).is_empty():
		return EditorSupport.center(_support_voxels)
	return LevelData.terrain_bounds(_level_cfg).get_center()


func load_editor_cfg(p_cfg: Dictionary, opened_file_id: String = "") -> void:
	## UI 载入新地图/模板/新建/导入的统一入口：清空撤销重做、重置支撑脚手架与交互状态并设为干净基线。
	_ui.load_cfg(p_cfg, opened_file_id)
	_last_ui_load_serial = _ui.get_load_serial()
	_history.clear()
	_future.clear()
	_support_voxels = EditorSupport.default_voxels()
	_round_group_id = RoundGroups.DEFAULT_ID
	_round_start = 1
	_round_count = 0
	_clear_preview()
	_clear_selection()
	_ground_cache_dirty = true
	_sync_ground_cache(true)
	_rebuild_world_geometry()
	_sync_round_state_from_cfg()
	_refresh_round_ui()
	_refresh_validation()
	_mode = MODE_SELECT
	_ui.set_mode(MODE_SELECT)
	_update_mode_info()
	mark_saved()


func on_meta_edited() -> void:
	## 地图 ID / 名称 / 简介文本变化：不重建 3D 世界，只刷新路径、模式说明与校验行。
	_level_cfg = _ui.get_cfg()
	level_id = str(_level_cfg.get("id", "custom"))
	_refresh_validation()
	_update_mode_info()


func save_resume_state() -> void:
	## 进入试玩前保存编辑现场（配置、支撑、历史栈、相机姿态），供试玩返回时原样恢复。
	_resume_state = {
		"cfg": _ui.get_cfg().duplicate(true),
		"opened_file_id": _ui.get_opened_file_id(),
		"support": EditorSupport.voxels_to_array(_support_voxels),
		"round_group_id": _round_group_id,
		"round_start": _round_start,
		"round_count": _round_count,
		"air_height": _air_height,
		"history": _history.duplicate(true),
		"future": _future.duplicate(true),
		"saved_fingerprint": _saved_fingerprint,
		"camera": {
			"pos": _editor_camera.view_position if _editor_camera != null else Vector3.ZERO,
			"yaw": _editor_camera.yaw if _editor_camera != null else 0.0,
			"pitch": _editor_camera.pitch if _editor_camera != null else 0.0,
			"zoom": _editor_camera.zoom if _editor_camera != null else 1.0
		}
	}


func _document_fingerprint() -> String:
	if _ui == null:
		return ""
	var supp: Array[Vector3i] = []
	for v in _support_voxels.keys():
		supp.append(v)
	supp.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		if a.y != b.y:
			return a.y < b.y
		return a.z < b.z
	)
	var s_arr: Array = []
	for v in supp:
		s_arr.append([v.x, v.y, v.z])
	return JSON.stringify(CustomLevelStore.serialize_cfg(_ui.get_cfg())) + "|" + JSON.stringify(s_arr)


func mark_saved() -> void:
	_saved_fingerprint = _document_fingerprint()


func has_unsaved_changes() -> bool:
	if _ui == null:
		return false
	return _document_fingerprint() != _saved_fingerprint


func _snapshot() -> Dictionary:
	return {
		"cfg": _ui.get_cfg().duplicate(true),
		"support": EditorSupport.voxels_to_array(_support_voxels),
		"round_group_id": _round_group_id
	}


func _restore_snapshot(snap: Dictionary) -> void:
	# 撤销只回退编辑内容，不能改变最后实际打开或写入的文件。
	_ui.load_cfg(snap.get("cfg", {}), _ui.get_opened_file_id())
	_last_ui_load_serial = _ui.get_load_serial()
	_support_voxels = EditorSupport.array_to_voxels(snap.get("support", []))
	_round_group_id = str(snap.get("round_group_id", RoundGroups.DEFAULT_ID))
	_ground_cache_dirty = true
	_sync_ground_cache(true)
	_rebuild_world_geometry()
	_sync_round_state_from_cfg()
	_refresh_round_ui()
	_refresh_validation()


func undo() -> void:
	_clear_preview()
	_clear_selection()
	if _history.is_empty():
		_ui.set_status("没有可撤销的操作")
		return
	_future.append(_snapshot())
	_restore_snapshot(_history.pop_back())
	_ui.set_status("已撤销")


func redo() -> void:
	_clear_preview()
	_clear_selection()
	if _future.is_empty():
		_ui.set_status("没有可重做的操作")
		return
	_history.append(_snapshot())
	_restore_snapshot(_future.pop_back())
	_ui.set_status("已重做")


func on_round_group_selected(group_id: String) -> void:
	## 为当前关卡所有出怪口绑定同一个固定回合组，并重置为该组默认截取区间。
	## 仅改波次元数据，不重建 3D 几何；纳入撤销历史。
	if group_id.is_empty() or not RoundGroups.has(group_id):
		return
	var total: int = (RoundGroups.get_group(group_id).get("waves", []) as Array).size()
	var new_count := mini(maxi(1, RoundGroups.default_count(group_id)), maxi(1, total))
	var cfg := _ui.get_cfg()
	var markers: Array = cfg.get("markers", [])
	var already := (_round_group_id == group_id and _round_start == 1 and _round_count == new_count)
	for i in markers.size():
		if markers[i] is Dictionary and PathMarkers.is_spawn(int(markers[i].get("kind", -1))):
			var m: Dictionary = markers[i]
			if str(m.get("round_group", "")) != group_id or int(m.get("round_start", 1)) != 1 \
					or int(m.get("round_count", 0)) != new_count:
				already = false
	if already:
		_refresh_round_ui()
		return
	_push_history()
	_round_group_id = group_id
	_round_start = 1
	_round_count = new_count
	var changed := 0
	for i in markers.size():
		if not (markers[i] is Dictionary):
			continue
		if PathMarkers.is_spawn(int(markers[i].get("kind", -1))):
			markers[i]["round_group"] = group_id
			markers[i]["round_start"] = _round_start
			markers[i]["round_count"] = _round_count
			changed += 1
	cfg["markers"] = markers
	_after_round_meta_change()
	var group: Dictionary = RoundGroups.get_group(group_id)
	_ui.set_status("出怪口回合组：%s（第 %d–%d 回合 / 共 %d，已更新 %d 个出怪口）" % [
		str(group.get("name", group_id)), _round_start,
		_round_start + _round_count - 1, total, changed])


func on_round_range_selected(start: int, count: int) -> void:
	## 从已绑定回合组中截取一段作为本关回合，同步到所有出怪口（仅元数据，不重建 3D）。
	var total: int = (RoundGroups.get_group(_round_group_id).get("waves", []) as Array).size()
	if total <= 0:
		return
	var new_start := clampi(start, 1, total)
	var new_count := clampi(count, 1, total - new_start + 1)
	var cfg := _ui.get_cfg()
	var markers: Array = cfg.get("markers", [])
	var already := (_round_start == new_start and _round_count == new_count)
	for i in markers.size():
		if markers[i] is Dictionary and PathMarkers.is_spawn(int(markers[i].get("kind", -1))):
			if int(markers[i].get("round_start", 1)) != new_start \
					or int(markers[i].get("round_count", 0)) != new_count:
				already = false
	if already:
		_refresh_round_ui()
		return
	_push_history()
	_round_start = new_start
	_round_count = new_count
	var changed := 0
	for i in markers.size():
		if not (markers[i] is Dictionary):
			continue
		if PathMarkers.is_spawn(int(markers[i].get("kind", -1))):
			markers[i]["round_start"] = _round_start
			markers[i]["round_count"] = _round_count
			changed += 1
	cfg["markers"] = markers
	_after_round_meta_change()
	_ui.set_status("出怪口回合区间：第 %d–%d 回合（共 %d 回合，已更新 %d 个出怪口）" % [
		_round_start, _round_start + _round_count - 1, total, changed])


func _after_round_meta_change() -> void:
	_refresh_round_ui()
	_refresh_validation()
	_update_mode_info()


func _sync_round_state_from_cfg() -> void:
	## 从第一个出怪口读回回合组绑定；无出怪口时保留当前下拉框选择，只按组上限夹取区间。
	var cfg := _ui.get_cfg()
	var group_id := _round_group_id
	var found_spawn := false
	for entry in cfg.get("markers", []):
		if entry is Dictionary and PathMarkers.is_spawn(int(entry.get("kind", -1))):
			found_spawn = true
			var rg := str(entry.get("round_group", ""))
			if not rg.is_empty() and RoundGroups.has(rg):
				group_id = rg
			elif group_id.is_empty():
				group_id = RoundGroups.DEFAULT_ID
			break
	if not RoundGroups.has(group_id):
		group_id = RoundGroups.DEFAULT_ID
	_round_group_id = group_id
	var total: int = maxi(1, (RoundGroups.get_group(group_id).get("waves", []) as Array).size())
	if found_spawn:
		var r := RoundGroups.spawn_range(cfg)
		_round_start = clampi(int(r[0]), 1, total)
		_round_count = clampi(int(r[1]), 0, total)
	else:
		_round_start = clampi(_round_start, 1, total)
		_round_count = clampi(_round_count, 0, total)


func _refresh_round_ui() -> void:
	var total: int = maxi(1, (RoundGroups.get_group(_round_group_id).get("waves", []) as Array).size())
	_ui.set_round_group_option(_round_group_id, total)
	_ui.set_round_range(_round_start,
		_round_count if _round_count > 0 else RoundGroups.default_count(_round_group_id), total)


func on_cfg_changed(refresh_ui: bool = false) -> void:
	## 外部配置变动后的完整同步：重建世界几何并刷新校验行；不覆盖操作反馈提示。
	if refresh_ui:
		_ui.refresh_lists()
	_ground_cache_dirty = true
	_sync_ground_cache(true)
	_level_cfg = _ui.get_cfg()
	_clear_preview()
	_rebuild_world_geometry()
	_sync_round_state_from_cfg()
	_refresh_round_ui()
	_refresh_validation()
	_update_mode_info()


func _refresh_validation() -> void:
	## 常驻校验行：地面裁剪按正式关卡 5 格口径检查，不受编辑器全量地面显示影响。
	var cfg := _ui.get_cfg()
	var geom_errors := _geometry_errors(cfg)
	if not geom_errors.is_empty():
		_ui.set_validation("预览限制：" + geom_errors[0], true)
		return
	var errors := CustomLevelStore.validate(cfg, LevelData.MAX_GROUND_DISTANCE_CELLS)
	if errors.is_empty():
		_ui.set_validation("配置有效，可保存或试玩", false)
	else:
		_ui.set_validation("待修正：" + errors[0], true)


func _push_history() -> void:
	_history.append(_snapshot())
	if _history.size() > HISTORY_LIMIT:
		_history.pop_front()
	_future.clear()


func _geometry_errors(cfg: Dictionary) -> Array[String]:
	## 仅拦截会导致 3D 预览构建失败的配置；空地面/空路径是新建关卡的合法编辑态。
	var errors: Array[String] = []
	for b in cfg.get("ground", []):
		if int(b.get("w", 0)) <= 0 or int(b.get("h", 0)) <= 0 or int(b.get("d", 0)) <= 0:
			errors.append("存在尺寸非正的地面盒")
			return errors
	var path: Array = cfg.get("path", [])
	if path.size() >= 2:
		for i in range(1, path.size()):
			if Vector3(path[i]).distance_to(Vector3(path[i - 1])) < 0.01:
				errors.append("存在重合的路径点")
				return errors
		if Vector2(path[0].x - path[1].x, path[0].z - path[1].z).length() < 0.01:
			errors.append("路径首段必须水平")
			return errors
		var last := path.size() - 1
		if Vector2(path[last].x - path[last - 1].x, path[last].z - path[last - 1].z).length() < 0.01:
			errors.append("路径末段必须水平")
			return errors
	return errors


func _create_persistent_scene() -> void:
	## 创建一次常驻相机、出生/终点模块、LevelWorld 宿主、支撑容器与三套选择轮廓，后续原位复用。
	var spawn_node := SpawnPointScene.instantiate()
	spawn_node.name = "SpawnPoint"
	add_child(spawn_node)
	var goal_node := GoalPointScene.instantiate()
	goal_node.name = "GoalPoint"
	add_child(goal_node)
	_editor_camera = EditorCamera.new()
	_editor_camera.name = "EditorCamera"
	add_child(_editor_camera)
	var initial_pos := Vector3(3.2 * U, 14.5 * U, -2.5 * U)
	_editor_camera.setup_first_person(initial_pos, _view_focus(), AABB())
	_editor_camera.make_current()
	_apply_camera_input_state()
	_world = LevelWorld.new()
	_world.name = "LevelWorld"
	add_child(_world)
	_world.setup(self, true, false)  # 不创建游戏内 PlayerView，编辑器使用常驻 _editor_camera
	_support_root = Node3D.new()
	_support_root.name = "SupportRoot"
	add_child(_support_root)
	_red_outline = _make_voxel_outline(RED_OUTLINE, 1.05)
	_blue_outline = _make_voxel_outline(BLUE_OUTLINE, 1.05)
	_red_outline.visible = false
	_blue_outline.visible = false
	add_child(_red_outline)
	add_child(_blue_outline)
	_create_purple_outlines()


func _create_purple_outlines() -> void:
	## 常驻紫色外框：3 个轴向 MultiMesh 各 4 根长棱，后续只改实例数与变换，不销毁节点。
	_region_outlines = Node3D.new()
	_region_outlines.name = "PurpleRegionOutlines"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = PURPLE_OUTLINE
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	mat.render_priority = 1
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	_purple_multimeshes.clear()
	for axis in 3:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = bar
		mm.instance_count = 0
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_region_outlines.add_child(inst)
		_purple_multimeshes.append(mm)
	_region_outlines.visible = false
	add_child(_region_outlines)


func _clear_preview() -> void:
	## 清除方向物件两段式预览状态（切换模式、取消或确认后调用）。
	_marker_preview = {}
	_marker_preview_key = ""
	_path_start_hit = {}
	_ramp_start_valid = false
	if _marker_preview_node != null:
		if _marker_preview_node.get_parent() != null:
			_marker_preview_node.get_parent().remove_child(_marker_preview_node)
		_marker_preview_node.queue_free()
		_marker_preview_node = null


func _rebuild_world_geometry(refresh_support: bool = true) -> void:
	## 地面/方向物件结构变化时原位重建 LevelWorld 产物（相机与场景包装常驻不动）。
	## refresh_support=false 用于只改方向物件：支撑网格与地面缓存均无需重算。
	_world_build_count += 1
	_level_cfg = _ui.get_cfg()
	level_id = str(_level_cfg.get("id", "custom"))
	LevelData.ground_distance_limit = EDITOR_GROUND_LIMIT
	_sync_ground_cache()
	if _world != null and _geometry_errors(_level_cfg).is_empty():
		_world.clear_build()
		_world.build(_level_cfg)
	if refresh_support:
		_rebuild_support_visual()
	_refresh_selection_visuals()


func _rebuild_preview(refresh_ui: bool = false) -> void:
	## 兼容入口：完整重建预览并同步校验。
	on_cfg_changed(refresh_ui)


func _rebuild_support_visual() -> void:
	## 只刷新支撑方块视觉与贴合剔除关系，不影响 LevelWorld。
	if _support_root == null or not is_instance_valid(_support_root):
		return
	for child in _support_root.get_children():
		_support_root.remove_child(child)
		child.free()
	var vis := EditorSupport.build_visual(_support_voxels, _ground_voxels_cache)
	for child in vis.get_children():
		vis.remove_child(child)
		_support_root.add_child(child)
	vis.free()
	_geometry_revision += 1


func _apply_camera_input_state() -> void:
	var menu_open := _ui != null and _ui.is_menu_open()
	if _editor_camera != null:
		var active := not menu_open
		_editor_camera.set_process(active)
		_editor_camera.set_process_unhandled_input(active)


func _make_voxel_outline(color: Color, thickness: float = 0.55) -> Node3D:
	var root := Node3D.new()
	root.name = "VoxelOutline"
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var h := U * 0.5 + 0.15
	var t := thickness
	for sy in [-h, h]:
		for sz in [-h, h]:
			_add_bar(root, bar, mat, Vector3(U + t, t, t), Vector3(0.0, sy, sz))
	for sx in [-h, h]:
		for sz in [-h, h]:
			_add_bar(root, bar, mat, Vector3(t, U + t, t), Vector3(sx, 0.0, sz))
	for sx in [-h, h]:
		for sy in [-h, h]:
			_add_bar(root, bar, mat, Vector3(t, t, U + t), Vector3(sx, sy, 0.0))
	return root


func _add_bar(parent: Node3D, mesh: BoxMesh, mat: Material, size: Vector3, pos: Vector3) -> void:
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = mat
	inst.transform = Transform3D(Basis().scaled(size), pos)
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(inst)


func _sync_ground_cache(force: bool = false) -> void:
	## 维护地面体素 Dictionary 缓存；外部 load_cfg 换图或显式标脏时重建一次，平时 O(1) 早退。
	if _ui == null:
		return
	if not force and not _ground_cache_dirty and _last_ui_load_serial == _ui.get_load_serial():
		return
	_level_cfg = _ui.get_cfg()
	_ground_voxels_cache = VoxelOps.voxels_from_boxes(_level_cfg.get("ground", []))
	_ground_cache_dirty = false
	_last_ui_load_serial = _ui.get_load_serial()
	_ui.set_ground_count(_ground_voxels_cache.size())
	_geometry_revision += 1


func _pointer_hit() -> Dictionary:
	## 每帧/每次相机与光标状态最多计算一次：体素 DDA 同时拾取真实地面与支撑方块，取最近命中。
	if _mode in [MODE_MARKER, MODE_DELETE] and AirRoute.is_air(_selected_kind - KIND_MARKER_OFFSET):
		# 空中放置/删除直接拾取所选高度的水平面，不需要在航点下堆支撑方块。
		var plane := Plane(Vector3.UP, (_air_height + 0.5) * U)
		var point: Variant = plane.intersects_ray(_editor_camera.project_ray_origin(_mouse_pos),
			_editor_camera.project_ray_normal(_mouse_pos))
		if point == null:
			return {}
		var cell := Vector3i(floori(point.x / U), _air_height, floori(point.z / U))
		if not AirRoute.valid_cell(cell):
			return {}
		return {"voxel": cell, "normal": Vector3i.UP, "hit": point, "support": false}
	_sync_ground_cache()
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return {}
	var frame := Engine.get_process_frames()
	var cam_pos := cam.global_position
	var cam_basis := cam.global_transform.basis
	if _hit_cache_frame == frame and _hit_cache_serial == _geometry_revision \
			and _hit_cache_pos.distance_squared_to(_mouse_pos) < 0.0001 \
			and _hit_cache_cam_origin.distance_squared_to(cam_pos) < 0.000001 \
			and _hit_cache_cam_basis.is_equal_approx(cam_basis):
		return _hit_cache.duplicate()
	var origin := cam.project_ray_origin(_mouse_pos)
	var direction := cam.project_ray_normal(_mouse_pos)
	_hit_cache = _raycast_voxels_dda(origin, direction)
	_hit_cache_frame = frame
	_hit_cache_serial = _geometry_revision
	_hit_cache_pos = _mouse_pos
	_hit_cache_cam_origin = cam_pos
	_hit_cache_cam_basis = cam_basis
	return _hit_cache.duplicate()


func _raycast_voxels_dda(origin: Vector3, direction: Vector3) -> Dictionary:
	## Amanatides & Woo 体素步进射线：只访问射线穿过的格子，复杂度 O(射线穿过格数) 而非 O(体素总数)。
	## 地面与支撑块均对齐整数格立方体 [v*U, (v+1)*U]；同格同时存在时地面优先（support=false）。
	var dir := direction.normalized()
	if dir.length_squared() < 0.000001:
		return {}
	var grid_origin := origin / U + dir * 0.00001  # 微偏移消除恰在格线面上的并列判定抖动
	var cell := Vector3i(
		int(floorf(grid_origin.x)), int(floorf(grid_origin.y)), int(floorf(grid_origin.z)))
	var step := Vector3i(
		1 if dir.x > 0.0 else (-1 if dir.x < 0.0 else 0),
		1 if dir.y > 0.0 else (-1 if dir.y < 0.0 else 0),
		1 if dir.z > 0.0 else (-1 if dir.z < 0.0 else 0))
	var t_delta := Vector3(
		1.0 / absf(dir.x) if absf(dir.x) > 1.0e-12 else INF,
		1.0 / absf(dir.y) if absf(dir.y) > 1.0e-12 else INF,
		1.0 / absf(dir.z) if absf(dir.z) > 1.0e-12 else INF)
	var t_max := Vector3.INF
	for axis in 3:
		if step[axis] > 0:
			t_max[axis] = (float(cell[axis] + 1) - grid_origin[axis]) * t_delta[axis]
		elif step[axis] < 0:
			t_max[axis] = (grid_origin[axis] - float(cell[axis])) * t_delta[axis]
	var normal := Vector3i.ZERO
	var t_enter := 0.0
	for _i in MAX_PICK_CELLS:
		if _ground_voxels_cache.has(cell) or _support_voxels.has(cell):
			var n := normal
			if n == Vector3i.ZERO:
				var ax := 0
				if absf(dir.y) > absf(dir[ax]):
					ax = 1
				if absf(dir.z) > absf(dir[ax]):
					ax = 2
				n = Vector3i.ZERO
				n[ax] = -1 if dir[ax] > 0.0 else 1
			return {
				"voxel": cell, "normal": n,
				"hit": origin + dir * (t_enter * U),
				"support": not _ground_voxels_cache.has(cell)
			}
		var axis := 0
		if t_max.y < t_max[axis]:
			axis = 1
		if t_max.z < t_max[axis]:
			axis = 2
		t_enter = t_max[axis]
		if t_enter * U > float(MAX_PICK_CELLS) * U or is_inf(t_enter):
			break
		cell[axis] += step[axis]
		t_max[axis] += t_delta[axis]
		normal = Vector3i.ZERO
		normal[axis] = -step[axis]
	return {}


func _can_place_at(voxel: Vector3i) -> bool:
	## 单格贴合判定（供外部诊断）：目标格为空且六邻域存在地面或支撑方块。
	_sync_ground_cache()
	if _ground_voxels_cache.has(voxel) or _support_voxels.has(voxel):
		return false
	return EditorSupport.is_supported(voxel, _ground_voxels_cache, _support_voxels)


func _process(_delta: float) -> void:
	if _ui == null or _ui.is_menu_open() or _right_down:
		return
	if _pending_extend_axis >= 0:
		_update_live_extend()
		return
	if _mode == MODE_MARKER:
		_update_marker_preview()
		return
	var hit_mode := _pointer_hit()
	if _pick_stage == 1:
		# 蓝色轮廓尚未固定：实时跟随鼠标指向的方块（放置模式取表面外侧格）。
		if hit_mode.is_empty():
			if _blue_outline != null:
				_blue_outline.visible = false
			if _live_purple_active:
				_live_purple_active = false
				_clear_region_outlines()
				_update_mode_info()
		else:
			var hover_voxel: Vector3i = hit_mode["voxel"]
			if _mode == MODE_PLACE:
				hover_voxel += hit_mode["normal"]
			_blue_voxel = hover_voxel
			if _blue_outline != null:
				_blue_outline.visible = true
				_blue_outline.position = _voxel_center(_blue_voxel)
			# 放置模式两次选择之间实时显示锚点到当前蓝格的紫色区域轮廓。
			if _mode == MODE_PLACE and (not _live_purple_active or _blue_voxel != _live_purple_blue):
				_refresh_live_pick_purple()
	if _mode == MODE_DELETE and AirRoute.is_air(_selected_kind - KIND_MARKER_OFFSET):
		_ui.update_air_target(hit_mode.get("voxel"))
	elif hit_mode.is_empty():
		_ui.update_target_info(null, Vector3i.ZERO, false, false, false)
	else:
		_ui.update_target_info(hit_mode["voxel"], hit_mode["normal"], false,
			bool(hit_mode["support"]), true)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		if _ui.is_confirmation_open():
			_ui.cancel_pending()
		elif _ui.is_menu_open():
			toggle_menu()
		elif _pick_stage > 0 or not _marker_preview.is_empty() \
				or not _path_start_hit.is_empty() or _ramp_start_valid:
			_clear_preview()
			_clear_selection()
			_ui.set_status("已取消当前选区/预览")
		else:
			_ui.guard_unsaved("返回主菜单", func():
				get_tree().change_scene_to_file(MAIN_MENU_SCENE)
			)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var focus: Control = get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is SpinBox or focus is TextEdit:
			return
		if event.keycode == KEY_S and (event.ctrl_pressed or event.meta_pressed):
			_ui.save_current()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_0:
			on_place_kind_pressed(KIND_SUPPORT)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_1:
			on_place_kind_pressed(KIND_GROUND)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_E:
			toggle_menu()
			get_viewport().set_input_as_handled()
		elif event.keycode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT] and not _ui.is_menu_open() \
				and AirRoute.is_air(_selected_kind - KIND_MARKER_OFFSET):
			shift_air_height(1 if event.keycode == KEY_BRACKETRIGHT else -1)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_R:
			_rotate_current_object()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_Q:
			_mirror_current_object()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_Z and (event.ctrl_pressed or event.meta_pressed):
			undo()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_Y and (event.ctrl_pressed or event.meta_pressed):
			redo()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		_mouse_pos = event.position
		return
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event
	_mouse_pos = mb.position
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if mb.pressed:
			_right_down = true
			_right_press_pos = mb.position
		elif _right_down:
			_right_down = false
			if mb.position.distance_to(_right_press_pos) < 6.0:
				if not _ui.is_menu_open() and get_viewport().gui_get_hovered_control() == null:
					if _mode == MODE_MARKER and (not _marker_preview.is_empty() \
							or not _path_start_hit.is_empty() or _ramp_start_valid):
						_clear_preview()
						_ui.set_status("已取消方向物件预览")
					elif _mode != MODE_MARKER and _pick_stage >= 1:
						_clear_selection()
						_ui.set_status("已取消选区")
		return
	if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
		if _ui.is_menu_open() or get_viewport().gui_get_hovered_control() != null:
			return
		if _mode == MODE_MARKER:
			_handle_marker_click(mb.position)
		else:
			_handle_region_click(mb.position)


func shift_air_height(amount: int) -> void:
	_air_height = clampi(_air_height + amount, -AirRoute.LIMIT, AirRoute.LIMIT)
	_update_mode_info()


func _air_marker(cell: Vector3i) -> Dictionary:
	if _marker_kind == AirRoute.PATH:
		if _path_start_hit.is_empty() or _path_start_hit["voxel"] == cell:
			return PathMarkers.make(AirRoute.SPAWN, cell, Vector3i.UP, Vector3i.FORWARD)
		var segment := PathMarkers.make(AirRoute.PATH, _path_start_hit["voxel"], Vector3i.UP, Vector3i.FORWARD)
		segment["end_voxel"] = cell
		return segment
	return PathMarkers.make(_marker_kind, cell, Vector3i.UP, Vector3i.FORWARD)


func _preview_air_marker() -> void:
	var hit := _pointer_hit()
	_ui.update_air_target(hit.get("voxel"), _path_start_hit.get("voxel"))
	if hit.is_empty():
		if _marker_preview_node != null:
			_marker_preview_node.visible = false
		return
	var key := str(hit["voxel"]) + "|" + str(_path_start_hit.get("voxel"))
	if _marker_preview_key != key:
		_marker_preview_key = key
		_refresh_marker_preview_node(_air_marker(hit["voxel"]))
	if _marker_preview_node != null:
		_marker_preview_node.visible = true


func _place_air_marker() -> void:
	var hit := _pointer_hit()
	if hit.is_empty():
		_ui.set_status("请将镜头朝向所选高度平面，或用 [ ] 改变高度", true)
		return
	var cell: Vector3i = hit["voxel"]
	if _marker_kind == AirRoute.PATH:
		if _path_start_hit.is_empty():
			_path_start_hit = hit
			_ui.set_status("起点 %s，点击终点连接，右键取消" % cell)
			_update_mode_info()
			return
		if cell == _path_start_hit["voxel"]:
			_ui.set_status("空中路径的起终点不能重合", true)
			return
	if _commit_marker(_air_marker(cell)):
		_clear_preview()
		_update_mode_info()


func _marker_key_from(m: Dictionary) -> String:
	var v: Vector3i = m["voxel"]
	var n: Vector3i = m["normal"]
	var d: Vector3i = m["dir"]
	return "%d|%d,%d,%d|%d,%d,%d|%d,%d,%d|%s" % [
		int(m["kind"]), v.x, v.y, v.z, n.x, n.y, n.z, d.x, d.y, d.z,
		str(bool(m["mirror"]))]


func _marker_from_hit(hit: Dictionary) -> Dictionary:
	var normal: Vector3i = hit["normal"]
	return PathMarkers.make(_marker_kind, hit["voxel"], normal,
		PathMarkers.snap_dir(_marker_dir, normal), _marker_mirror)


func _active_marker_normal() -> Vector3i:
	if not _marker_preview.is_empty():
		return _marker_preview["normal"]
	var hit := _pointer_hit()
	if not hit.is_empty():
		return hit["normal"]
	return Vector3i(0, 1, 0)


func _update_marker_preview() -> void:
	if AirRoute.is_air(_marker_kind):
		_preview_air_marker()
		return
	## 方向物件模式：未固定预览时随鼠标指向的面实时显示完整外貌；固定后保持不动。
	## 路径模式选定起点后，实时预览起点→鼠标指向终点的拉伸路径。
	if _marker_kind == PathMarkers.KIND_RAMP and _ramp_start_valid:
		var ramp_hit := _pointer_hit()
		if ramp_hit.is_empty():
			if _marker_preview_node != null:
				_marker_preview_node.visible = false
			_ui.update_target_info(null, Vector3i.ZERO,false, false, false)
			return
		var edge := _snap_to_cube_edge(ramp_hit)
		var end_pt: Vector3 = edge["point"] if not edge.is_empty() else _ramp_start_point
		var ramp_m := PathMarkers.make_ramp(_ramp_start_point, end_pt,
			_ramp_start_side, _ramp_start_normal)
		var ramp_key := str(_ramp_start_point) + "|" + str(end_pt) \
			+ "|" + str(_ramp_start_side) + "|" + str(_ramp_start_normal)
		if ramp_key != _marker_preview_key:
			_marker_preview_key = ramp_key
			_refresh_marker_preview_node(ramp_m)
		if _marker_preview_node != null:
			_marker_preview_node.visible = true
		_ui.update_target_info(ramp_hit["voxel"], ramp_hit["normal"],true,
			bool(ramp_hit.get("support", false)), true)
		return
	if _marker_kind == PathMarkers.KIND_PATH and not _path_start_hit.is_empty():
		var seg_hit := _pointer_hit()
		var ends := _plane_path_points(seg_hit)
		if ends.is_empty():
			if _marker_preview_node != null:
				_marker_preview_node.visible = false
			if seg_hit.is_empty():
				_ui.update_target_info(null, Vector3i.ZERO,false, false, false)
			return
		var a: Vector3 = ends["a"]
		var b: Vector3 = ends["b"]
		var seg := PathMarkers.make_segment(a, b, ends["n"], "", 1, 0, ends["side"])
		var key := str(a) + "|" + str(b) + "|" + str(ends["n"]) + "|" + str(ends["side"])
		if key != _marker_preview_key:
			_marker_preview_key = key
			_refresh_marker_preview_node(seg)
		if _marker_preview_node != null:
			_marker_preview_node.visible = true
		_ui.update_target_info(seg_hit["voxel"], seg_hit["normal"],true,
			bool(seg_hit.get("support", false)), true)
		return
	var hit := _pointer_hit()
	if _marker_preview.is_empty():
		if hit.is_empty():
			if _marker_preview_node != null:
				_marker_preview_node.visible = false
			_marker_preview_key = ""
			_ui.update_target_info(null, Vector3i.ZERO,false, false, false)
			return
		var hover := _marker_from_hit(hit)
		var key := _marker_key_from(hover)
		if key != _marker_preview_key:
			_marker_preview_key = key
			_refresh_marker_preview_node(hover)
		if _marker_preview_node != null:
			_marker_preview_node.visible = true
		_ui.update_target_info(hit["voxel"], hit["normal"],false,
			bool(hit.get("support", false)), true)
	else:
		if _marker_preview_node != null:
			_marker_preview_node.visible = true
		if hit.is_empty():
			_ui.update_target_info(null, Vector3i.ZERO,true, false, false)
		else:
			_ui.update_target_info(hit["voxel"], hit["normal"],true,
				bool(hit.get("support", false)), true)


func _refresh_marker_preview_node(m: Dictionary = {}) -> void:
	if _marker_preview_node != null:
		remove_child(_marker_preview_node)
		_marker_preview_node.queue_free()
		_marker_preview_node = null
	var marker := m if not m.is_empty() else _marker_preview
	if marker.is_empty() or not PathMarkers.is_valid(marker):
		return
	var solid_voxels := _ground_solid_voxels()
	_marker_preview_node = PathMarkers.build_visual(marker, solid_voxels)
	_marker_preview_node.name = "MarkerPreview"
	add_child(_marker_preview_node)


func _ground_solid_voxels() -> Dictionary:
	_sync_ground_cache()
	return _ground_voxels_cache


func _handle_marker_click(_screen_pos: Vector2) -> void:
	if AirRoute.is_air(_marker_kind):
		_place_air_marker()
		return
	## 路径改为起点→终点直连；其余方向物件仍为第一次预览、再次单击同一面放置。
	if _marker_kind == PathMarkers.KIND_PATH:
		_handle_path_segment_click()
		return
	if _marker_kind == PathMarkers.KIND_RAMP:
		_handle_ramp_click()
		return
	var hit := _pointer_hit()
	if hit.is_empty():
		_clear_preview()
		_ui.set_status("已取消方向物件预览")
		return
	var m := _marker_from_hit(hit)
	var key := _marker_key_from(m)
	if not _marker_preview.is_empty() and _marker_preview_key == key:
		if _commit_marker(m):
			_clear_preview()
		return
	_marker_preview = m
	_marker_preview_key = key
	_marker_dir = m["dir"]
	_refresh_marker_preview_node(m)
	_ui.set_status("已预览" + PathMarkers.KIND_NAMES[int(m["kind"])]
		+ "（完整外貌）：R 旋转 90°、Q 对称，再次单击同一面放置")
	get_viewport().set_input_as_handled()


func _snap_to_cube_edge(hit: Dictionary) -> Dictionary:
	## 将鼠标命中点吸附到所在 1×1×1 正方体 12 条棱的中点（完整格子）：
	## 两条轴落在格线上，自由轴落在格中心，端边沿自由轴宽 3 格且两端恰好落在格线上。
	var p: Vector3 = hit["hit"]
	var v: Vector3i = hit["voxel"]
	var base := Vector3(v) * U
	var best_dist := INF
	var best_point := Vector3.ZERO
	var best_axis := Vector3i.ZERO
	for free_axis in 3:
		var fixed: Array[int] = [0, 1, 2]
		fixed.erase(free_axis)
		for a_value in [0.0, 1.0]:
			for b_value in [0.0, 1.0]:
				var q := p
				q[fixed[0]] = base[fixed[0]] + a_value * U
				q[fixed[1]] = base[fixed[1]] + b_value * U
				q[free_axis] = (float(v[free_axis]) + 0.5) * U
				var dist := q.distance_to(p)
				if dist < best_dist:
					best_dist = dist
					best_point = q
					best_axis = Vector3i(
						1 if free_axis == 0 else 0,
						1 if free_axis == 1 else 0,
						1 if free_axis == 2 else 0)
	return {"point": best_point, "axis": best_axis, "dist": best_dist}


func _handle_ramp_click() -> void:
	## 倾斜路径：起点与终点都吸附在正方体棱边上（宽 3 格的端边），两段式放置。
	var hit := _pointer_hit()
	if hit.is_empty():
		_clear_preview()
		_ui.set_status("已取消倾斜路径放置")
		return
	var edge := _snap_to_cube_edge(hit)
	if edge.is_empty():
		_ui.set_status("无法吸附到正方体棱边", true)
		return
	var pt: Vector3 = edge["point"]
	var side: Vector3i = edge["axis"]
	if not _ramp_start_valid:
		_ramp_start_valid = true
		_ramp_start_point = pt
		_ramp_start_side = side
		_ramp_start_normal = hit["normal"]
		_marker_preview_key = ""
		_ui.set_status("已选定倾斜路径起点边：" + str(pt)
			+ " · 移动鼠标预览，再次单击终点边放置（右键取消）")
		get_viewport().set_input_as_handled()
		return
	if _ramp_start_point.distance_to(pt) < 0.01:
		_ui.set_status("终点边与起点边重合，请选择另一条棱边", true)
		return
	if (side as Vector3i) != _ramp_start_side:
		_ui.set_status("终点棱边方向须与起点一致（宽 3 格端边对齐）", true)
		return
	var ramp := PathMarkers.make_ramp(_ramp_start_point, pt,
		_ramp_start_side, _ramp_start_normal)
	if _commit_marker(ramp):
		_clear_preview()
		_ui.set_status("已放置倾斜路径：宽 3 格，%s → %s" % [str(_ramp_start_point), str(pt)])
	get_viewport().set_input_as_handled()


func _plane_path_points(end_hit: Dictionary) -> Dictionary:
	## 平面路径起终点基于正方体棱边/格线对齐：须同法线、同端边轴(side)，沿移动方向至少 1 格。
	if _path_start_hit.is_empty() or end_hit.is_empty():
		return {}
	var n: Variant = _path_start_hit.get("normal")
	if not (n is Vector3i) or (end_hit["normal"] as Vector3i) != (n as Vector3i):
		return {}
	var start_edge: Dictionary = _path_start_hit.get("edge", {})
	if start_edge.is_empty():
		return {}
	var end_edge := _snap_to_cube_edge(end_hit)
	if end_edge.is_empty():
		return {}
	var side: Vector3i = start_edge["axis"]
	if (end_edge["axis"] as Vector3i) != side:
		return {}
	var a: Vector3 = start_edge["point"]
	var b: Vector3 = end_edge["point"]
	var nv := Vector3(n as Vector3i)
	var sv := Vector3(side)
	var delta := (b - a) - sv * (b - a).dot(sv)
	if absf((b - a).dot(nv)) > 0.01 or delta.length() < U - 0.01:
		return {}
	return {"a": a, "b": b, "n": n as Vector3i, "side": side}


func _handle_path_segment_click() -> void:
	## 平面路径：首次点击吸附起点棱，移动鼠标实时预览，再次单击同平面同端边方向的终点放置。
	var hit := _pointer_hit()
	if hit.is_empty():
		_clear_preview()
		_ui.set_status("已取消路径放置")
		return
	if _path_start_hit.is_empty():
		var edge0 := _snap_to_cube_edge(hit)
		_path_start_hit = {
			"edge": edge0, "normal": hit["normal"], "voxel": hit["voxel"],
			"hit": hit["hit"], "support": hit.get("support", false)
		}
		_marker_preview_key = ""
		_ui.set_status("已选定平面路径起点棱：" + str(edge0["point"])
			+ " · 请选择同平面、同端边方向的终点（最短 1 格，右键取消）")
		get_viewport().set_input_as_handled()
		return
	var ends := _plane_path_points(hit)
	if ends.is_empty():
		_ui.set_status("终点须与起点同平面、同端边方向且至少 1 格（跨高度请使用倾斜路径）", true)
		return
	var seg := PathMarkers.make_segment(ends["a"], ends["b"], ends["n"], "", 1, 0, ends["side"])
	if _commit_marker(seg):
		_clear_preview()
		_ui.set_status("已放置平面路径：%s → %s（%.1f 格，正方体棱边对齐）" % [
			str(ends["a"]), str(ends["b"]), ends["a"].distance_to(ends["b"]) / U])
	get_viewport().set_input_as_handled()


func _commit_marker(m: Dictionary) -> bool:
	## 方向物件不得穿入实心方块；穿墙放置直接拒绝，保证怪物路径始终贴外表面。
	var cfg := _ui.get_cfg()
	var is_air := AirRoute.is_air(int(m["kind"]))
	if is_air:
		if not AirRoute.valid_marker(m) or AirRoute.blocked(m, cfg["ground"]):
			_ui.set_status("空中坐标无效或净空不足，请调整高度", true)
			return false
	elif PathMarkers.marker_hits_solid(m, _ground_solid_voxels()):
		_ui.set_status("路径穿过实心方块，请沿外表面放置（避免穿墙）", true)
		return false
	if PathMarkers.is_spawn(int(m["kind"])):
		m["round_group"] = _round_group_id
		m["round_start"] = _round_start
		m["round_count"] = _round_count if _round_count > 0 \
			else RoundGroups.default_count(_round_group_id)
	var markers: Array = cfg.get("markers", [])
	if int(m["kind"]) == PathMarkers.KIND_CORNER:
		m = PathMarkers.infer_corner(m, markers)
	var idx := -1
	for i in markers.size():
		if not (markers[i] is Dictionary):
			continue
		var old := PathMarkers.from_cfg(markers[i])
		if is_air or AirRoute.is_air(int(old["kind"])):
			# 起终点各一个；同一起点的航段可重画，不覆盖同格出怪口或地面物件。
			if old["kind"] == m["kind"] and (m["kind"] != AirRoute.PATH or old["voxel"] == m["voxel"]):
				idx = i
				break
			continue
		if (old["normal"] as Vector3i) != (m["normal"] as Vector3i):
			continue
		var same_pos := false
		if PathMarkers.has_segment(m) or PathMarkers.has_segment(old):
			if PathMarkers.has_segment(m) and PathMarkers.has_segment(old):
				same_pos = (old["start"] as Vector3).distance_to(m["start"]) < 0.2 \
					and (old["end"] as Vector3).distance_to(m["end"]) < 0.2
		else:
			same_pos = (old["voxel"] as Vector3i) == (m["voxel"] as Vector3i)
		if same_pos:
			# 拐点允许与路径/终点/出怪口重合；同组（拐点与拐点、其余彼此）才替换。
			var old_is_corner := int(old["kind"]) == PathMarkers.KIND_CORNER
			var new_is_corner := int(m["kind"]) == PathMarkers.KIND_CORNER
			if old_is_corner == new_is_corner:
				idx = i
				break
	_push_history()
	if idx >= 0:
		markers[idx] = PathMarkers.to_cfg(m)
		_ui.set_status("已替换" + PathMarkers.KIND_NAMES[int(m["kind"])])
	else:
		markers.append(PathMarkers.to_cfg(m))
		_ui.set_status("已放置" + PathMarkers.KIND_NAMES[int(m["kind"])])
	cfg["markers"] = markers
	# 方向物件提交只重建世界路径/平台/物件，支撑网格与地面体素缓存保持不变，也不覆盖操作提示。
	_rebuild_world_geometry(false)
	_refresh_validation()
	return true


func _rotate_current_object() -> void:
	if _mode == MODE_MARKER and AirRoute.is_air(_marker_kind):
		_ui.set_status("航向由空中路径起终点决定")
		return
	if _mode == MODE_MARKER and ((_marker_kind == PathMarkers.KIND_PATH \
			and not _path_start_hit.is_empty()) or (_marker_kind == PathMarkers.KIND_RAMP \
			and _ramp_start_valid)):
		_ui.set_status("路径方向由起点与终点直接决定，无需旋转")
		return
	if _mode == MODE_MARKER:
		var normal := _active_marker_normal()
		_marker_dir = PathMarkers.rotate_dir(_marker_dir, normal, 1)
		if not _marker_preview.is_empty():
			_marker_preview["dir"] = PathMarkers.snap_dir(_marker_dir, normal)
			_marker_preview_key = _marker_key_from(_marker_preview)
			_refresh_marker_preview_node()
		else:
			_marker_preview_key = ""
		_ui.set_status("已旋转 90°：移动方向 " + str(_marker_dir))
		_update_mode_info()
	elif _pick_stage == 2:
		_transform_region(true, false)
		_ui.set_status("已旋转选定区域 90°")
		get_viewport().set_input_as_handled()


func _mirror_current_object() -> void:
	if _mode == MODE_MARKER and AirRoute.is_air(_marker_kind):
		_ui.set_status("航向由空中路径起终点决定")
		return
	if _mode == MODE_MARKER and ((_marker_kind == PathMarkers.KIND_PATH \
			and not _path_start_hit.is_empty()) or (_marker_kind == PathMarkers.KIND_RAMP \
			and _ramp_start_valid)):
		_ui.set_status("路径方向由起点与终点直接决定，无需镜像")
		return
	if _mode == MODE_MARKER:
		_marker_mirror = not _marker_mirror
		if not _marker_preview.is_empty():
			_marker_preview["mirror"] = _marker_mirror
			_marker_preview_key = _marker_key_from(_marker_preview)
			_refresh_marker_preview_node()
		_ui.set_status("对称镜像：" + ("开启" if _marker_mirror else "关闭"))
		_update_mode_info()
	elif _pick_stage == 2:
		_transform_region(false, true)
		_ui.set_status("已对称翻转选定区域")
		get_viewport().set_input_as_handled()


func _transform_region(rotate90: bool, mirror_x: bool) -> void:
	## 对已框选的整格区域做 90° 旋转 / 左右镜像，锚点保持不动。
	var anchor: Vector3i = _anchor_voxel
	var mn: Vector3i = _region["min"]
	var mx: Vector3i = _region["max"]
	var lo := Vector3i(mn.x - anchor.x, mn.y - anchor.y, mn.z - anchor.z)
	var hi := Vector3i(mx.x - anchor.x, mx.y - anchor.y, mx.z - anchor.z)
	var pts: Array[Vector3i] = []
	for x in [lo.x, hi.x]:
		for y in [lo.y, hi.y]:
			for z in [lo.z, hi.z]:
				var p := Vector3i(x, y, z)
				if rotate90:
					p = Vector3i(-z, y, x)
				if mirror_x:
					p = Vector3i(-p.x, p.y, p.z)
				pts.append(p)
	var nlo := Vector3i(0, 0, 0)
	var nhi := Vector3i(0, 0, 0)
	for i in 3:
		var vals: Array[int] = []
		for p in pts:
			vals.append(p[i])
		vals.sort()
		nlo[i] = vals[0]
		nhi[i] = vals[vals.size() - 1]
	_region = {"min": anchor + nlo, "max": anchor + nhi}
	_blue_voxel = Vector3i(
		clampi(_blue_voxel.x, _region["min"].x, _region["max"].x),
		clampi(_blue_voxel.y, _region["min"].y, _region["max"].y),
		clampi(_blue_voxel.z, _region["min"].z, _region["max"].z))
	_refresh_selection_visuals()


func _voxel_center(voxel: Vector3i) -> Vector3:
	return (Vector3(voxel) + Vector3.ONE * 0.5) * U


func _clear_region_outlines() -> void:
	_update_purple_outline({})


func _clear_selection() -> void:
	## 取消两点框选状态与延长面板，并隐藏红/蓝/紫轮廓。
	_pick_stage = 0
	_region = {}
	_pending_extend_axis = -1
	_pending_extend_reverse = false
	_region_extended = false
	_blue_voxel = Vector3i.ZERO
	_live_purple_active = false
	if _red_outline != null:
		_red_outline.visible = false
	if _blue_outline != null:
		_blue_outline.visible = false
	_clear_region_outlines()
	if _ui != null:
		_ui.show_extend_panel(_second_screen_pos, false)
		_update_mode_info()


func _update_mode_info() -> void:
	if _ui == null:
		return
	_ui.set_air_height(_air_height, AirRoute.is_air(_selected_kind - KIND_MARKER_OFFSET))
	if _mode == MODE_MARKER:
		if AirRoute.is_air(_marker_kind):
			var tip := "单击放置或移动"
			if _marker_kind == AirRoute.PATH:
				tip = "起点 → 终点\n各段首尾同格\n右键取消"
			_ui.set_mode_info("%s\n[ ] 调整高度\n%s" % [PathMarkers.KIND_NAMES[_marker_kind], tip])
			return
		var info: String = "方向物件：" + str(PathMarkers.KIND_NAMES[_marker_kind]) \
			+ "\n移动方向 " + str(_marker_dir) + (" · 镜像" if _marker_mirror else "")
		if _marker_kind == PathMarkers.KIND_SPAWN:
			var grp: Dictionary = RoundGroups.get_group(_round_group_id)
			var total: int = (grp.get("waves", []) as Array).size()
			var count := _round_count if _round_count > 0 else RoundGroups.default_count(_round_group_id)
			info += "\n回合组：%s · 第 %d–%d 回合" % [
				str(grp.get("name", _round_group_id)), _round_start,
				mini(total, _round_start + count - 1)]
		if _marker_kind == PathMarkers.KIND_PATH:
			info += "\n同一平面起点→终点直连 · 起终点覆盖完整格子"
			info += "\n已选起点，点击同平面终点放置" if not _path_start_hit.is_empty() else "\n左键选起点 · 右键取消"
		elif _marker_kind == PathMarkers.KIND_RAMP:
			info += "\n两端吸附正方体棱边（宽 3 格）· 连接不同高度平面"
			info += "\n已选起点边，点击终点边放置" if _ramp_start_valid else "\n左键选起点边 · 右键取消"
		else:
			info += "\nR 旋转 90° · Q 对称 · 左键预览/再次单击放置"
		_ui.set_mode_info(info)
		return
	var names: Array[String] = ["选择", "放置", "删除"]
	var text: String = "模式：" + names[_mode]
	if _mode == MODE_PLACE:
		text += " · " + KIND_NAMES[_selected_kind]
	elif _mode == MODE_DELETE:
		text += " · " + KIND_NAMES[_selected_kind]
	if _pick_stage == 0:
		text += "\n左键点击第 1 个方块"
	elif _pick_stage == 1:
		text += "\n左键点击第 2 个方块（蓝色轮廓跟随鼠标）"
	else:
		var sz := EditorSupport.region_size(_region)
		text += "\n区域 %d×%d×%d（%d 格）" % [sz.x, sz.y, sz.z, sz.x * sz.y * sz.z]
		if _pending_extend_axis >= 0:
			text += "\n移动鼠标沿 %s 轴实时调整长度，单击显示按钮" % "XYZ"[_pending_extend_axis]
	_ui.set_mode_info(text)


func _build_purple_outline(region: Dictionary) -> void:
	## 紫色轮廓画整个长方体区域的 12 条最外层连续长棱（常驻 MultiMesh，O(1) 更新）。
	_update_purple_outline(region)


func _update_purple_outline(region: Dictionary) -> void:
	if _region_outlines == null or _purple_multimeshes.size() != 3:
		return
	if region.is_empty():
		_region_outlines.visible = false
		for mm in _purple_multimeshes:
			mm.instance_count = 0
		return
	var mn: Vector3i = region["min"]
	var mx: Vector3i = region["max"]
	var sz := EditorSupport.region_size(region)
	if sz.x <= 0 or sz.y <= 0 or sz.z <= 0 or sz.x * sz.y * sz.z > MAX_REGION_CELLS:
		_region_outlines.visible = false
		for mm in _purple_multimeshes:
			mm.instance_count = 0
		return
	var groups: Array = EditorSupport.box_edge_transforms(
		mn, mx, EditorSupport.PURPLE_OUTLINE_THICKNESS)
	_region_outlines.visible = true
	for axis in 3:
		var list: Array = groups[axis]
		var mm := _purple_multimeshes[axis]
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])


func _refresh_live_pick_purple() -> void:
	## 第一次点击后、第二次点击前，实时显示锚点到当前蓝格的紫色区域轮廓。
	_live_purple_active = true
	_live_purple_blue = _blue_voxel
	_clear_region_outlines()
	var region := EditorSupport.normalize_region(_anchor_voxel, _blue_voxel)
	_build_purple_outline(region)
	var sz := EditorSupport.region_size(region)
	_ui.set_mode_info("模式：放置 · " + KIND_NAMES[_selected_kind]
		+ "\n左键点击第 2 个方块（紫色轮廓 %d×%d×%d，%d 格）" % [
			sz.x, sz.y, sz.z, sz.x * sz.y * sz.z])


func _refresh_selection_visuals() -> void:
	_live_purple_active = false
	if _red_outline != null:
		_red_outline.visible = _pick_stage >= 1
		if _pick_stage >= 1:
			_red_outline.position = _voxel_center(_anchor_voxel)
	if _blue_outline != null:
		_blue_outline.visible = _pick_stage >= 2
		if _pick_stage >= 2:
			_blue_outline.position = _voxel_center(_blue_voxel)
	_clear_region_outlines()
	if _pick_stage >= 2 and not _region.is_empty():
		_build_purple_outline(_region)
	_update_mode_info()


func _handle_region_click(screen_pos: Vector2) -> void:
	if _pending_extend_axis >= 0:
		_finish_live_extend(screen_pos)
		return
	var hit := _pointer_hit()
	if hit.is_empty():
		_clear_selection()
		_ui.set_status("已取消选区")
		return
	var voxel: Vector3i = hit["voxel"]
	if _mode == MODE_PLACE:
		# 点击方块表面时默认选中该表面外侧的相邻方块（待放置格）。
		voxel = voxel + (hit["normal"] as Vector3i)
	if _pick_stage == 0:
		_anchor_voxel = voxel
		_pick_stage = 1
		_region = {}
		_ui.show_extend_panel(_second_screen_pos, false)
		_refresh_selection_visuals()
		_ui.set_status("第 1 次点击：红色轮廓，请点击第 2 个方块")
		return
	_second_voxel = voxel
	_blue_voxel = voxel
	_second_screen_pos = screen_pos
	_pick_stage = 2
	_region = EditorSupport.normalize_region(_anchor_voxel, _second_voxel)
	_refresh_selection_visuals()
	if _mode == MODE_SELECT:
		_ui.show_extend_panel(_second_screen_pos, false)
		_ui.set_status("已框选区域（紫色轮廓），点击无方块处取消")
	else:
		_ui.show_extend_panel(_second_screen_pos, true)
		_ui.set_status("区域已确定，可沿 X/Y/Z 延长后点确定")
	get_viewport().set_input_as_handled()


func _axis_value(v: Vector3i, axis: int) -> int:
	if axis == 0:
		return v.x
	if axis == 1:
		return v.y
	return v.z


static func _axis_span(sz: Vector3i, axis: int) -> int:
	if axis == 0:
		return sz.x
	if axis == 1:
		return sz.y
	return sz.z


func on_extend_pressed(axis: int, reverse: bool) -> void:
	## 点击 X/Y/Z 延长后关闭所有按钮，随后随鼠标位置实时改变该轴预览长度。
	if _pick_stage != 2 or _region.is_empty() or (_mode != MODE_PLACE and _mode != MODE_DELETE):
		return
	_pending_extend_axis = axis
	_pending_extend_reverse = reverse
	_region_extended = true
	_ui.show_extend_panel(_second_screen_pos, false)
	_ui.set_status("移动鼠标实时沿 %s 轴调整区域，单击显示按钮" % "XYZ"[axis])
	_update_mode_info()


func _update_live_extend() -> void:
	## 延长等待态：按「原区域沿该轴的边平行线」与鼠标射线的交点实时调整该轴长度；
	## 蓝色轮廓只取紫色区域内离鼠标最近的一格，仅影响显示，不参与区域计算。
	var candidate := _extend_region_from_ray(_pending_extend_axis, _pending_extend_reverse)
	if candidate.is_empty():
		return
	var region_changed: bool = candidate["min"] != _region["min"] or candidate["max"] != _region["max"]
	if region_changed:
		_region = candidate
	var blue := _nearest_blue_in_region()
	if blue != _blue_voxel or region_changed:
		_blue_voxel = blue
		_refresh_selection_visuals()
	if region_changed:
		var sz := EditorSupport.region_size(_region)
		_ui.set_status("沿 %s 轴实时调整至 %d 格" % [
			"XYZ"[_pending_extend_axis], _axis_span(sz, _pending_extend_axis)])


func _nearest_blue_in_region() -> Vector3i:
	## 在紫色区域内选离鼠标最近的一格；结果始终落在区域中，原蓝格自然恢复紫色。
	var mn: Vector3i = _region["min"]
	var mx: Vector3i = _region["max"]
	var hit := _pointer_hit()
	if not hit.is_empty():
		var hv: Vector3i = hit["voxel"]
		if _mode == MODE_PLACE:
			hv += hit["normal"]
		if hv.x >= mn.x and hv.x <= mx.x and hv.y >= mn.y and hv.y <= mx.y \
				and hv.z >= mn.z and hv.z <= mx.z:
			return hv
	var p := Vector3i(
		int(round(_extend_ray_point.x / U - 0.5)),
		int(round(_extend_ray_point.y / U - 0.5)),
		int(round(_extend_ray_point.z / U - 0.5))
	)
	return Vector3i(
		clampi(p.x, mn.x, mx.x),
		clampi(p.y, mn.y, mx.y),
		clampi(p.z, mn.z, mx.z)
	)


func _extend_region_from_ray(axis: int, reverse: bool) -> Dictionary:
	## 延长终点严格跟随鼠标：命中方块时取其该轴格坐标，悬空时取射线与
	## 「过锚点、垂直于视线」平面的交点投影到该轴，避免异面直线最近点带来的大幅漂移。
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _region.is_empty():
		return {}
	var cur_min: Vector3i = _region["min"]
	var cur_max: Vector3i = _region["max"]
	var pivot_val := _axis_value(_anchor_voxel, axis)
	if reverse:
		var mn_val := _axis_value(cur_min, axis)
		var mx_val := _axis_value(cur_max, axis)
		pivot_val = mx_val if pivot_val == mn_val else mn_val
	var line_origin := _voxel_center(_anchor_voxel)
	line_origin[axis] = (float(pivot_val) + 0.5) * U
	var ray_origin := cam.project_ray_origin(_mouse_pos)
	var ray_dir := cam.project_ray_normal(_mouse_pos)
	var target_val := pivot_val
	var hit := _pointer_hit()
	if not hit.is_empty():
		var hv: Vector3i = hit["voxel"]
		if _mode == MODE_PLACE:
			hv += hit["normal"]
		target_val = _axis_value(hv, axis)
		_extend_ray_point = hit["hit"]
	else:
		var t_plane := (line_origin - ray_origin).dot(ray_dir)
		_extend_ray_point = ray_origin + ray_dir * t_plane
		target_val = pivot_val + int(round((_extend_ray_point[axis] - line_origin[axis]) / U))
	if target_val == pivot_val:
		var sign := -1 if reverse else 1
		target_val = pivot_val + sign
	var lo := mini(pivot_val, target_val)
	var hi := maxi(pivot_val, target_val)
	if axis == 0:
		cur_min.x = lo
		cur_max.x = hi
	elif axis == 1:
		cur_min.y = lo
		cur_max.y = hi
	else:
		cur_min.z = lo
		cur_max.z = hi
	var candidate := {"min": cur_min, "max": cur_max}
	var sz := EditorSupport.region_size(candidate)
	if _axis_span(sz, 0) > 32 or _axis_span(sz, 1) > 32 or _axis_span(sz, 2) > 32 \
			or sz.x * sz.y * sz.z > MAX_REGION_CELLS:
		return {}
	return candidate


func _finish_live_extend(screen_pos: Vector2) -> void:
	## 单击结束实时延长预览并重新显示 5 个按钮。
	var axis := _pending_extend_axis
	_pending_extend_axis = -1
	_pending_extend_reverse = false
	_second_screen_pos = screen_pos
	var sz := EditorSupport.region_size(_region)
	_ui.show_extend_panel(_second_screen_pos, true)
	_ui.set_status("已沿 %s 轴调整至 %d 格" % ["XYZ"[axis], _axis_span(sz, axis)])
	_update_mode_info()
	get_viewport().set_input_as_handled()


func _region_attached() -> bool:
	## 批量放置区域须至少与已有地面/支撑方块贴合或重叠，避免悬空生成。
	_sync_ground_cache()
	var ground_voxels := _ground_voxels_cache
	var mn: Vector3i = _region["min"]
	var mx: Vector3i = _region["max"]
	for x in range(mn.x - 1, mx.x + 2):
		for y in range(mn.y - 1, mx.y + 2):
			for z in range(mn.z - 1, mx.z + 2):
				var v := Vector3i(x, y, z)
				if ground_voxels.has(v) or _support_voxels.has(v):
					return true
	return false


static func _aabb_overlaps(a: AABB, b: AABB) -> bool:
	for axis in 3:
		if a.end[axis] < b.position[axis] or b.end[axis] < a.position[axis]:
			return false
	return true


func _marker_hits_region(m: Dictionary, mn: Vector3i, mx: Vector3i) -> bool:
	## 方向物件覆盖格盒与框选区域相交即命中；平面/倾斜路径按起终点线段 + 3U 带宽判定。
	var region_box := AABB(Vector3(mn), Vector3(mx - mn) + Vector3.ONE)
	if AirRoute.is_air(int(m["kind"])):
		var a := AirRoute.center(m["voxel"]) / U
		if int(m["kind"]) == AirRoute.PATH:
			return region_box.intersects_segment(a, AirRoute.center(m["end_voxel"]) / U) != null
		return region_box.has_point(a)
	if PathMarkers.has_segment(m):
		var a: Vector3 = (m["start"] as Vector3) / U
		var b: Vector3 = (m["end"] as Vector3) / U
		var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z)) - Vector3.ONE * 1.5
		var hi := Vector3(maxf(a.x, b.x), maxf(a.y, b.y), maxf(a.z, b.z)) + Vector3.ONE * 1.5
		return _aabb_overlaps(AABB(lo, hi - lo), region_box)
	var center := Vector3(m["voxel"]) + Vector3.ONE * 0.5
	var half := Vector3.ONE * 1.5
	return _aabb_overlaps(AABB(center - half, half * 2.0), region_box)


func on_region_confirm() -> void:
	if _pick_stage != 2 or _region.is_empty():
		return
	if _mode == MODE_SELECT:
		_ui.set_status("选择模式仅预览区域，可切到「放置」或「删除」执行")
		return
	if _mode != MODE_PLACE and _mode != MODE_DELETE:
		return
	var mn: Vector3i = _region["min"]
	var mx: Vector3i = _region["max"]
	var sz := EditorSupport.region_size(_region)
	var count := sz.x * sz.y * sz.z
	if count > MAX_REGION_CELLS:
		_ui.set_status("区域过大（最多 %d 格）" % MAX_REGION_CELLS, true)
		return
	if _mode == MODE_PLACE and not _region_extended and not _region_attached():
		_ui.set_status("必须贴合已有方块才能放置", true)
		return
	_sync_ground_cache()
	var cfg := _ui.get_cfg()
	var working_ground: Dictionary = _ground_voxels_cache.duplicate()
	var working_support: Dictionary = _support_voxels.duplicate()
	var markers: Array = cfg.get("markers", [])
	var changed := 0
	var removed_markers := 0
	var ground_dirty := false
	var support_dirty := false
	var kept_markers: Array = []
	if _mode == MODE_PLACE:
		for x in range(mn.x, mx.x + 1):
			for y in range(mn.y, mx.y + 1):
				for z in range(mn.z, mx.z + 1):
					var v := Vector3i(x, y, z)
					if _selected_kind == KIND_GROUND:
						if not working_ground.has(v):
							working_ground[v] = true
							ground_dirty = true
							changed += 1
					elif not working_support.has(v):
						working_support[v] = true
						support_dirty = true
						changed += 1
	elif _selected_kind <= KIND_SUPPORT:
		var delete_support := _selected_kind == KIND_SUPPORT
		for x in range(mn.x, mx.x + 1):
			for y in range(mn.y, mx.y + 1):
				for z in range(mn.z, mx.z + 1):
					var v := Vector3i(x, y, z)
					if delete_support:
						if working_support.erase(v):
							support_dirty = true
							changed += 1
					else:
						if working_ground.erase(v):
							ground_dirty = true
							changed += 1
	else:
		var target_marker_kind := _selected_kind - KIND_MARKER_OFFSET
		for entry in markers:
			if not (entry is Dictionary):
				kept_markers.append(entry)
				continue
			var m := PathMarkers.from_cfg(entry)
			if int(m["kind"]) == target_marker_kind and _marker_hits_region(m, mn, mx):
				removed_markers += 1
			else:
				kept_markers.append(entry)
	if changed == 0 and removed_markers == 0:
		_ui.set_status("区域内没有需要变更的「%s」" % KIND_NAMES[_selected_kind])
		_clear_selection()
		return
	_push_history()
	if ground_dirty:
		_ground_voxels_cache = working_ground
		cfg["ground"] = VoxelOps.boxes_from_voxels(working_ground)
		_ground_cache_dirty = false
		_last_ui_load_serial = _ui.get_load_serial()
		_ui.set_ground_count(working_ground.size())
	if support_dirty:
		_support_voxels = working_support
	if removed_markers > 0:
		cfg["markers"] = kept_markers
	var verb := "放置" if _mode == MODE_PLACE else "删除"
	var target_text: String = str(KIND_NAMES[_selected_kind])
	_clear_selection()
	# 纯支撑方块变更不影响地形/路径/平台：只刷新支撑视觉；其余变化原位重建 LevelWorld。
	if support_dirty and not ground_dirty and removed_markers == 0:
		_rebuild_support_visual()
		_refresh_selection_visuals()
		_refresh_validation()
	else:
		_rebuild_world_geometry()
		_refresh_round_ui()
		_refresh_validation()
	if _mode == MODE_DELETE and _selected_kind >= KIND_MARKER_OFFSET:
		_ui.set_status("已删除 %d 个「%s」" % [removed_markers, target_text])
	else:
		var suffix := "，移除 %d 个方向物件" % removed_markers if removed_markers > 0 else ""
		_ui.set_status("已批量%s %d 格「%s」%s" % [verb, changed, target_text, suffix])


func on_region_cancel() -> void:
	_clear_selection()
	_ui.set_status("已取消区域操作")
