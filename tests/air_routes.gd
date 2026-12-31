extends Node
## Godot 4.8 --headless --path . res://tests/air_routes.tscn
## 真实编辑器投影选点、保存回读和试玩；隔离目录，仅输出流程诊断。

const AirRoute := preload("res://scripts/air_route.gd")
const Store := preload("res://scripts/custom_level_store.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const LevelData := preload("res://scripts/level_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const LevelPreview := preload("res://scripts/level_preview.gd")
const START := Vector3i(8, 6, 0)  # 正好在内置地面终点上方
const MID := Vector3i(5, 8, 3)
const GOAL := Vector3i(2, 6, 6)


func _ready() -> void:
	await get_tree().process_frame
	SaveManager.set_save_path_override("user://lspt_air_test.json")
	Store.set_levels_dir_override(ProjectSettings.globalize_path("user://lspt_air_levels"))
	var mixed := await _editor_probe()
	_validation_probe(mixed)
	await _play_probe(mixed)
	Store.delete_level(mixed["id"])
	Store.set_levels_dir_override("")
	SaveManager.set_save_path_override("")
	print("AIR ROUTES DONE")
	get_tree().quit()


func _aim(editor: Node, cell: Vector3i) -> void:
	editor.shift_air_height(cell.y - editor._air_height)
	editor._mouse_pos = editor._editor_camera.unproject_position(AirRoute.center(cell))


func _click(editor: Node, cell: Vector3i) -> void:
	_aim(editor, cell)
	editor._update_marker_preview()
	editor._handle_marker_click(editor._mouse_pos)


func _editor_probe() -> Dictionary:
	var editor: Node = load(Store.EDITOR_SCENE).instantiate()
	add_child(editor)
	var ui: Node = editor._ui
	var template := Store.from_builtin("0.0")
	template["id"] = "test_air_%d" % OS.get_process_id()
	editor.load_editor_cfg(template)
	editor._editor_camera.setup_first_person(Vector3(5.5, 18.5, -4) * LevelData.U,
		AirRoute.center(MID), AABB())
	editor.on_mode_pressed(editor.MODE_PLACE)
	ui._marker_buttons[AirRoute.SPAWN].pressed.emit()
	_click(editor, START)
	ui._marker_buttons[AirRoute.PATH].pressed.emit()
	_click(editor, START)
	_click(editor, MID)
	_click(editor, MID)
	_click(editor, GOAL)
	print("AIR_INCOMPLETE save=", ui.save_current(), " expect=false errors=", Store.validate(ui.get_cfg()))
	ui._marker_buttons[AirRoute.GOAL].pressed.emit()
	_click(editor, GOAL)
	editor.on_round_group_selected("swarm_5")
	editor.on_round_range_selected(4, 2)
	await get_tree().process_frame
	await get_tree().process_frame
	var meshes := 0
	for marker in editor.get_node("PathMarkers").get_children():
		if marker.has_node("AirRoute"):
			meshes += 1
	print("AIR_EDITOR meshes=", meshes, " expect=4 points=", AirRoute.resolve(ui.get_cfg()["markers"]),
		" bar=", ui._hud_root.get_node("BottomBlockBar").size,
		" viewport=", get_viewport().get_visible_rect().size)
	editor.on_mode_pressed(editor.MODE_DELETE)
	_aim(editor, GOAL)
	editor._handle_region_click(editor._mouse_pos)
	editor._handle_region_click(editor._mouse_pos)
	editor.on_region_confirm()
	print("AIR_DELETE detached=", editor._world._air_path == null, " expected=true")
	editor.undo()
	var undo_ok: bool = editor._world._air_path != null
	editor.redo()
	var redo_ok: bool = editor._world._air_path == null
	editor.undo()
	var saved: bool = ui.save_current()
	var mixed := Store.load_cfg(template["id"])
	var preview := LevelPreview.new()
	add_child(preview)
	preview.size = Vector2(360, 220)
	preview.setup(mixed)
	print("AIR_RESTORE undo=", undo_ok, " redo=", redo_ok, " saved=", saved,
		" group=", RoundGroups.spawn_group_id(mixed), " range=", RoundGroups.spawn_range(mixed),
		" points=", preview._air_route.size(), " ground_points=", preview._route.size(),
		" errors=", Store.validate(mixed))
	preview.queue_free()
	editor.queue_free()
	await get_tree().process_frame
	return mixed


func _validation_probe(mixed: Dictionary) -> void:
	var bad := mixed.duplicate(true)
	bad["ground"].append({"x": MID.x, "y": MID.y, "z": MID.z, "w": 1, "h": 1, "d": 1})
	print("AIR_BLOCKED errors=", Store.validate(bad))
	var flight: Array = mixed["markers"].filter(func(m): return AirRoute.is_air(m["kind"]))
	flight.reverse()
	print("AIR_UNORDERED points=", AirRoute.resolve(flight))
	bad = mixed.duplicate(true)
	bad["markers"].append(flight[1])
	print("AIR_FORK errors=", Store.validate(bad))
	bad = mixed.duplicate(true)
	bad["markers"][-2]["end_voxel"] = [START.x, START.y, START.z]
	print("AIR_CYCLE errors=", Store.validate(bad))
	bad["markers"][-2]["end_voxel"] = [0.5, 2]
	print("AIR_MALFORMED rejected=", Store.parse_cfg(bad).is_empty())
	print("AIR_BOUNDS contains_mid=", LevelData.barrier_bounds(mixed).has_point(AirRoute.center(MID)),
		" ground_unchanged=", LevelData.ground_voxels(mixed) == LevelData.ground_voxels(LevelData.get_level("0.0")))


func _play(cfg: Dictionary) -> Node:
	Store.request_play(cfg)
	var level: Node = load(Store.CUSTOM_SCENE).instantiate()
	add_child(level)
	level._sound.configure(false, 0.0)  # 本场景只测选路，避免短促音效在退出时仍在播放。
	return level


func _play_probe(mixed: Dictionary) -> void:
	var level := _play(mixed)
	var lives: int = level._lives
	level._on_next_wave_pressed()
	level._content._update_spawn_queue(20.0)
	var flyer: Node = level._enemies[0]
	var walker: Node = level._enemies[1]
	var air: Path3D = level._world._air_path
	print("AIR_MIXED walker=", walker.enemy_id, " flyer=", flyer.enemy_id,
		" walker_ground=", walker.path_node == level._world._enemy_path,
		" flyer_air=", flyer.path_node == air, " spawn_error=", flyer.global_position.distance_to(AirRoute.center(START)))
	flyer._process(0.01)
	print("AIR_OVER_GROUND_GOAL lives_unchanged=", level._lives == lives, " remaining=", level._enemies.size())
	flyer._process(200.0)
	print("AIR_FINISH goal_error=", flyer.global_position.distance_to(AirRoute.center(GOAL)),
		" leaks=", lives - level._lives, " remaining=", level._enemies.size(), " expect=0,1,1")
	level.queue_free()
	await get_tree().process_frame
	var only := mixed.duplicate(true)
	only["markers"] = only["markers"].filter(func(m): return AirRoute.is_air(m["kind"]))
	print("AIR_ONLY errors=", Store.validate(only), " waves=", RoundGroups.apply_to_cfg(only)["waves"].size())
	level = _play(only)
	level._on_next_wave_pressed()
	level._content._update_spawn_queue(20.0)
	print("AIR_QUEUE enemies=", level._enemies.size(), " all_air=",
		level._enemies.all(func(e): return e.on_air_route and e.path_node == level._world._air_path))
	level._enemies[1].split_requested.emit("purple_mini", 1.0, level._enemies[1].path_node)
	print("AIR_SPLIT child=", level._enemies.back().enemy_id,
		" inherited=", level._enemies.back().on_air_route)
	level.queue_free()
	await get_tree().process_frame
	level = _play(Store.from_builtin("0.0"))
	level._spawn_enemy("yellow_flyer")
	flyer = level._enemies[0]
	print("AIR_LEGACY dedicated=", flyer.on_air_route, " lift=",
		(flyer.global_position.y - flyer.path_node.curve.sample_baked(0).y) / LevelData.U, " expect=false,6")
	level.queue_free()
	await get_tree().process_frame
