extends Node3D
## 塔实体：底部与平台表面重合，C 为最小包围盒中心（默认高 1U，故 C 离地 0.5U）。
## 属性由 GameData 塔模板 + 四路线等级重算得到。

signal experience_changed(tower: Node3D)

const GameData := preload("res://scripts/game_data.gd")
const TowerGrowth := preload("res://scripts/tower_growth.gd")
const TowerPattern := preload("res://scripts/tower_pattern.gd")
const Projectile := preload("res://scripts/projectile.gd")

const EXP_PER_DAMAGE := 10.0  ## 每造成 10 伤害获得 1 经验
const STEALTH_REVEAL_RANGE_U := 5.0  ## 潜行敌人只有距塔不超过该距离（U）时才会被锁定

const TARGET_FIRST := 0        ## 沿路径最靠前（progress 最大）
const TARGET_LAST := 1         ## 沿路径最靠后（progress 最小）
const TARGET_STRONGEST := 2    ## 当前生命 + 护盾最高
const TARGET_NEAREST := 3      ## 距塔中心最近
const TARGET_FIXED_DIR := 4    ## 固定朝指定方向攻击
const TARGET_NAMES := ["第一", "最后", "最强", "最近", "固定方向"]

const MUZZLE_CENTER := 0         ## 塔几何中心 C（默认）
const MUZZLE_CELL_CENTER := 1    ## 占格每个 U 立方体体心
const MUZZLE_FACE_CENTER := 2    ## 外露单位正方形表面中心
const MUZZLE_EDGE_MID := 3       ## 外露单位正方形棱中点
const MUZZLE_CORNER := 4         ## 外露单位正方形各个角
const MUZZLE_NAMES := ["塔几何中心", "方格体心", "外层表面中心", "外层棱中点", "各个角"]

const PROJ_HOMING := 0   ## 追踪实体弹（30°/秒追踪）
const PROJ_INSTANT := 1  ## 瞬间弹道（发射即射线扫描命中）
const PROJ_PIERCING := 2 ## 穿透弹道（直线贯穿、逐次衰减）
const PROJ_BEAM := 3     ## 持续弹道（持续光束、按 tick 伤害）
const PROJ_NAMES := ["追踪实体弹", "瞬间弹道", "穿透弹道", "持续弹道"]

const FIXED_DIRS := [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1)
]
const FIXED_DIR_NAMES := ["+X", "-X", "+Y", "-Y", "+Z", "-Z"]
const FIXED_DIR_DOT_MIN := 0.5  ## 固定方向 60° 锥角内敌人可被锁定

var tower_id := "basic_white"
var hero_id := "blades"
var spec: Dictionary = {}
var display_name := "基础白塔"
var price := 100
var color_weights := {"white": 1.0}
var base_damage := 20.0
var bonus_damage := 0.0
var fire_rate := 1.0
var projectile_speed := 16.0 * GameData.U
var range := 8.0 * GameData.U
var footprint := Vector2i(1, 1)
var height := 1.0 * GameData.U
var shape_bonus: Dictionary = {}
var behaviors: Dictionary = {}
var range_shape := "sphere"
var orientation_index := 0  # 0..7：0-3 旋转，4-7 镜像
var anchor_cell := Vector2i.ZERO  # 所在平台面的锚点格（局部切向坐标）
var basis_u := Vector2i(1, 0)  # 占格第 1 轴（由当前视角决定，指向屏幕右下方）
var basis_v := Vector2i(0, 1)  # 占格第 2 轴（与 basis_u 正交，指向屏幕右下方）
var surface_normal := Vector3i(0, 1, 0)  # 平台面外法线（默认地面顶面）
var surface_origin := Vector3i(0, -1, 0)  # 平台面局部 (0,0) 对应的体素格
var route_levels := [0, 0, 0, 0]
var route_roles: Array = GameData.DEFAULT_ROUTE_ROLES.duplicate()
var total_invested := 0
var damage_dealt := 0.0
var experience := 0.0  ## 个人累计经验，包含已分配的经验，允许半点
var _reveal_range := STEALTH_REVEAL_RANGE_U * GameData.U
var target_strategy := TARGET_FIRST  ## 默认锁定沿路径最靠前的敌人
var fixed_dir_index := 4             ## 固定方向默认 +Z
var muzzle_kind := MUZZLE_CENTER     ## 默认从塔几何中心 C 发弹
var muzzle_point_index := -1         ## -1=按目标动态选最近候选点；>=0=玩家手动指定的候选索引
var projectile_type := PROJ_HOMING   ## 弹道类型（默认追踪实体弹）
var bonus_multipliers := {"damage_mul": 0.0, "fire_rate_mul": 0.0,
	"range_mul": 0.0, "speed_mul": 0.0}  ## 任务奖励加成（按进关前启用程度缩放后生效）
var price_discount := 0.0             ## 任务奖励建造降价比例
var hero_damage_mul := 0.0            ## 英雄塔专属：来自任务奖励的英雄伤害加成

var _cell_size := GameData.U
var _projectile_parent: Node
var _enemies_provider: Callable
var _los_checker: Callable
var _sound_player: Node
var _cooldown := 0.0
var _visual_root: Node3D
var _upgrade_effects: Array[Dictionary] = []
var _muzzle_cache: Array[Vector3] = []
var _muzzle_cache_kind := -1
var _muzzle_pick_mode := false
var _muzzle_glow_root: Node3D


func setup(
	p_anchor_cell: Vector2i,
	p_cell_size: float,
	p_orientation: int,
	p_tower_id: String,
	p_projectile_parent: Node,
	p_enemies_provider: Callable,
	p_los_checker: Callable,
	p_sound_player: Node = null,
	p_basis: Array = [],
	p_surface_normal: Vector3i = Vector3i(0, 1, 0),
	p_surface_origin: Vector3i = Vector3i(0, -1, 0)
) -> void:
	anchor_cell = p_anchor_cell
	surface_normal = p_surface_normal
	surface_origin = p_surface_origin
	if p_basis.size() >= 2 and _is_valid_basis(p_basis[0], p_basis[1]):
		basis_u = _to_grid_axis(p_basis[0])
		basis_v = _to_grid_axis(p_basis[1])
	else:
		basis_u = Vector2i(1, 0)
		basis_v = Vector2i(0, 1)
	_cell_size = p_cell_size
	orientation_index = p_orientation
	_projectile_parent = p_projectile_parent
	_enemies_provider = p_enemies_provider
	_los_checker = p_los_checker
	_sound_player = p_sound_player
	var towers: Dictionary = GameData.build_towers(hero_id)
	spec = towers.get(p_tower_id, towers["basic_white"])
	tower_id = spec["id"]
	display_name = spec["name"]
	price = int(spec["price"])
	# 只在初始化时采用默认弹道，重算属性或升级时保留玩家选择。
	projectile_type = clampi(int(spec.get("projectile_type", PROJ_HOMING)), 0, PROJ_BEAM)
	footprint = Vector2i(spec["footprint"][0], spec["footprint"][1])
	height = float(spec["height"]) * _cell_size
	recompute()

	var rect := get_bounding_rect()
	# 将塔的局部切向占格映射到三维平台面（地面外露外表面）。
	var tangents: Array[Vector3i] = GameData.face_tangents(surface_normal)
	var tu: Vector3i = tangents[0]
	var tv: Vector3i = tangents[1]
	var bu: Vector3i = tu * basis_u.x + tv * basis_u.y
	var bv: Vector3i = tu * basis_v.x + tv * basis_v.y
	var anchor_voxel: Vector3i = surface_origin + tu * anchor_cell.x + tv * anchor_cell.y
	var face_pos: Vector3 = GameData.face_center(anchor_voxel, surface_normal, _cell_size)
	# bu/bv 已是世界空间中的占格轴，锚点到几何中心各走半个跨度。
	var offset_world := Vector3(bu * (rect.x - 1) + bv * (rect.y - 1)) * (0.5 * _cell_size)
	global_position = face_pos + offset_world + Vector3(surface_normal) * (height * 0.5)
	var x_axis := Vector3(bu)
	var y_axis := Vector3(surface_normal)
	var z_axis := x_axis.cross(y_axis)
	var mirrored := z_axis.dot(Vector3(bv)) < 0.0
	if mirrored:
		# 镜像朝向：保持右手系（不翻转面的绕序），图案镜像由 basis 决定。
		x_axis = -x_axis
		z_axis = x_axis.cross(y_axis)
	global_basis = Basis(x_axis, y_axis, z_axis)
	_build_cubes(mirrored)


static func _to_grid_axis(raw) -> Vector2i:
	if raw is Vector2i:
		return raw
	if raw is Array and raw.size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i.ZERO


static func _is_valid_basis(u: Variant, v: Variant) -> bool:
	var bu := _to_grid_axis(u)
	var bv := _to_grid_axis(v)
	return absi(bu.x) + absi(bu.y) == 1 and absi(bv.x) + absi(bv.y) == 1 and bu.x * bv.x + bu.y * bv.y == 0


func recompute() -> void:
	## 按模板 + 四路线等级重算最终面板值。伤害加算在模板基础伤害之上，
	## 使基础白塔伤害强化 Lv1 严格为 15。
	color_weights = (spec["color_weights"] as Dictionary).duplicate(true)
	base_damage = float(spec["base_damage"])
	bonus_damage = 0.0
	fire_rate = float(spec["fire_rate"])
	projectile_speed = float(spec["projectile_speed"]) * _cell_size
	range = float(spec["range"]) * _cell_size
	shape_bonus = (spec.get("shape_bonus", {}) as Dictionary).duplicate(true)
	behaviors = (spec.get("behaviors", {}) as Dictionary).duplicate(true)
	range_shape = str(spec.get("range_shape", "sphere"))

	var routes: Array = spec["routes"]
	for r_index in routes.size():
		var level: int = route_levels[r_index]
		var levels: Array = routes[r_index]["levels"]
		for lv in range(mini(level, levels.size())):
			var effect: Dictionary = levels[lv]["effect"]
			if effect.has("damage"):
				bonus_damage += float(effect["damage"])
			if effect.has("fire_rate"):
				fire_rate += float(effect["fire_rate"])
			if effect.has("range"):
				range += float(effect["range"]) * _cell_size
			if effect.has("projectile_speed"):
				projectile_speed += float(effect["projectile_speed"]) * _cell_size
			if effect.has("color_weights"):
				color_weights = (effect["color_weights"] as Dictionary).duplicate(true)
			if effect.has("shape_bonus"):
				for key in effect["shape_bonus"].keys():
					shape_bonus[key] = float(shape_bonus.get(key, 0.0)) + float(effect["shape_bonus"][key])
			if effect.has("shape_bonus_all"):
				for key in GameData.SHAPE_INFO.keys():
					shape_bonus[key] = float(shape_bonus.get(key, 0.0)) + float(effect["shape_bonus_all"])
			if effect.has("splash"):
				var radius := float(effect["splash"]) * _cell_size
				var current := float(behaviors.get("splash", 0.0))
				# 英雄塔贯穿路线每级加算半径，赤焰塔爆燃路线给出该级半径。
				behaviors["splash"] = current + radius if tower_id == GameData.HERO_TOWER_ID else maxf(current, radius)
			if effect.has("chain"):
				behaviors["chain"] = int(behaviors.get("chain", 0)) + int(effect["chain"])
			if effect.has("pierce"):
				behaviors["pierce"] = int(behaviors.get("pierce", 0)) + int(effect["pierce"])
			if effect.has("slow"):
				var slow: Dictionary = behaviors.get("slow", {"factor": 0.0, "duration": 2.0})
				slow["factor"] = minf(0.75, float(slow.get("factor", 0.0)) + float(effect["slow"]))
				behaviors["slow"] = slow
			if effect.has("range_shape"):
				range_shape = str(effect["range_shape"])
	# 路线先加算，再结算局外加减和局内经验等级。基础白塔 1 级无加成时强化仍为 15。
	var level := get_exp_level()
	var damage_scale := (1.0 + float(bonus_multipliers["damage_mul"])) * (1.0 + 0.05 * (level - 1))
	if tower_id == GameData.HERO_TOWER_ID:
		damage_scale *= 1.0 + maxf(-0.9, hero_damage_mul)
	base_damage *= damage_scale
	bonus_damage *= damage_scale
	fire_rate *= (1.0 + float(bonus_multipliers["fire_rate_mul"])) * (1.0 + 0.02 * (level - 1))
	range *= 1.0 + float(bonus_multipliers["range_mul"])
	projectile_speed *= 1.0 + float(bonus_multipliers["speed_mul"])
	_apply_passive(level)


func _apply_passive(level: int) -> void:
	var value := TowerGrowth.passive_value(tower_id, level, hero_id)
	_reveal_range = STEALTH_REVEAL_RANGE_U * _cell_size
	match tower_id:
		"basic_white":
			_reveal_range += value * _cell_size
		"crimson":
			behaviors["splash"] = float(behaviors.get("splash", 0.0)) + value * _cell_size
		"azure":
			var slow: Dictionary = behaviors["slow"]
			slow["factor"] = minf(0.75, float(slow["factor"]) + value)
		"verdant":
			behaviors["execute"] = value
		"violet":
			behaviors["anti_air"] = value
		"amber":
			behaviors["anti_shield"] = value
		"spectrum":
			behaviors["multi_color"] = value
		"prism":
			behaviors["chain"] = 1
			behaviors["chain_scale"] = value
		GameData.HERO_TOWER_ID:
			if hero_id == "sniper":
				behaviors["long_shot"] = value
			else:
				behaviors["close_strike"] = value


func get_passive_text() -> String:
	return TowerGrowth.passive_text(tower_id, get_exp_level(), hero_id)


func set_bonus_multipliers(values: Dictionary) -> void:
	## 应用任务奖励加成并重算最终面板值。
	bonus_multipliers = {
		"damage_mul": maxf(-0.9, float(values.get("damage_mul", 0.0))),
		"fire_rate_mul": maxf(-0.9, float(values.get("fire_rate_mul", 0.0))),
		"range_mul": maxf(-0.9, float(values.get("range_mul", 0.0))),
		"speed_mul": maxf(-0.9, float(values.get("speed_mul", 0.0)))
	}
	price_discount = clampf(float(values.get("price_discount", 0.0)), 0.0, 0.4)
	recompute()


func get_build_price() -> int:
	return maxi(1, int(round(float(price) * (1.0 - price_discount))))


func get_damage() -> float:
	return base_damage + bonus_damage


func get_bounding_rect() -> Vector2i:
	if orientation_index % 4 == 1 or orientation_index % 4 == 3:
		return Vector2i(footprint.y, footprint.x)
	return footprint


func get_occupied_cells() -> Array[Vector2i]:
	var rect := get_bounding_rect()
	var cells: Array[Vector2i] = []
	for x in rect.x:
		for z in rect.y:
			cells.append(anchor_cell + basis_u * x + basis_v * z)
	return cells


func get_occupied_face_keys() -> Array[String]:
	## 占格对应的三维平台面键（用于全局占位判重，不同朝向的地面外表面互不冲突）。
	var tangents: Array[Vector3i] = GameData.face_tangents(surface_normal)
	var out: Array[String] = []
	for cell in get_occupied_cells():
		var voxel := surface_origin + tangents[0] * cell.x + tangents[1] * cell.y
		out.append(GameData.face_key(voxel, surface_normal))
	return out


func get_center() -> Vector3:
	## 最小包围盒中心，即射程球心与视线起点 C。
	return global_position


func get_max_level_for_route(route_index: int) -> int:
	## 按其他路线当前等级计算本路线动态上限（1 条 5 级、1 条 3 级、2 条 2 级）。
	if route_index < 0 or route_index >= route_levels.size():
		return 0
	var routes: Array = spec["routes"]
	var max_by_data := (routes[route_index]["levels"] as Array).size()
	return GameData.route_max_level(route_levels, route_index, max_by_data)


func can_upgrade_route(route_index: int) -> bool:
	if route_index < 0 or route_index >= route_levels.size():
		return false
	return route_levels[route_index] < get_max_level_for_route(route_index)


func upgrade_route(route_index: int) -> bool:
	if not can_upgrade_route(route_index):
		return false
	route_levels[route_index] += 1
	recompute()
	_play_upgrade_effect()
	return true


func set_route_role(route_index: int, role: String) -> bool:
	## 角色仅作存档兼容标签，不再限制路线等级。
	if route_index < 0 or route_index >= route_roles.size():
		return false
	if not GameData.ROLE_ORDER.has(role):
		return false
	if route_roles[route_index] == role:
		return true
	var present := 0
	for i in route_roles.size():
		if i != route_index and route_roles[i] == role:
			present += 1
	var capacity := int(GameData.ROLE_CAPACITY.get(role, 0))
	if present >= capacity:
		return false
	route_roles[route_index] = role
	return true


func get_refund_value() -> int:
	return int(round(float(total_invested) * 0.7))


func add_damage_dealt(amount: float) -> void:
	## 用前后累计值之差计算整点收益，碎片伤害不会损失，手动分配也不会重复计算。
	if amount <= 0.0 or not is_finite(amount) or is_queued_for_deletion():
		return
	var previous := floori(damage_dealt / EXP_PER_DAMAGE)
	damage_dealt += amount
	var earned := floori(damage_dealt / EXP_PER_DAMAGE) - previous
	if earned <= 0:
		return
	var personal := _gain_personal(earned * 0.5)
	if is_instance_valid(_projectile_parent) and _projectile_parent.has_method("_add_shared_xp"):
		_projectile_parent._add_shared_xp(earned - personal)


func _gain_personal(amount: float) -> float:
	# 一次跨多级时只重算一次。达到上限那一击的溢出部分也转入共享池。
	if amount <= 0.0 or not is_finite(amount):
		return 0.0
	if tower_id != GameData.HERO_TOWER_ID:
		amount = minf(amount, TowerGrowth.threshold(TowerGrowth.MAX_LEVEL) - experience)
	if amount <= 0.0:
		return 0.0
	var before := get_exp_level()
	experience += amount
	if get_exp_level() > before:
		recompute()
		_play_upgrade_effect()
	experience_changed.emit(self)
	return amount


func allocate_experience(available: float) -> float:
	## 每次至多补到下一级，返回应从共享池扣除的实际消耗。
	return _gain_personal(minf(available, get_xp_needed()))


func sync_experience(saved: float = -1.0) -> void:
	## 旧进度只有累计伤害，保留对应的个人经验。恢复时不再触发共享奖励。
	if saved < 0.0 or not is_finite(saved):
		saved = floor(maxf(0.0, damage_dealt) / EXP_PER_DAMAGE)
	experience = saved if tower_id == GameData.HERO_TOWER_ID else minf(saved, TowerGrowth.threshold(TowerGrowth.MAX_LEVEL))
	recompute()


func get_exp_level() -> int:
	return TowerGrowth.level_from_xp(experience)


func get_xp_needed() -> float:
	var level := get_exp_level()
	if level >= TowerGrowth.MAX_LEVEL and tower_id != GameData.HERO_TOWER_ID:
		return 0.0
	return TowerGrowth.threshold(level + 1) - experience


func get_exp_progress() -> float:
	return 1.0 - get_xp_needed() / (TowerGrowth.FIRST_COST * get_exp_level())


func _play_upgrade_effect() -> void:
	## 升级时在塔顶产生一圈短暂金色火花特效，关卡内没有常驻经验条。
	var root := Node3D.new()
	root.name = "UpgradeEffect"
	root.position = Vector3(0.0, height + 2.0, 0.0)
	add_child(root)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.84, 0.30, 1.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.84, 0.30)
	mat.emission_energy = 0.9
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	var spark_mesh := BoxMesh.new()
	spark_mesh.size = Vector3(2.0, 2.0, 2.0)
	var sparks: Array[Dictionary] = []
	var count := 8
	for i in count:
		var angle := TAU * float(i) / float(count)
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var spark := MeshInstance3D.new()
		spark.mesh = spark_mesh
		spark.material_override = mat
		spark.position = dir * 4.0
		root.add_child(spark)
		sparks.append({"mesh": spark, "dir": dir})
	_upgrade_effects.append({"root": root, "mat": mat, "sparks": sparks, "t": 0.0})


func _update_upgrade_effects(delta: float) -> void:
	for i in range(_upgrade_effects.size() - 1, -1, -1):
		var fx: Dictionary = _upgrade_effects[i]
		var elapsed: float = float(fx["t"]) + delta
		fx["t"] = elapsed
		var u: float = clampf(elapsed / 0.55, 0.0, 1.0)
		var mat: StandardMaterial3D = fx["mat"]
		mat.albedo_color.a = 1.0 - u
		mat.emission_energy = 0.9 * (1.0 - u)
		for sp in fx["sparks"]:
			var spark: MeshInstance3D = sp["mesh"]
			var dir: Vector3 = sp["dir"]
			spark.position = dir * (4.0 + 10.0 * u) + Vector3(0.0, 8.0 * u, 0.0)
			spark.scale = Vector3.ONE * maxf(0.05, 1.0 - u)
		if u >= 1.0:
			var root: Node3D = fx["root"]
			_upgrade_effects.remove_at(i)
			root.queue_free()


func _process(delta: float) -> void:
	_update_upgrade_effects(delta)
	_cooldown -= delta
	if _cooldown > 0.0:
		return
	var target := _find_target()
	if target == null:
		return
	_fire(target)
	_cooldown = 1.0 / maxf(0.05, fire_rate)


func set_target_strategy(value: int) -> void:
	target_strategy = clampi(value, 0, TARGET_NAMES.size() - 1)


func set_fixed_dir_index(value: int) -> void:
	fixed_dir_index = clampi(value, 0, FIXED_DIRS.size() - 1)


func set_muzzle_kind(value: int) -> void:
	var k := clampi(value, 0, MUZZLE_NAMES.size() - 1)
	if k != muzzle_kind:
		muzzle_kind = k
		muzzle_point_index = -1
	cancel_muzzle_pick()


func get_target_strategy_name() -> String:
	return TARGET_NAMES[clampi(target_strategy, 0, TARGET_NAMES.size() - 1)]


func get_muzzle_name() -> String:
	return MUZZLE_NAMES[clampi(muzzle_kind, 0, MUZZLE_NAMES.size() - 1)]


func set_projectile_type(value: int) -> void:
	projectile_type = clampi(value, 0, PROJ_NAMES.size() - 1)


func get_projectile_name() -> String:
	return PROJ_NAMES[clampi(projectile_type, 0, PROJ_NAMES.size() - 1)]


func get_fixed_dir_name() -> String:
	return FIXED_DIR_NAMES[clampi(fixed_dir_index, 0, FIXED_DIR_NAMES.size() - 1)]


func _target_score(enemy: Node3D, origin: Vector3, distance: float, fixed_dir: Vector3) -> float:
	match target_strategy:
		TARGET_LAST:
			return -float(enemy.get_progress())
		TARGET_STRONGEST:
			return float(enemy.health) + float(enemy.shield)
		TARGET_NEAREST:
			return -distance
		TARGET_FIXED_DIR:
			var to_enemy: Vector3 = enemy.get_center() - origin
			if to_enemy.length_squared() < 0.0001:
				return -INF
			if to_enemy.normalized().dot(fixed_dir) < FIXED_DIR_DOT_MIN:
				return -INF
	return float(enemy.get_progress())


func _find_target() -> Node3D:
	var best: Node3D = null
	var best_score := -INF
	var origin := get_center()
	var fixed_dir := Vector3(FIXED_DIRS[clampi(fixed_dir_index, 0, FIXED_DIRS.size() - 1)])
	for enemy in _enemies_provider.call():
		if not is_instance_valid(enemy):
			continue
		var target_center: Vector3 = enemy.get_center()
		var distance := _distance_to(origin, target_center)
		if distance > range:
			continue
		if enemy.has_trait("stealth") and distance > _reveal_range:
			continue
		var score := _target_score(enemy, origin, distance, fixed_dir)
		# 只有能胜过当前可见目标的候选才需要检测遮挡，同分保留先遇到的敌人。
		if score <= best_score:
			continue
		var flying: bool = enemy.has_trait("flying")
		if not (flying and range_shape == "cylinder") and not _los_checker.call(origin, target_center, flying):
			continue
		best_score = score
		best = enemy
	return best


func _distance_to(from: Vector3, to: Vector3) -> float:
	if range_shape == "cylinder":
		return Vector2(from.x - to.x, from.z - to.z).length()
	return from.distance_to(to)


static func _vec_key(v: Vector3) -> String:
	return "%d,%d,%d" % [roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0)]


static func _add_unique_point(out: Array[Vector3], seen: Dictionary, p: Vector3) -> void:
	var key := _vec_key(p)
	if not seen.has(key):
		seen[key] = true
		out.append(p)


func get_muzzle_candidates(kind: int = -1) -> Array[Vector3]:
	## 返回相对塔几何中心 C 的候选发弹点（世界轴偏移）。
	## 先由 _build_cubes 得到的 U 立方体体心集合推断外露的单位正方形面，
	## 再按表面中心 / 棱中点 / 各个角三类提取并去重。
	var k := muzzle_kind if kind < 0 else kind
	if k == MUZZLE_CENTER or _visual_root == null:
		return []
	if k == _muzzle_cache_kind:
		return _muzzle_cache
	var centers: Array[Vector3] = []
	var center_keys: Dictionary = {}
	for child in _visual_root.get_children():
		if child is Node3D:
			var p: Vector3 = global_basis * (child as Node3D).position
			centers.append(p)
			center_keys[_vec_key(p)] = true
	var out: Array[Vector3] = []
	var seen: Dictionary = {}
	if k == MUZZLE_CELL_CENTER:
		for c in centers:
			_add_unique_point(out, seen, c)
	else:
		var half := _cell_size * 0.5
		var normals: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
		var tangents := {
			Vector3.RIGHT: [Vector3.UP, Vector3.BACK],
			Vector3.LEFT: [Vector3.UP, Vector3.BACK],
			Vector3.UP: [Vector3.RIGHT, Vector3.BACK],
			Vector3.DOWN: [Vector3.RIGHT, Vector3.BACK],
			Vector3.BACK: [Vector3.RIGHT, Vector3.UP],
			Vector3.FORWARD: [Vector3.RIGHT, Vector3.UP]
		}
		for c in centers:
			for n in normals:
				if center_keys.has(_vec_key(c + n * _cell_size)):
					continue  # 相邻有立方体，不是外层表面
				var fc: Vector3 = c + n * half
				if k == MUZZLE_FACE_CENTER:
					_add_unique_point(out, seen, fc)
					continue
				var ts: Array = tangents[n]
				var t1: Vector3 = ts[0]
				var t2: Vector3 = ts[1]
				if k == MUZZLE_EDGE_MID:
					_add_unique_point(out, seen, fc + t1 * half)
					_add_unique_point(out, seen, fc - t1 * half)
					_add_unique_point(out, seen, fc + t2 * half)
					_add_unique_point(out, seen, fc - t2 * half)
				elif k == MUZZLE_CORNER:
					for s1 in [-1.0, 1.0]:
						for s2 in [-1.0, 1.0]:
							_add_unique_point(out, seen, fc + t1 * (half * s1) + t2 * (half * s2))
	_muzzle_cache = out
	_muzzle_cache_kind = k
	return out


func get_muzzle_candidates_world(kind: int = -1) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for p in get_muzzle_candidates(kind):
		out.append(global_position + p)
	return out


func get_muzzle_position(target_center: Vector3) -> Vector3:
	## 已手动指定候选点时固定使用；否则取离目标最近的候选点；塔中心类型直接返回 C。
	if muzzle_kind == MUZZLE_CENTER:
		return get_center()
	var candidates := get_muzzle_candidates(muzzle_kind)
	if candidates.is_empty():
		return get_center()
	if muzzle_point_index >= 0 and muzzle_point_index < candidates.size():
		return global_position + candidates[muzzle_point_index]
	var best := global_position + candidates[0]
	var best_dist := best.distance_to(target_center)
	for i in range(1, candidates.size()):
		var p := global_position + candidates[i]
		var d := p.distance_to(target_center)
		if d < best_dist:
			best_dist = d
			best = p
	return best


func is_muzzle_pick_active() -> bool:
	return _muzzle_pick_mode


func begin_muzzle_pick() -> bool:
	## 进入手动选点状态：塔上所有该类型候选点发光，等待玩家单击其中之一。
	if muzzle_kind == MUZZLE_CENTER or get_muzzle_candidates(muzzle_kind).is_empty():
		return false
	_build_muzzle_glow()
	return true


func cancel_muzzle_pick() -> void:
	_muzzle_pick_mode = false
	if _muzzle_glow_root != null:
		_muzzle_glow_root.queue_free()
		_muzzle_glow_root = null


func set_muzzle_point_index(idx: int) -> void:
	var count := get_muzzle_candidates(muzzle_kind).size()
	muzzle_point_index = idx if idx >= 0 and idx < count else -1
	cancel_muzzle_pick()


func pick_muzzle_point(ray_origin: Vector3, ray_dir: Vector3) -> bool:
	## 从鼠标射线中挑出最近的发光发弹点（容差 3.2 世界单位）。
	if not _muzzle_pick_mode:
		return false
	var candidates := get_muzzle_candidates_world(muzzle_kind)
	var best := -1
	var best_dist := 3.2
	for i in candidates.size():
		var to_pt: Vector3 = candidates[i] - ray_origin
		var t := to_pt.dot(ray_dir)
		if t <= 0.0:
			continue
		var perpendicular := (to_pt - ray_dir * t).length()
		if perpendicular < best_dist:
			best_dist = perpendicular
			best = i
	if best < 0:
		return false
	muzzle_point_index = best
	cancel_muzzle_pick()
	return true


func _build_muzzle_glow() -> void:
	cancel_muzzle_pick()
	_muzzle_pick_mode = true
	_muzzle_glow_root = Node3D.new()
	_muzzle_glow_root.name = "MuzzleGlow"
	add_child(_muzzle_glow_root)
	var sphere := SphereMesh.new()
	sphere.radius = 1.8
	sphere.height = 3.6
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 1.0, 0.92, 0.85)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(0.25, 1.0, 0.92)
	mat.emission_energy = 1.4
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 2
	var mat_selected := StandardMaterial3D.new()
	mat_selected.albedo_color = Color(1.0, 0.85, 0.25, 0.95)
	mat_selected.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_selected.emission_enabled = true
	mat_selected.emission = Color(1.0, 0.85, 0.25)
	mat_selected.emission_energy = 1.6
	mat_selected.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_selected.render_priority = 3
	var points := get_muzzle_candidates_world(muzzle_kind)
	for i in points.size():
		var inst := MeshInstance3D.new()
		inst.name = "MuzzlePoint%d" % i
		inst.mesh = sphere
		inst.material_override = mat_selected if i == muzzle_point_index else mat
		inst.position = to_local(points[i])
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_muzzle_glow_root.add_child(inst)


func _fire(target: Node3D) -> void:
	var projectile := Projectile.new()
	projectile.projectile_type = projectile_type
	projectile.speed = projectile_speed
	projectile.damage = get_damage()
	projectile.tower_colors = color_weights
	projectile.shape_bonus = shape_bonus
	projectile.behaviors = behaviors.duplicate(true)
	projectile.cell_size = _cell_size
	projectile.visual_color = GameData.mix_color(color_weights)
	projectile.sound_player = _sound_player
	projectile.source_tower = self
	if _projectile_parent != null and _projectile_parent.has_method("_on_damage_dealt"):
		projectile.damage_reporter = Callable(_projectile_parent, "_on_damage_dealt")
	projectile.max_range = range + 2.0 * _cell_size
	projectile.beam_duration = minf(2.0, 1.0 / maxf(0.05, fire_rate))
	_projectile_parent.add_child(projectile)
	projectile.launch(get_muzzle_position(target.get_center()), target, _enemies_provider)
	if _sound_player != null and _sound_player.has_method("play"):
		_sound_player.play("shoot")


func _build_cubes(mirrored: bool) -> void:
	## 塔为多个紧密连接的正方体；每个正方体六个面都使用塔的图案，
	## 图案颜色与正方形轮廓颜色使用按初始颜色权重占比混合出的塔颜色。
	_visual_root = Node3D.new()
	_visual_root.name = "TowerCubes"
	add_child(_visual_root)

	var rect := get_bounding_rect()
	var cube_mesh := TowerPattern.create_face_box_mesh(_cell_size)
	var face_tex := TowerPattern.get_face_texture(spec)
	var material := StandardMaterial3D.new()
	material.albedo_texture = face_tex
	material.albedo_color = Color.WHITE
	# 关卡光照已调暗，塔面需与地面/平台一样自发光，图案与轮廓才能清晰显现。
	material.emission_enabled = true
	material.emission_texture = face_tex
	if tower_id == GameData.HERO_TOWER_ID:
		# 共用英雄徽记，冷蓝标示狙击、暖橙标示双刀。
		material.emission = Color(0.35, 0.8, 1.0) if hero_id == "sniper" else Color(1.0, 0.48, 0.2)
	material.emission_energy = 0.85
	material.roughness = 0.85

	var height_cells := int(spec["height"])
	for x in rect.x:
		for z in rect.y:
			for y in height_cells:
				var instance := MeshInstance3D.new()
				instance.mesh = cube_mesh
				instance.material_override = material
				var du := float(x) + 0.5 - float(rect.x) * 0.5
				var dv := float(z) + 0.5 - float(rect.y) * 0.5
				# 父节点已贴合平台。只补偿为保持右手系而翻转的 X 轴，保留占格顺序。
				instance.position = Vector3(-du if mirrored else du,
					float(y) + 0.5 - float(height_cells) * 0.5, dv) * _cell_size
				_visual_root.add_child(instance)
