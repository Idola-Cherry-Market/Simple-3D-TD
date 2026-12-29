extends RefCounted
## 体素级地面编辑：盒体数组 ↔ 体素集合互转，以及单格放置/破坏。
## cfg["ground"] 仍保持 LevelData 所需的盒体数组格式，但可按《我的世界》方式逐格增删。

const LevelData := preload("res://scripts/level_data.gd")


static func voxels_from_boxes(boxes: Array) -> Dictionary:
	## 展开全部地面盒为去重体素集合（不按距路径裁剪，保留编辑器完整搭建内容）。
	var voxels: Dictionary = {}
	for b in boxes:
		if not (b is Dictionary):
			continue
		var bx := int(b.get("x", 0)); var by := int(b.get("y", -1)); var bz := int(b.get("z", 0))
		var w := maxi(1, int(b.get("w", 1)))
		var h := maxi(1, int(b.get("h", 1)))
		var d := maxi(1, int(b.get("d", 1)))
		for x in range(bx, bx + w):
			for y in range(by, by + h):
				for z in range(bz, bz + d):
					voxels[Vector3i(x, y, z)] = true
	return voxels


static func boxes_from_voxels(voxels: Dictionary) -> Array[Dictionary]:
	## 逐层贪心合并矩形，再把相邻层相同矩形纵向合并，压缩回盒体数组。
	var by_y: Dictionary = {}
	for v in voxels.keys():
		var vi: Vector3i = v
		if not by_y.has(vi.y):
			by_y[vi.y] = {}
		by_y[vi.y][Vector2i(vi.x, vi.z)] = true
	var by_footprint: Dictionary = {}
	for y in by_y.keys():
		var layer: Dictionary = by_y[y]
		var used: Dictionary = {}
		var cells: Array = layer.keys()
		cells.sort_custom(func(a, b): return (a.x < b.x) if a.x != b.x else (a.y < b.y))
		for cell in cells:
			if used.has(cell):
				continue
			var w := 1
			while layer.has(cell + Vector2i(w, 0)) and not used.has(cell + Vector2i(w, 0)):
				w += 1
			var d := 1
			while true:
				var expand := true
				for dx in range(w):
					var c: Vector2i = cell + Vector2i(dx, d)
					if not layer.has(c) or used.has(c):
						expand = false
						break
				if not expand:
					break
				d += 1
			for dx in range(w):
				for dz in range(d):
					used[cell + Vector2i(dx, dz)] = true
			var key := "%d|%d|%d|%d" % [cell.x, cell.y, w, d]
			if not by_footprint.has(key):
				by_footprint[key] = {"x": cell.x, "z": cell.y, "w": w, "d": d, "ys": []}
			by_footprint[key]["ys"].append(int(y))
	var out: Array[Dictionary] = []
	var keys: Array = by_footprint.keys()
	keys.sort()
	for key in keys:
		var item: Dictionary = by_footprint[key]
		var ys: Array = item["ys"]
		ys.sort()
		var start := int(ys[0])
		var prev := start
		for i in range(1, ys.size()):
			if int(ys[i]) == prev + 1:
				prev = int(ys[i])
				continue
			out.append({
				"x": int(item["x"]), "y": start, "z": int(item["z"]),
				"w": int(item["w"]), "h": prev - start + 1, "d": int(item["d"])
			})
			start = int(ys[i])
			prev = start
		out.append({
			"x": int(item["x"]), "y": start, "z": int(item["z"]),
			"w": int(item["w"]), "h": prev - start + 1, "d": int(item["d"])
		})
	return out


static func set_voxel(cfg: Dictionary, voxel: Vector3i, present: bool) -> bool:
	## 放置或破坏一个地面体素；返回是否发生了变化。至少保留一个体素避免关卡无地面。
	var voxels := voxels_from_boxes(cfg.get("ground", []))
	if present:
		if voxels.has(voxel):
			return false
		voxels[voxel] = true
	else:
		if not voxels.has(voxel) or voxels.size() <= 1:
			return false
		voxels.erase(voxel)
	cfg["ground"] = boxes_from_voxels(voxels)
	return true


static func voxel_count(cfg: Dictionary) -> int:
	return voxels_from_boxes(cfg.get("ground", [])).size()
