extends RefCounted
## 编辑器专属「支撑方块」：仅存在于关卡编辑器，不写入 cfg["ground"]、不进入 JSON，
## 正式关卡（LevelWorld / LevelData）不会加载。外貌为半透明方块 + 白色轮廓。
## 默认进入编辑器时提供 10×10 支撑面，作为搭建真实地面方块的基底。

const U := 15.0
const DEFAULT_SPAN := 10
const OUTLINE_THICKNESS := 0.14  ## 支撑方块白色分割线粗度（世界单位，远细于旧版 0.55）
const PURPLE_OUTLINE_THICKNESS := 0.55  ## 编辑器紫色选区轮廓粗度（明显粗于支撑白线）


static func default_voxels() -> Dictionary:
	## 默认 10×10 支撑方块平面（y = -1 层）。
	var out: Dictionary = {}
	for x in range(DEFAULT_SPAN):
		for z in range(DEFAULT_SPAN):
			out[Vector3i(x, -1, z)] = true
	return out


static func voxels_to_array(voxels: Dictionary) -> Array:
	var out: Array = []
	for v in voxels.keys():
		var vi: Vector3i = v
		out.append([vi.x, vi.y, vi.z])
	return out


static func array_to_voxels(arr: Array) -> Dictionary:
	var out: Dictionary = {}
	for item in arr:
		if item is Array and item.size() >= 3:
			out[Vector3i(int(item[0]), int(item[1]), int(item[2]))] = true
	return out


static func center(voxels: Dictionary) -> Vector3:
	if voxels.is_empty():
		return Vector3(5.0 * U, -0.5 * U, 5.0 * U)
	var sum := Vector3.ZERO
	for v in voxels.keys():
		sum += (Vector3(v) + Vector3.ONE * 0.5) * U
	return sum / float(voxels.size())


static func is_supported(voxel: Vector3i, ground_voxels: Dictionary,
		support_voxels: Dictionary) -> bool:
	## 六邻域只要存在一个已有方块（真实地面或支撑方块），该位置即可放置。
	var dirs: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0),
			Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
	for d in dirs:
		var n := voxel + d
		if ground_voxels.has(n) or support_voxels.has(n):
			return true
	return false


static func build_visual(voxels: Dictionary, occupied: Dictionary = {}) -> Node3D:
	## 高透明灰色外露面 + 白色轮廓；被其他面/方块挡住的面与边不显示。
	var root := Node3D.new()
	root.name = "EditorSupportBlocks"
	if voxels.is_empty():
		return root
	var centers: Array[Vector3] = []
	var face_transforms: Array[Transform3D] = []
	var dirs := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0),
			Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
	for v in voxels.keys():
		var vi: Vector3i = v
		var center := (Vector3(vi) + Vector3.ONE * 0.5) * U
		centers.append(center)
		for d in dirs:
			var n: Vector3i = vi + d
			if voxels.has(n) or occupied.has(n):
				continue  # 被相邻方块封住的内部面不绘制
			var nv := Vector3(d)
			var up := Vector3.UP if absf(nv.y) < 0.9 else Vector3.FORWARD
			var basis := Basis.looking_at(-nv, up)
			face_transforms.append(Transform3D(basis, center + nv * (U * 0.5)))
	if face_transforms.is_empty():
		return root
	var quad := QuadMesh.new()
	quad.size = Vector2(U, U)
	var body := MultiMesh.new()
	body.transform_format = MultiMesh.TRANSFORM_3D
	body.mesh = quad
	body.instance_count = face_transforms.size()
	for i in face_transforms.size():
		body.set_instance_transform(i, face_transforms[i])
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.55, 0.58, 0.62, 0.45)
	body_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	body_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	body_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	var body_inst := MultiMeshInstance3D.new()
	body_inst.name = "SupportBodies"
	body_inst.multimesh = body
	body_inst.material_override = body_mat
	body_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(body_inst)

	var outlines := build_outlines(centers, Color(1.0, 1.0, 1.0, 1.0), true)
	outlines.name = "SupportOutlines"
	root.add_child(outlines)
	return root


static func build_outlines(centers: Array[Vector3], color: Color,
		depth_occluded: bool = false, thickness: float = OUTLINE_THICKNESS) -> Node3D:
	## 为一批方块中心批量生成线框轮廓（3 个 MultiMesh 绘制调用）。
	var root := Node3D.new()
	root.name = "VoxelOutlines"
	if centers.is_empty():
		return root
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if depth_occluded:
		# 白色轮廓在灰面之后渲染并接受深度测试：被面挡住的边自动隐藏。
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
		mat.render_priority = 1
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var h := U * 0.5 + 0.07
	var t := thickness
	var specs := [
		[Vector3(U + t, t, t), [Vector3(0, -h, -h), Vector3(0, -h, h),
			Vector3(0, h, -h), Vector3(0, h, h)]],
		[Vector3(t, U + t, t), [Vector3(-h, 0, -h), Vector3(-h, 0, h),
			Vector3(h, 0, -h), Vector3(h, 0, h)]],
		[Vector3(t, t, U + t), [Vector3(-h, -h, 0), Vector3(-h, h, 0),
			Vector3(h, -h, 0), Vector3(h, h, 0)]]
	]
	for s in specs:
		var size: Vector3 = s[0]
		var offsets: Array = s[1]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = bar
		mm.instance_count = centers.size() * offsets.size()
		var idx := 0
		for center in centers:
			for k in offsets.size():
				var off := Vector3(offsets[k])
				mm.set_instance_transform(idx, Transform3D(Basis().scaled(size), center + off))
				idx += 1
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(inst)
	return root


static func _axis_i(axis: int, value: int) -> Vector3i:
	return Vector3i(value if axis == 0 else 0,
		value if axis == 1 else 0,
		value if axis == 2 else 0)


static func exterior_edge_transforms(region_voxels: Dictionary,
		draw_voxels: Dictionary, thickness: float) -> Array:
	## 计算区域最外层角棱的 Transform3D，按 3 个棱延伸轴向分组；供轮廓构建与几何诊断共用。
	var h := U * 0.5 + 0.07
	var t := thickness
	var transforms: Array[Array] = [[], [], []]
	var seen: Dictionary = {}
	for v in draw_voxels.keys():
		var vi: Vector3i = v
		if not region_voxels.has(vi):
			continue
		var center := (Vector3(vi) + Vector3.ONE * 0.5) * U
		for axis in 3:
			var a1 := (axis + 1) % 3
			var a2 := (axis + 2) % 3
			for s1 in [-1, 1]:
				for s2 in [-1, 1]:
					var d1 := -1 if s1 < 0 else 0
					var d2 := -1 if s2 < 0 else 0
					var step1 := _axis_i(a1, 1)
					var step2 := _axis_i(a2, 1)
					var base := vi + _axis_i(a1, d1) + _axis_i(a2, d2)
					# 仅当 4 个环绕体素中恰好 1 个属于区域时，这条棱才是两个外表面的交线（最外层角棱）。
					var inside_count := 0
					if region_voxels.has(base):
						inside_count += 1
					if region_voxels.has(base + step1):
						inside_count += 1
					if region_voxels.has(base + step2):
						inside_count += 1
					if region_voxels.has(base + step1 + step2):
						inside_count += 1
					if inside_count != 1:
						continue
					# axis 为棱延伸方向；s1 对应 (axis+1)%3 轴、s2 对应 (axis+2)%3 轴，
					# 两条非棱轴都固定到体素外表面 ±h，棱轴保持在体素中心。
					var edge_pos := center
					if axis == 0:
						edge_pos.y += s1 * h
						edge_pos.z += s2 * h
					elif axis == 1:
						edge_pos.z += s1 * h
						edge_pos.x += s2 * h
					else:
						edge_pos.x += s1 * h
						edge_pos.y += s2 * h
					var key := "%s|%d" % [str(edge_pos), axis]
					if seen.has(key):
						continue
					seen[key] = true
					var size := Vector3(t, t, t)
					size[axis] = U + t
					(transforms[axis] as Array).append(Transform3D(Basis().scaled(size), edge_pos))
	return transforms


static func build_exterior_outlines(region_voxels: Dictionary,
		draw_voxels: Dictionary, color: Color, thickness: float) -> Node3D:
	## 只绘制整个区域最外层的可视棱：被区域体素包围的内部棱不画，
	## 且只保留至少属于一个 draw_voxels 体素的外露棱；深度遮挡让背面边自动隐藏。
	var root := Node3D.new()
	root.name = "VoxelOutlines"
	if draw_voxels.is_empty() or region_voxels.is_empty():
		return root
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	mat.render_priority = 1
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var transforms: Array = exterior_edge_transforms(region_voxels, draw_voxels, thickness)
	for axis in 3:
		var list: Array = transforms[axis]
		if list.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = bar
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(inst)
	return root


static func normalize_region(a: Vector3i, b: Vector3i) -> Dictionary:
	## 以两个方块为对角线的轴对齐整格区域（含两端点）。
	return {
		"min": Vector3i(mini(a.x, b.x), mini(a.y, b.y), mini(a.z, b.z)),
		"max": Vector3i(maxi(a.x, b.x), maxi(a.y, b.y), maxi(a.z, b.z))
	}


static func region_centers(region: Dictionary) -> Array[Vector3]:
	var mn: Vector3i = region["min"]
	var mx: Vector3i = region["max"]
	var out: Array[Vector3] = []
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				out.append((Vector3(x, y, z) + Vector3.ONE * 0.5) * U)
	return out


static func region_size(region: Dictionary) -> Vector3i:
	var mn: Vector3i = region["min"]
	var mx: Vector3i = region["max"]
	return Vector3i(mx.x - mn.x + 1, mx.y - mn.y + 1, mx.z - mn.z + 1)


static func extend_region(region: Dictionary, axis: int, positive: bool) -> Dictionary:
	## 沿指定轴按 1 格为单位延长，positive=false 即反向延长。
	var mn: Vector3i = (region["min"] as Vector3i)
	var mx: Vector3i = (region["max"] as Vector3i)
	if positive:
		if axis == 0:
			mx.x += 1
		elif axis == 1:
			mx.y += 1
		else:
			mx.z += 1
	else:
		if axis == 0:
			mn.x -= 1
		elif axis == 1:
			mn.y -= 1
		else:
			mn.z -= 1
	return {"min": mn, "max": mx}


static func box_edge_transforms(mn: Vector3i, mx: Vector3i,
		thickness: float = PURPLE_OUTLINE_THICKNESS) -> Array:
	## 轴对齐长方体区域 [mn, mx]（含两端点）的 12 条连续外棱 Transform3D，按延伸轴分 3 组各 4 条。
	## 与原逐格短棱的几何并集完全一致（长 = 该轴格数 × U + thickness，非棱轴位于外侧 ±0.07 处），
	## 但固定只有 12 个实例且无需枚举区域内体素，O(1) 复杂度。
	var out: Array = [[], [], []]
	var lo := Vector3(mn) * U
	var hi := Vector3(mx + Vector3i.ONE) * U
	var pad := 0.07
	var t := thickness
	for axis in 3:
		var a1 := (axis + 1) % 3
		var a2 := (axis + 2) % 3
		var size := Vector3(t, t, t)
		size[axis] = (hi[axis] - lo[axis]) + t
		var scale_basis := Basis().scaled(size)
		for s1 in [-1, 1]:
			for s2 in [-1, 1]:
				var p := Vector3.ZERO
				p[axis] = 0.5 * (lo[axis] + hi[axis])
				p[a1] = (lo[a1] - pad) if s1 < 0 else (hi[a1] + pad)
				p[a2] = (lo[a2] - pad) if s2 < 0 else (hi[a2] + pad)
				(out[axis] as Array).append(Transform3D(scale_basis, p))
	return out
