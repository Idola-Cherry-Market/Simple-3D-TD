extends Node
## 编辑器无头流程冒烟：主菜单入口 → 第一人称热键栏/体素增删/撤销 → 背包菜单/表单 → 保存/读取 → 试玩场景。
## 按项目约定不写断言，只跑流程并检查是否出现脚本异常。
## 自定义关卡目录指向独立临时目录（复制一份 custom_1.json 供回归），不读写玩家真实地图。
## 运行：Godot_v4.8-stable_win64.exe --headless --path . res://tests/editor_smoke.tscn

const LevelData := preload("res://scripts/level_data.gd")
const GameData := preload("res://scripts/game_data.gd")
const CustomLevelStore := preload("res://scripts/custom_level_store.gd")
const VoxelOps := preload("res://scripts/voxel_ops.gd")
const EditorSupport := preload("res://scripts/editor_support.gd")
const PathMarkers := preload("res://scripts/path_markers.gd")
const LevelWorld := preload("res://scripts/level_world.gd")
const RoundGroups := preload("res://scripts/round_groups.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const TEST_LEVELS_DIR := "user://lspt_editor_smoke_levels"


func _center_of(v: Vector3i) -> Vector3:
	return (Vector3(v) + Vector3.ONE * 0.5) * LevelData.U


func _purple_count(editor: Node) -> int:
	var outlines: Node3D = editor._region_outlines
	if outlines == null:
		return 0
	var total := 0
	for c in outlines.get_children():
		var mm: MultiMesh = (c as MultiMeshInstance3D).multimesh as MultiMesh
		if mm != null:
			total += mm.instance_count
	return total


func _check_purple_geometry(mn: Vector3i, mx: Vector3i) -> void:
	## 诊断紫色选区外轮廓（12 根连续长棱）是否精确落在长方体外边界上（不写断言）。
	var groups: Array = EditorSupport.box_edge_transforms(
		mn, mx, EditorSupport.PURPLE_OUTLINE_THICKNESS)
	var pad := 0.07
	var lo := [mn.x * EditorSupport.U - pad, mn.y * EditorSupport.U - pad,
		mn.z * EditorSupport.U - pad]
	var hi := [(mx.x + 1) * EditorSupport.U + pad, (mx.y + 1) * EditorSupport.U + pad,
		(mx.z + 1) * EditorSupport.U + pad]
	var total := 0
	var ok := 0
	for axis in 3:
		for tr in groups[axis]:
			total += 1
			var t: Transform3D = tr
			var size := Vector3(t.basis.x.length(), t.basis.y.length(), t.basis.z.length())
			var expected_len := (mx[axis] - mn[axis] + 1) * EditorSupport.U + 0.55
			var good: bool = absf(size[axis] - expected_len) < 0.01
			for a in 3:
				if a == axis:
					continue
				good = good and (absf(t.origin[a] - lo[a]) < 0.01 or absf(t.origin[a] - hi[a]) < 0.01)
			if good:
				ok += 1
	print("PURPLE_BOX_GEOM region=", mn, "->", mx, " edges=", total, " on_boundary=", ok,
		" expect=12")


func _check_ground_clipping(template: Dictionary) -> void:
	# 旧折线从 x=0 到 x=1 格，裁剪时仅延伸到 x=2 格；反复查询不能移动终点。
	var cfg := template.duplicate(true)
	cfg["ground"] = [{"x": 0, "y": -1, "z": 0, "w": 10, "h": 1, "d": 1}]
	cfg["path"] = [Vector3.ZERO, Vector3.RIGHT * LevelData.U]
	var original: Array = cfg["path"].duplicate()
	var limit := LevelData.MAX_GROUND_DISTANCE_CELLS
	var kept := LevelData.ground_voxels(cfg, limit)
	var errors := CustomLevelStore.validate(cfg, limit)
	LevelData.path_covered_cells(cfg)
	var repeated := LevelData.ground_voxels(cfg, limit)
	print("GROUND_CLIP_REPEAT path_unchanged=", cfg["path"] == original,
		" stable=", kept == repeated, " kept=", kept.size(), " expect=7 errors=", errors)

	cfg["path"].append(Vector3(2, 1, 0) * LevelData.U)
	print("GROUND_SLOPED_END errors=", CustomLevelStore.validate(cfg, limit))
	var unbounded := LevelData.ground_voxels(cfg, INF)
	cfg["path"] = []
	var no_path := LevelData.ground_voxels(cfg, limit)
	# 只用方向物件时，横向覆盖线位于 x=0.5 格，不再沿用旧折线。
	cfg["markers"] = [PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_PATH,
		Vector3i(0, -1, 0), Vector3i.UP, Vector3i.RIGHT))]
	var marker_only := LevelData.ground_voxels(cfg, limit)
	print("GROUND_CLIP_MODES unbounded=", unbounded.size(), " no_path=", no_path.size(),
		" marker_only=", marker_only.size(), " expect=10,10,5")


func _clean_test_levels_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_LEVELS_DIR))
	var dir := DirAccess.open(ProjectSettings.globalize_path(TEST_LEVELS_DIR))
	if dir == null:
		return
	for f in dir.get_files():
		dir.remove(f)


func _ready() -> void:
	await get_tree().process_frame
	SaveManager.set_save_path_override("user://lspt_editor_smoke_save.json")
	_clean_test_levels_dir()
	var real_custom1 := ProjectSettings.globalize_path("res://custom_levels/custom_1.json")
	if FileAccess.file_exists(real_custom1):
		DirAccess.copy_absolute(real_custom1,
			ProjectSettings.globalize_path(TEST_LEVELS_DIR).path_join("custom_1.json"))
	CustomLevelStore.set_levels_dir_override(
		ProjectSettings.globalize_path(TEST_LEVELS_DIR))
	await _run()
	CustomLevelStore.set_levels_dir_override("")
	_clean_test_levels_dir()
	SaveManager.set_save_path_override("")
	print("EDITOR SMOKE DONE")
	get_tree().quit()


func _run() -> void:
	var menu: Node = load("res://scenes/main_menu.tscn").instantiate()
	get_tree().root.add_child(menu)
	print("EDITOR_BUTTON_CONNECTIONS ", menu.editor_button.pressed.get_connections().size())

	var editor: Node = load("res://scenes/level_editor.tscn").instantiate()
	get_tree().root.add_child(editor)
	await get_tree().create_timer(0.3).timeout
	var ui = editor._ui
	var default_id := str(ui.get_cfg()["id"])
	ui._on_save_pressed()
	await get_tree().create_timer(0.2).timeout

	# 默认 10×10 支撑方块、鼠标指向射线、贴合规则与左侧三模式
	var hit0: Dictionary = editor._pointer_hit()
	print("SUPPORT_DEFAULT ", editor._support_voxels.size(),
		" VISUAL ", editor._support_root != null,
		" CAMERA_UNBOUNDED ", not editor._editor_camera._has_movement_bounds)
	print("POINTER_HIT ", not hit0.is_empty(), " SUPPORT_HIT ", bool(hit0.get("support", false)))
	print("AXES_GIZMO ", ui._axes_gizmo != null,
		" MODE_BUTTONS ", ui._mode_buttons.size(),
		" EXTEND_PANEL ", ui._extend_panel != null)
	print("UNSUPPORTED_PLACE_ALLOWED ", editor._can_place_at(Vector3i(50, 20, 50)))
	print("PAN_SPEED ", editor._editor_camera.pan_speed)
	_check_purple_geometry(Vector3i(0, -1, 0), Vector3i(9, -1, 9))
	# 选择模式：两次点击 → 红/蓝轮廓 + 紫色区域轮廓；点击空白取消
	editor.on_mode_pressed(0)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._handle_region_click(Vector2(640.0, 360.0))
	print("PICK_1 ", editor._pick_stage, " red=", editor._red_outline.visible)
	editor._mouse_pos = Vector2(700.0, 390.0)
	editor._process(0.0)
	print("BLUE_FOLLOW blue=", editor._blue_outline.visible,
		" pos=", editor._blue_outline.position, " red_pos=", editor._red_outline.position)
	editor._handle_region_click(Vector2(700.0, 390.0))
	var purple_edges: int = _purple_count(editor)
	var sz0 := EditorSupport.region_size(editor._region)
	print("PICK_2 ", editor._pick_stage, " blue=", editor._blue_outline.visible,
		" purple=", editor._region_outlines != null,
		" size=", sz0, " purple_edges=", purple_edges, " expect_edges=12")
	editor._mouse_pos = Vector2(-100.0, -100.0)
	editor._handle_region_click(Vector2(-100.0, -100.0))
	print("PICK_CANCEL ", editor._pick_stage)
	# 放置模式：选种类 → 两点框选 → XYZ 延长 → 确定
	editor.on_mode_pressed(1)
	editor.on_place_kind_pressed(0)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._handle_region_click(Vector2(640.0, 360.0))
	editor._mouse_pos = Vector2(790.0, 420.0)
	editor._process(0.0)
	print("LIVE_PURPLE active=", editor._live_purple_active,
		" blue=", editor._blue_outline.visible,
		" purple_edges=", _purple_count(editor),
		" info=", ui._mode_label.text)
	editor._mouse_pos = Vector2(700.0, 390.0)
	editor._process(0.0)
	editor._handle_region_click(Vector2(700.0, 390.0))
	var before_place := VoxelOps.voxel_count(ui.get_cfg())
	print("EXTEND_PANEL rect=", ui._extend_panel.get_global_rect(), " visible=", ui._extend_panel.visible)
	for c in ui._extend_panel.get_child(0).get_children():
		print("  BTN ", c.text, " pos=", c.position)
	var ok_btn: Button = ui._extend_panel.get_child(0).get_child(4)
	print("CONFIRM_BTN rect=", ok_btn.get_global_rect())
	editor.on_extend_pressed(0, false)
	print("EXTEND_WAIT axis=", editor._pending_extend_axis, " panel=", ui._extend_panel.visible)
	editor._mouse_pos = Vector2(790.0, 420.0)
	editor._process(0.0)
	var blue_a: Vector3i = editor._blue_voxel
	print("EXTEND_LIVE axis=", editor._pending_extend_axis, " panel=", ui._extend_panel.visible,
		" size=", EditorSupport.region_size(editor._region),
		" range=", editor._region["min"], "->", editor._region["max"],
		" blue=", editor._blue_outline.visible, " blue_voxel=", blue_a,
		" purple_edges=", _purple_count(editor))
	editor._mouse_pos = Vector2(770.0, 410.0)
	editor._process(0.0)
	var blue_b: Vector3i = editor._blue_voxel
	print("EXTEND_LIVE_MOVE blue_voxel=", blue_b, " range=", editor._region["min"],
		"->", editor._region["max"], " purple_edges=", _purple_count(editor))
	editor._blue_voxel = Vector3i(2, 0, 4)
	editor._refresh_selection_visuals()
	var sz_blue := EditorSupport.region_size(editor._region)
	print("BLUE_SWITCH blue=", editor._blue_voxel, " purple_edges=", _purple_count(editor),
		" expect_edges=12")
	editor._blue_voxel = blue_b
	editor._refresh_selection_visuals()
	editor._mouse_pos = Vector2(500.0, 320.0)
	editor._process(0.0)
	var blue_c: Vector3i = editor._blue_voxel
	print("EXTEND_LIVE_OTHER size=", EditorSupport.region_size(editor._region),
		" range=", editor._region["min"], "->", editor._region["max"],
		" blue_voxel=", blue_c, " purple_edges=", _purple_count(editor))
	editor._mouse_pos = Vector2(790.0, 420.0)
	editor._process(0.0)
	editor._handle_region_click(Vector2(790.0, 420.0))
	var sz_applied := EditorSupport.region_size(editor._region)
	print("EXTEND_APPLIED axis=", editor._pending_extend_axis, " panel=", ui._extend_panel.visible,
		" size=", sz_applied,
		" purple_edges=", _purple_count(editor), " expect_edges=12")
	var before_pos: Vector3 = editor._editor_camera.view_position
	editor._editor_camera.yaw = 0.42
	editor._editor_camera.pitch = -0.33
	editor._editor_camera._update_transform()
	editor.on_region_confirm()
	print("BATCH_PLACE ", before_place, " -> ", VoxelOps.voxel_count(ui.get_cfg()),
		" support=", editor._support_voxels.size(), " stage=", editor._pick_stage)
	print("CAMERA_PRESERVED pos=", editor._editor_camera.view_position.distance_to(before_pos) < 0.01,
		" yaw=", editor._editor_camera.yaw, " pitch=", editor._editor_camera.pitch)
	print("GROUND_RENDER voxels=", VoxelOps.voxel_count(ui.get_cfg()),
		" displayed=", LevelData.ground_voxels(ui.get_cfg()).size(),
		" pick_boxes=", editor._world._terrain_pick_boxes.size())
	editor.undo()
	editor.redo()
	# 延长过的区域可无视贴合限制任意放置
	editor.on_mode_pressed(1)
	editor.on_place_kind_pressed(0)
	editor._pick_stage = 2
	editor._region = {"min": Vector3i(40, 0, 40), "max": Vector3i(41, 0, 40)}
	editor._region_extended = true
	editor._refresh_selection_visuals()
	var attached: bool = editor._region_attached()
	editor.on_region_confirm()
	print("EXTEND_UNRESTRICTED attached=", attached,
		" voxels=", VoxelOps.voxel_count(ui.get_cfg()),
		" support=", editor._support_voxels.size())
	editor.undo()
	# 删除模式：把相机对准支撑面中心，按实际投影坐标点选已放置的地面方块 → 确定删除
	var focus := EditorSupport.center(editor._support_voxels)
	var look: Vector3 = (focus - editor._editor_camera.view_position).normalized()
	editor._editor_camera.yaw = atan2(-look.x, -look.z)
	editor._editor_camera.pitch = asin(clampf(look.y, -1.0, 1.0))
	editor._editor_camera._update_transform()
	editor.on_mode_pressed(2)
	var ground_voxels := VoxelOps.voxels_from_boxes(ui.get_cfg().get("ground", []))
	var gkeys := ground_voxels.keys()
	var v0: Vector3i = gkeys[0]
	var v1: Vector3i = gkeys[mini(1, gkeys.size() - 1)]
	var cam: Camera3D = editor.get_viewport().get_camera_3d()
	var p0: Vector2 = cam.unproject_position((Vector3(v0) + Vector3.ONE * 0.5) * LevelData.U)
	var p1: Vector2 = cam.unproject_position((Vector3(v1) + Vector3.ONE * 0.5) * LevelData.U)
	editor._mouse_pos = p0
	editor._handle_region_click(p0)
	editor._mouse_pos = p1
	editor._handle_region_click(p1)
	print("DELETE_REGION anchor=", editor._anchor_voxel, " second=", editor._second_voxel,
		" region=", editor._region, " attached=", editor._region_attached())
	var before_delete := VoxelOps.voxel_count(ui.get_cfg())
	editor.on_region_confirm()
	print("BATCH_DELETE ", before_delete, " -> ", VoxelOps.voxel_count(ui.get_cfg()),
		" support=", editor._support_voxels.size(), " status=", ui._status_label.text)
	# 放置/删除共用所选种类：只删当前种类，且平面/倾斜路径可按覆盖区域删除
	ui.load_cfg(CustomLevelStore.from_builtin("0.0"))
	editor.on_cfg_changed()
	editor.on_mode_pressed(2)
	editor.on_kind_pressed(LevelEditor.KIND_GROUND)
	var ground_before := VoxelOps.voxel_count(ui.get_cfg())
	var markers_before := (ui.get_cfg().get("markers", []) as Array).size()
	editor._pick_stage = 2
	editor._region = {"min": Vector3i(0, 0, 0), "max": Vector3i(1, 0, 1)}
	editor.on_region_confirm()
	print("DELETE_SELECTED_KIND selected=", editor._selected_kind,
		" ground=", ground_before, " -> ", VoxelOps.voxel_count(ui.get_cfg()),
		" markers=", markers_before, " -> ", (ui.get_cfg().get("markers", []) as Array).size(),
		" status=", ui._status_label.text)
	editor.on_kind_pressed(LevelEditor.KIND_PATH)
	var markers_path_before := (ui.get_cfg().get("markers", []) as Array).size()
	var ground_path_before := VoxelOps.voxel_count(ui.get_cfg())
	editor._pick_stage = 2
	editor._region = {"min": Vector3i(3, 1, 6), "max": Vector3i(7, 1, 6)}
	editor.on_region_confirm()
	print("DELETE_PLANAR_PATH selected=", editor._selected_kind,
		" markers=", markers_path_before, " -> ", (ui.get_cfg().get("markers", []) as Array).size(),
		" ground=", ground_path_before, " -> ", VoxelOps.voxel_count(ui.get_cfg()),
		" status=", ui._status_label.text)
	# 左栏仅三种模式，底部统一放置全部方块与方向物件按钮；无旧热键栏
	var mode_panel: PanelContainer = ui._hud_root.get_node_or_null("BlockModePanel")
	var bottom_bar: PanelContainer = ui._hud_root.get_node_or_null("BottomBlockBar")
	var bottom_rect: Rect2 = bottom_bar.get_global_rect() if bottom_bar != null else Rect2()
	print("EDITOR_UI modes=", ui._mode_buttons.size(), " kinds=", ui._kind_buttons.size(),
		" markers=", ui._marker_buttons.size(), " mode_panel=", mode_panel != null,
		" bottom_bar=", bottom_bar != null, " bottom_rect=", bottom_rect,
		" legacy_hotbar=", "_hotbar_slots" in ui)
	# 放置/删除只对选中区域生效：选区外单击不会改变方块数
	var cfg_before: int = VoxelOps.voxel_count(ui.get_cfg())
	editor.on_mode_pressed(1)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._handle_region_click(Vector2(640.0, 360.0))
	editor.on_mode_pressed(2)
	print("SELECTION_ONLY mode_switched=", editor._pick_stage,
		" voxels_unchanged=", VoxelOps.voxel_count(ui.get_cfg()) == cfg_before,
		" status=", ui._status_label.text)
	editor._clear_selection()
	await get_tree().create_timer(0.2).timeout

	# 方向物件：完整外貌实时预览、R 旋转 90°、Q 对称、两段式提交
	editor.on_marker_kind_pressed(PathMarkers.KIND_SPAWN)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._process(0.0)
	var hover_node: Node3D = editor._marker_preview_node
	print("MARKER_HOVER node=", hover_node != null,
		" meshes=", hover_node.get_child_count() if hover_node != null else 0,
		" dir=", editor._marker_dir,
		" buttons=", ui._marker_buttons.size())
	editor._handle_marker_click(Vector2(640.0, 360.0))
	var dir0: Vector3i = editor._marker_preview["dir"]
	editor._rotate_current_object()
	var dir1: Vector3i = editor._marker_preview["dir"]
	editor._mirror_current_object()
	print("MARKER_ROTATE_MIRROR dir=", dir0, " -> ", dir1,
		" mirror=", editor._marker_preview["mirror"],
		" meshes=", editor._marker_preview_node.get_child_count())
	editor._handle_marker_click(Vector2(640.0, 360.0))
	var placed_markers: Array = ui.get_cfg().get("markers", [])
	print("MARKER_COMMIT count=", placed_markers.size(), " first=", placed_markers[0])

	# 平面路径放置预览：起点自动吸附正方体棱中点，轮廓与本体同一网格
	editor.on_marker_kind_pressed(PathMarkers.KIND_PATH)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._process(0.0)
	editor._handle_marker_click(Vector2(640.0, 360.0))
	editor._mouse_pos = Vector2(700.0, 390.0)
	editor._process(0.0)
	var path_preview: Node3D = editor._marker_preview_node
	print("PATH_PREVIEW single_mesh=", path_preview != null and path_preview.get_child_count() == 1,
		" start_edge=", editor._path_start_hit.get("edge", {}),
		" visible=", path_preview.visible if path_preview != null else false)
	editor._clear_preview()

	# 三类物件在 6 个方向平面上构建完整外貌，并支持拐点按相邻路径自动推断
	var plane_normals := [Vector3i(0, 1, 0), Vector3i(0, -1, 0),
		Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
	var all_mesh_counts: Array = []
	for kind in [PathMarkers.KIND_SPAWN, PathMarkers.KIND_PATH, PathMarkers.KIND_CORNER,
			PathMarkers.KIND_GOAL]:
		var mesh_counts: Array[int] = []
		for n in plane_normals:
			var d := PathMarkers.snap_dir(Vector3i(0, 0, 1), n)
			var m := PathMarkers.make(kind, Vector3i(3, -1, 3), n, d, false)
			var vis := PathMarkers.build_visual(m)
			mesh_counts.append(vis.get_child_count())
			vis.queue_free()
		all_mesh_counts.append(mesh_counts)
		editor._commit_marker(PathMarkers.make(kind, Vector3i(3, -1, 3),
			Vector3i(0, 1, 0), Vector3i(0, 0, 1), kind == PathMarkers.KIND_CORNER))
	print("MARKER_PLANES mesh_counts=", all_mesh_counts,
		" stored=", (ui.get_cfg().get("markers", []) as Array).size())
	var corner := PathMarkers.make(PathMarkers.KIND_CORNER, Vector3i(4, -1, 4),
		Vector3i(0, 1, 0), Vector3i(0, 0, 1), false)
	var inferred := PathMarkers.infer_corner(corner, ui.get_cfg()["markers"])
	print("MARKER_CORNER_INFER dir=", corner["dir"], " -> ", inferred["dir"],
		" mirror=", inferred["mirror"])

	# 平面路径段（同平面斜向，起终点覆盖完整格子，逐格拉伸图案，无内部分割线）+ 细线粗度 + 拐点外层轮廓
	var up := Vector3i(0, 1, 0)
	var seg_m := PathMarkers.make_segment(
		GameData.face_center(Vector3i(1, -1, 1), up),
		GameData.face_center(Vector3i(4, -1, 2), up), up)
	var seg_basis := PathMarkers.segment_basis(seg_m)
	var seg_vis := PathMarkers.build_visual(seg_m)
	var seg_red_tris := 0
	for c in seg_vis.get_children():
		if c.name == "PathSurface":
			seg_red_tris = (c as MeshInstance3D).mesh.get_faces().size()
	print("PLANE_SEGMENT children=", seg_vis.get_child_count(),
		" thickness=", PathMarkers.BAR_THICKNESS, " support_thick=", EditorSupport.OUTLINE_THICKNESS,
		" length_u=", seg_basis["length_u"], " origin=", seg_basis["origin"],
		" spans=", seg_basis["spans"], " red_verts=", seg_red_tris)
	var cross_plane := PathMarkers.make_segment(
		GameData.face_center(Vector3i(1, -1, 1), up),
		GameData.face_center(Vector3i(4, -1, 2), up), up)
	cross_plane["end"] = Vector3(60.0, 45.0, 30.0)
	print("PLANE_SEGMENT cross_valid=", PathMarkers.is_valid(cross_plane),
		" from_cfg_projected=", PathMarkers.from_cfg(PathMarkers.to_cfg(cross_plane))["end"])
	seg_vis.queue_free()
	var corner_vis := PathMarkers.build_visual(PathMarkers.make(
		PathMarkers.KIND_CORNER, Vector3i(4, -1, 4), up, Vector3i(0, 0, 1), false))
	var corner_edge_tris := 0
	for c in corner_vis.get_children():
		if c.name == "PathSurface":
			corner_edge_tris = (c as MeshInstance3D).mesh.get_faces().size()
	corner_vis.queue_free()
	print("CORNER_SURFACE faces=", corner_edge_tris, " bars=", corner_edge_tris / 6)
	var seg_chain := PathMarkers.build_enemy_polyline([
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_SPAWN,
			Vector3i(2, -1, 2), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(PathMarkers.make_segment(
			GameData.face_center(Vector3i(2, -1, 3), up),
			GameData.face_center(Vector3i(4, -1, 3), up), up)),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_GOAL,
			Vector3i(5, -1, 3), up, Vector3i(1, 0, 0)))
	])
	print("PLANE_SEGMENT_ENEMY_CHAIN points=", seg_chain)

	# 倾斜路径：两端为宽 3 格的棱边，按平面路径图案逐格拉伸，连接不同高度
	var ramp_m := PathMarkers.make_ramp(Vector3(22.5, 0.0, 37.5),
		Vector3(22.5, 30.0, 67.5), Vector3i(1, 0, 0))
	var ramp_basis := PathMarkers.ramp_basis(ramp_m)
	var ramp_vis := PathMarkers.build_visual(ramp_m)
	var ramp_red_verts := 0
	for c in ramp_vis.get_children():
		if c.name == "PathSurface":
			ramp_red_verts = (c as MeshInstance3D).mesh.get_faces().size()
	print("RAMP_DIAGONAL kind=", int(ramp_m["kind"]), " valid=", PathMarkers.is_valid(ramp_m),
		" side=", ramp_m["side"], " normal=", ramp_m["normal"],
		" basis_n=", ramp_basis["n"], " spans=", ramp_basis["spans"],
		" children=", ramp_vis.get_child_count(), " red_verts=", ramp_red_verts)
	ramp_vis.queue_free()
	var ramp_chain := PathMarkers.build_enemy_polyline([
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_SPAWN,
			Vector3i(2, -1, 2), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(PathMarkers.make_ramp(Vector3(37.5, 0.0, 52.5),
			Vector3(37.5, 30.0, 67.5), Vector3i(1, 0, 0))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_GOAL,
			Vector3i(2, 1, 5), up, Vector3i(0, 0, 1)))
	])
	print("RAMP_ENEMY_CHAIN points=", ramp_chain)
	print("EDGE_SNAP ", editor._snap_to_cube_edge({
		"voxel": Vector3i(3, -1, 3), "hit": Vector3(52.5, 0.4, 52.9)
	}))
	# 正方体棱边对齐新格式：允许 1 格长平面路径，斜坡连续上高台，轮廓与路径同网格
	var one_cell := PathMarkers.make_segment(Vector3(22.5, 15.0, 30.0),
		Vector3(22.5, 15.0, 45.0), up, "", 1, 0, Vector3i(1, 0, 0))
	var edge_chain := PathMarkers.build_enemy_polyline([
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_SPAWN,
			Vector3i(1, 0, 1), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(one_cell),
		PathMarkers.to_cfg(PathMarkers.make_ramp(Vector3(22.5, 15.0, 45.0),
			Vector3(22.5, 45.0, 60.0), Vector3i(1, 0, 0), up)),
		PathMarkers.to_cfg(PathMarkers.make_segment(Vector3(22.5, 45.0, 60.0),
			Vector3(22.5, 45.0, 75.0), up, "", 1, 0, Vector3i(1, 0, 0))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_GOAL,
			Vector3i(1, 2, 5), up, Vector3i(0, 0, 1)))
	])
	var edge_vis := PathMarkers.build_visual(one_cell)
	var edge_names: Array[String] = []
	for c in edge_vis.get_children():
		edge_names.append(c.name)
	edge_vis.queue_free()
	print("EDGE_PATH one_cell_len=", PathMarkers.segment_basis(one_cell)["length_u"],
		" chain=", edge_chain, " visual=", edge_names)
	editor._anchor_voxel = Vector3i(4, -1, 4)
	editor._region = {"min": Vector3i(4, -1, 4), "max": Vector3i(4, -1, 4)}
	editor._mouse_pos = Vector2(700.0, 400.0)
	print("EXTEND_RAY ", editor._extend_region_from_ray(0, false),
		" point=", editor._extend_ray_point)
	editor._clear_selection()

	# 出怪口 + 路径 + 重合拐点推导真实敌人路径
	var route_markers: Array = [
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_SPAWN, Vector3i(2, -1, 2), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_PATH, Vector3i(2, -1, 3), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_CORNER, Vector3i(2, -1, 4), up, Vector3i(0, 0, 1))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_PATH, Vector3i(2, -1, 4), up, Vector3i(1, 0, 0))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_PATH, Vector3i(3, -1, 4), up, Vector3i(1, 0, 0))),
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_GOAL, Vector3i(4, -1, 4), up, Vector3i(1, 0, 0)))
	]
	var chain := PathMarkers.build_enemy_polyline(route_markers)
	print("MARKER_ENEMY_CHAIN points=", chain)
	var areas := PathMarkers.goal_areas({"markers": route_markers})
	var enemy_probe: Node3D = load("res://scripts/enemy.gd").new()
	enemy_probe.cell_size = LevelData.U
	enemy_probe.goal_areas = areas
	var inside_pt: Vector3 = areas[0]["center"]
	var outside_pt: Vector3 = areas[0]["center"] + Vector3(0.0, 0.0, 2.0 * LevelData.U)
	print("GOAL_AREAS count=", areas.size(), " center=", areas[0]["center"],
		" inside=", enemy_probe._is_inside_goal(inside_pt),
		" outside=", enemy_probe._is_inside_goal(outside_pt))
	enemy_probe.queue_free()
	var route_cfg := CustomLevelStore.default_cfg()
	route_cfg["path"] = []
	route_cfg["markers"] = route_markers
	route_cfg["ground"] = [{"x": 0, "y": -1, "z": 0, "w": 8, "h": 1, "d": 8}]
	print("MARKER_ROUTE_VALID errors=", CustomLevelStore.validate(route_cfg),
		" ground_kept=", LevelData.ground_voxels(route_cfg).size())
	var saved_host_cfg: Dictionary = editor._level_cfg
	editor._level_cfg = route_cfg
	var route_world := LevelWorld.new()
	editor.add_child(route_world)
	route_world.setup(editor, false)
	route_world.build(route_cfg)
	print("MARKER_ROUTE_WORLD enemy_path=", route_world._enemy_path != null,
		" spawn_paths=", route_world._spawn_paths.size(),
		" length=", route_world._enemy_path.curve.get_baked_length() if route_world._enemy_path != null else 0.0,
		" chain_points=", chain.size())
	route_world.clear_build()
	route_world.queue_free()
	editor._level_cfg = saved_host_cfg
	editor._editor_camera.make_current()
	editor.on_cfg_changed()

	# 固定回合组：不同关卡出怪口共用同一编组，波次自动套用
	print("ROUND_GROUPS ids=", RoundGroups.ids(), " buttons=", ui._round_group_option.item_count)
	editor.on_round_group_selected("armored_5")
	var spawn_markers: Array = []
	for entry in ui.get_cfg().get("markers", []):
		if int(entry.get("kind", -1)) == PathMarkers.KIND_SPAWN:
			spawn_markers.append(entry)
	print("ROUND_GROUP_BOUND spawns=", spawn_markers.size(),
		" first=", spawn_markers[0] if not spawn_markers.is_empty() else {})
	var level_a := CustomLevelStore.default_cfg()
	var level_b := CustomLevelStore.default_cfg()
	level_a["ground"] = [{"x": 0, "y": -1, "z": 0, "w": 8, "h": 1, "d": 8}]
	level_b["ground"] = [{"x": 0, "y": -1, "z": 0, "w": 8, "h": 1, "d": 8}]
	var spawn_a := PathMarkers.make(PathMarkers.KIND_SPAWN, Vector3i(2, -1, 2), up,
		Vector3i(0, 0, 1), false, "armored_5")
	var spawn_b := PathMarkers.make(PathMarkers.KIND_SPAWN, Vector3i(3, -1, 3), up,
		Vector3i(1, 0, 0), false, "armored_5")
	level_a["markers"] = [PathMarkers.to_cfg(spawn_a), PathMarkers.to_cfg(PathMarkers.make(
		PathMarkers.KIND_PATH, Vector3i(2, -1, 3), up, Vector3i(0, 0, 1)))]
	level_b["markers"] = [PathMarkers.to_cfg(spawn_b), PathMarkers.to_cfg(PathMarkers.make(
		PathMarkers.KIND_PATH, Vector3i(4, -1, 3), up, Vector3i(1, 0, 0)))]
	var waves_a: Array = RoundGroups.apply_to_cfg(level_a)["waves"]
	var waves_b: Array = RoundGroups.apply_to_cfg(level_b)["waves"]
	print("ROUND_GROUP_SHARED waves_a=", waves_a.size(), " waves_b=", waves_b.size(),
		" same=", waves_a == waves_b,
		" valid_a=", CustomLevelStore.validate(level_a).size(),
		" valid_b=", CustomLevelStore.validate(level_b).size())

	# 100 回合长组与区间截取：关卡波次取自组内指定回合段
	for cid in ["century_vanguard", "century_swarm", "century_bulwark"]:
		var grp: Dictionary = RoundGroups.get_group(cid)
		print("CENTURY_GROUP id=", cid, " waves=", (grp.get("waves", []) as Array).size(),
			" default=", RoundGroups.default_count(cid))
	var seg_cfg := CustomLevelStore.default_cfg()
	seg_cfg["ground"] = [{"x": 0, "y": -1, "z": 0, "w": 8, "h": 1, "d": 8}]
	var seg_spawn := PathMarkers.make(PathMarkers.KIND_SPAWN, Vector3i(2, -1, 2), up,
		Vector3i(0, 0, 1), false, "century_vanguard", 21, 6)
	seg_cfg["markers"] = [PathMarkers.to_cfg(seg_spawn), PathMarkers.to_cfg(PathMarkers.make(
		PathMarkers.KIND_PATH, Vector3i(2, -1, 3), up, Vector3i(0, 0, 1)))]
	var seg_waves: Array = RoundGroups.apply_to_cfg(seg_cfg)["waves"]
	var full_waves: Array = RoundGroups.waves_of("century_vanguard", 21, 6)
	var boss_wave: Dictionary = RoundGroups.waves_of("century_vanguard", 40, 1)[0]
	print("CENTURY_RANGE range=", RoundGroups.range_of("century_vanguard", seg_cfg),
		" waves=", seg_waves.size(), " same=", seg_waves == full_waves,
		" first_reward=", seg_waves[0].get("reward", 0),
		" boss_round_40_reward=", boss_wave.get("reward", 0),
		" errors=", CustomLevelStore.validate(seg_cfg))
	editor.on_round_group_selected("century_swarm")
	editor.on_round_range_selected(35, 8)
	print("CENTURY_EDITOR spins=", ui._round_start_spin.value, "/", ui._round_count_spin.value,
		" desc=", ui._round_group_desc.text,
		" bound=", RoundGroups.spawn_range(ui.get_cfg()))

	# 路径穿墙拦截：贴墙/绕行允许，穿过实心方块的方向物件直接拒绝
	var saved_ui_cfg: Dictionary = ui.get_cfg().duplicate(true)
	ui.load_cfg(CustomLevelStore.from_builtin("0.1"))
	editor.on_cfg_changed()
	var crossing := PathMarkers.make_segment(Vector3(37.5, 15.0, 97.5),
		Vector3(112.5, 15.0, 97.5), Vector3i(0, 1, 0))
	var rejected: bool = not bool(editor._commit_marker(crossing))
	var wall_status: String = ui._status_label.text
	var clean := PathMarkers.make_segment(Vector3(37.5, 15.0, 97.5),
		Vector3(45.0, 15.0, 97.5), Vector3i(0, 1, 0))
	var accepted: bool = bool(editor._commit_marker(clean))
	print("WALL_GUARD rejected=", rejected, " accepted=", accepted, " status=", wall_status)
	ui.load_cfg(saved_ui_cfg)
	editor.on_cfg_changed()

	# 选区 R/Q 旋转与镜像
	editor.on_mode_pressed(0)
	editor._mouse_pos = Vector2(640.0, 360.0)
	editor._handle_region_click(Vector2(640.0, 360.0))
	editor._mouse_pos = Vector2(700.0, 390.0)
	editor._handle_region_click(Vector2(700.0, 390.0))
	var region_before: Dictionary = editor._region.duplicate(true)
	editor._rotate_current_object()
	editor._mirror_current_object()
	print("REGION_ROTATE_MIRROR ", region_before, " -> ", editor._region)
	editor._clear_selection()

	# 背包菜单与内置模板载入
	editor.toggle_menu()
	await get_tree().process_frame
	var menu_layer: Node = ui._menu_root.get_parent()
	print("MENU_OVERLAY hud_visible=", ui._hud_root.visible,
		" menu_visible=", ui._menu_root.visible,
		" menu_top=", menu_layer.get_child(menu_layer.get_child_count() - 1) == ui._menu_root)
	var left_panel: PanelContainer = ui._menu_root.get_child(0)
	var right_panel: PanelContainer = ui._menu_root.get_child(1)
	var lr: Rect2 = left_panel.get_global_rect()
	var rr: Rect2 = right_panel.get_global_rect()
	print("MENU_LAYOUT left=", lr, " right=", rr, " center_gap=", rr.position.x - lr.end.x,
		" margins=", Vector4(lr.position.x, lr.position.y, 1280.0 - rr.end.x, 720.0 - rr.end.y))
	var lroot: VBoxContainer = left_panel.get_child(0)
	var lbody: VBoxContainer = lroot.get_child(1).get_child(0)
	var max_row_w := 0.0
	for c in lbody.get_children():
		max_row_w = maxf(max_row_w, (c as Control).get_combined_minimum_size().x)
	print("MENU_ROW_MAX_W ", max_row_w, " inner_avail=", lr.size.x - 32.0)
	var rbody: VBoxContainer = right_panel.get_child(0).get_child(1).get_child(0)
	for i in rbody.get_child_count():
		var c: Control = rbody.get_child(i)
		print("RIGHT_CHILD ", i, " ", c.get_class(), " rect=", c.get_global_rect())
	for i in lbody.get_child_count():
		var c: Control = lbody.get_child(i)
		print("LEFT_CHILD ", i, " ", c.get_class(), " rect=", c.get_global_rect())
	ui.load_cfg(CustomLevelStore.from_builtin("0.1"))
	editor.on_cfg_changed()
	var template_id := str(ui.get_cfg()["id"])
	var cfg_with_marker: Dictionary = ui.get_cfg()
	cfg_with_marker["markers"] = [
		PathMarkers.to_cfg(PathMarkers.make(PathMarkers.KIND_SPAWN,
			Vector3i(5, -1, 5), Vector3i(0, 1, 0), Vector3i(0, 0, 1), false, "starter_3")),
		PathMarkers.to_cfg(PathMarkers.make(
			PathMarkers.KIND_PATH, Vector3i(5, -1, 5), Vector3i(1, 0, 0), Vector3i(0, 1, 0), true))
	]
	ui.load_cfg(cfg_with_marker)
	editor.on_cfg_changed()
	ui._on_export_pressed()
	print("EXPORT_STATUS ", ui._menu_status_label.text,
		" file=", CustomLevelStore.id_to_file(template_id),
		" exists=", FileAccess.file_exists(CustomLevelStore.id_to_file(template_id)))
	ui._on_import_pressed()
	print("IMPORT_STATUS ", ui._menu_status_label.text)
	var probe_id := "import_probe_tmp"
	var probe_cfg := CustomLevelStore.from_builtin("0.1")
	probe_cfg["id"] = probe_id
	var ext_file := OS.get_environment("TEMP").path_join("lspt_import_probe.json")
	var ext_writer := FileAccess.open(ext_file, FileAccess.WRITE)
	if ext_writer != null:
		ext_writer.store_string(JSON.stringify(CustomLevelStore.serialize_cfg(probe_cfg), "\t"))
		ext_writer.close()
	var imported := CustomLevelStore.import_from_file(ext_file)
	print("IMPORT_FILE id=", str(imported.get("id", "")),
		" copied=", FileAccess.file_exists(CustomLevelStore.id_to_file(probe_id)),
		" errors=", CustomLevelStore.validate(imported).size())
	CustomLevelStore.delete_level(probe_id)
	DirAccess.remove_absolute(ext_file)
	editor.toggle_menu()
	print("MENU_CLOSED hud_visible=", ui._hud_root.visible,
		" menu_visible=", ui._menu_root.visible)
	await get_tree().create_timer(0.3).timeout

	var loaded := CustomLevelStore.load_cfg(template_id)
	print("LOADED ", template_id, " errors=", CustomLevelStore.validate(loaded).size(),
		" markers=", (loaded.get("markers", []) as Array).size(),
		" marker=", loaded.get("markers", []))

	CustomLevelStore.request_play(ui.get_cfg())
	var level: Node = load("res://scenes/custom_level.tscn").instantiate()
	get_tree().root.add_child(level)
	await get_tree().create_timer(1.0).timeout
	print("PLAYING ", level.scene_file_path, " cfg_id=", str(level._level_cfg.get("id", "")),
		" custom=", level._is_custom_level, " limit=", LevelData.ground_distance_limit,
		" waves=", (level._level_cfg.get("waves", []) as Array).size())

	# 多段平面路径 + 拐点串联真实存档回归（不依赖本地存档是否存在）
	var saved_cfg := CustomLevelStore.load_cfg("custom_1")
	if not saved_cfg.is_empty():
		var saved_chain := PathMarkers.build_enemy_polyline(saved_cfg.get("markers", []))
		var saved_len := 0.0
		for i in range(1, saved_chain.size()):
			saved_len += saved_chain[i].distance_to(saved_chain[i - 1])
		print("SAVED_1_CHAIN points=", saved_chain.size(),
			" cells=", saved_len / LevelData.U,
			" last=", saved_chain[saved_chain.size() - 1] if not saved_chain.is_empty() else Vector3.ZERO)

	# ---- 本轮优化回归（只打印诊断，不写断言） ----
	# 1. 紫色 12 长棱 O(1) 构建耗时（4096 格上限区域）
	var big_region := {"min": Vector3i(0, 0, 0), "max": Vector3i(31, 3, 31)}
	var t_p0 := Time.get_ticks_usec()
	for i in 20:
		editor._update_purple_outline(big_region)
	print("PURPLE_PERF 20x_update_ms=", (Time.get_ticks_usec() - t_p0) / 1000.0)
	editor._clear_selection()

	# 2. 元数据/支撑变更不触发世界重建 + 回合组撤销 + 跨地图历史隔离
	editor.load_editor_cfg(CustomLevelStore.from_builtin("0.1"))
	var wb_before: int = editor._world_build_count
	editor.on_round_group_selected("armored_5")
	editor.on_round_range_selected(2, 3)
	print("ROUND_META_NO_REBUILD world_delta=", editor._world_build_count - wb_before,
		" hist=", editor._history.size(),
		" status=", ui._status_label.text,
		" validation=", ui._validation_label.text)
	editor.undo()
	editor.undo()
	print("ROUND_UNDO group_id=", RoundGroups.spawn_group_id(ui.get_cfg()),
		" hist_left=", editor._history.size())

	editor.on_mode_pressed(editor.MODE_PLACE)
	editor.on_kind_pressed(LevelEditor.KIND_SUPPORT)
	editor._pick_stage = 2
	editor._region = {"min": Vector3i(40, -1, 40), "max": Vector3i(41, -1, 40)}
	editor._region_extended = true
	var wb_sup_before: int = editor._world_build_count
	var sup_n_before: int = editor._support_voxels.size()
	editor.on_region_confirm()
	print("SUPPORT_ONLY_NO_WORLD_REBUILD world_delta=", editor._world_build_count - wb_sup_before,
		" support=", sup_n_before, "->", editor._support_voxels.size())

	editor._support_voxels[Vector3i(77, 77, 77)] = true
	editor.load_editor_cfg(CustomLevelStore.default_cfg())
	editor.undo()
	print("MAP_SWITCH_ISOLATION id=", ui.get_cfg()["id"],
		" hist=", editor._history.size(),
		" leaked_support=", editor._support_voxels.has(Vector3i(77, 77, 77)),
		" dirty=", editor.has_unsaved_changes())

	# 3. 地面过远裁剪校验不受编辑器 INF 影响
	var far_cfg := CustomLevelStore.default_cfg()
	far_cfg["id"] = "diag_far_ground"
	far_cfg["ground"] = [{"x": 100, "y": -1, "z": 100, "w": 2, "h": 1, "d": 2}]
	far_cfg["path"] = [Vector3(0, 0, 0), Vector3(30, 0, 0)]
	far_cfg["waves"] = [{"reward": 10, "groups": [{"enemy": "basic_white", "count": 1, "interval": 0.5, "delay": 0.0}]}]
	print("GROUND_CLIP_VALIDATE editor_global_limit=", LevelData.ground_distance_limit,
		" errors=", CustomLevelStore.validate(far_cfg))
	_check_ground_clipping(far_cfg)

	# 4. 未保存守卫弹窗取消/确认流程 + 导入非法 ID 自动修正与防覆盖
	editor.on_mode_pressed(editor.MODE_PLACE)
	editor.on_kind_pressed(LevelEditor.KIND_GROUND)
	editor._pick_stage = 2
	editor._region = {"min": Vector3i(20, 0, 20), "max": Vector3i(21, 0, 20)}
	editor._region_extended = true
	var vox_before_dirty: int = editor._ground_voxels_cache.size()
	editor.on_region_confirm()
	print("UNSAVED_DIRTY dirty=", editor.has_unsaved_changes(),
		" voxels=", vox_before_dirty, "->", editor._ground_voxels_cache.size())
	var guard_ran: Array = []
	ui.guard_unsaved("测试操作", func(): guard_ran.append(1))
	print("UNSAVED_GUARD_OPEN open=", ui.is_confirmation_open(), " ran_before=", guard_ran.size())
	ui.cancel_pending()
	print("UNSAVED_GUARD_CANCEL open=", ui.is_confirmation_open(), " ran_after_cancel=", guard_ran.size())
	ui.guard_unsaved("测试操作", func(): guard_ran.append(2))
	ui.confirm_pending()
	print("UNSAVED_GUARD_CONFIRM ran_after_confirm=", guard_ran)

	var bad_id_cfg := CustomLevelStore.from_builtin("0.1")
	bad_id_cfg["id"] = "bad id!"
	var raw_bad := JSON.stringify(CustomLevelStore.serialize_cfg(bad_id_cfg))
	var bad_path := OS.get_environment("TEMP").path_join("lspt_import_bad_id.json")
	var bw := FileAccess.open(bad_path, FileAccess.WRITE)
	if bw != null:
		bw.store_string(raw_bad)
		bw.close()
	var fixed_import := CustomLevelStore.import_from_file(bad_path)
	var reload_fixed := CustomLevelStore.load_cfg(str(fixed_import.get("id", "")))
	print("IMPORT_FIX_ID id=", str(fixed_import.get("id", "")),
		" valid=", CustomLevelStore.is_valid_id(str(fixed_import.get("id", ""))),
		" reloaded_id_match=", str(reload_fixed.get("id", "")) == str(fixed_import.get("id", "")),
		" file_exists=", FileAccess.file_exists(CustomLevelStore.id_to_file(str(fixed_import.get("id", "")))))
	var fixed_id_first := str(fixed_import.get("id", ""))
	var fixed_import2 := CustomLevelStore.import_from_file(bad_path)
	var fixed_id_second := str(fixed_import2.get("id", ""))
	print("IMPORT_NO_OVERWRITE first=", fixed_id_first, " second=", fixed_id_second,
		" first_still_exists=", FileAccess.file_exists(CustomLevelStore.id_to_file(fixed_id_first)),
		" both_distinct=", fixed_id_first != fixed_id_second)
	CustomLevelStore.delete_level(fixed_id_first)
	CustomLevelStore.delete_level(fixed_id_second)
	DirAccess.remove_absolute(bad_path)

	# 5. 打开 A 后把 ID 改为 B，撤销/重做和试玩返回均不能跳过覆盖 B 的确认。
	var source := CustomLevelStore.from_builtin("0.0")
	source["id"] = "source_A"
	var target := CustomLevelStore.from_builtin("0.1")
	target["id"] = "target_B"
	CustomLevelStore.save_cfg(source)
	CustomLevelStore.save_cfg(target)
	var target_file := CustomLevelStore.id_to_file("target_B")
	var original := FileAccess.get_file_as_string(target_file)
	ui._open_saved_now("source_A")
	ui._id_edit.text = "target_B"
	ui._on_meta_text_changed("target_B")
	editor.on_round_range_selected(1, 3)
	editor.undo()
	editor.redo()
	ui._on_export_pressed()
	var export_guard: bool = ui.is_confirmation_open()
	ui.cancel_pending()
	print("EXPORT_CANCEL guarded=", export_guard, " source=", ui.get_opened_file_id(),
		" unchanged=", original == FileAccess.get_file_as_string(target_file))

	# 导入一个 ID 仅大小写不同的外部文件。在大小写不敏感的文件系统上应自动改名。
	var other := source.duplicate(true)
	other["id"] = "target_b"
	var case_path := ProjectSettings.globalize_path("user://lspt_case_probe.json")
	var case_file := FileAccess.open(case_path, FileAccess.WRITE)
	case_file.store_string(JSON.stringify(CustomLevelStore.serialize_cfg(other)))
	case_file.close()
	var imported_case := CustomLevelStore.import_from_file(case_path)
	print("IMPORT_CASE id=", imported_case.get("id", ""),
		" unchanged=", original == FileAccess.get_file_as_string(target_file))
	DirAccess.remove_absolute(case_path)

	editor._support_voxels[Vector3i(12, -2, 12)] = true
	editor.save_resume_state()
	var ed2: Node = load("res://scenes/level_editor.tscn").instantiate()
	get_tree().root.add_child(ed2)
	await get_tree().process_frame
	await get_tree().process_frame
	print("RESUME_RESTORE id=", str(ed2._ui.get_cfg().get("id", "")),
		" has_support=", ed2._support_voxels.has(Vector3i(12, -2, 12)),
		" hist_restored=", ed2._history.size() == editor._history.size())
	ed2._ui.save_current()
	var save_guard: bool = ed2._ui.is_confirmation_open()
	var resumed_source: String = ed2._ui.get_opened_file_id()
	ed2._ui.confirm_pending()
	print("RESUME_SAVE guarded=", save_guard, " before=", resumed_source,
		" after=", ed2._ui.get_opened_file_id(), " dirty=", ed2.has_unsaved_changes(),
		" written=", CustomLevelStore.load_cfg("target_B").get("name") == source["name"])
	ed2.queue_free()
	editor._editor_camera.make_current()
	await get_tree().process_frame

	CustomLevelStore.delete_level(default_id)
	CustomLevelStore.delete_level(template_id)
	level.queue_free()
	editor.queue_free()
	menu.queue_free()
	for i in 4:
		await get_tree().process_frame
