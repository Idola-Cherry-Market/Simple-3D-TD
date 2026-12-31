extends RefCounted
## 全局静态数据表：颜色、形状、特性、塔种（含四路线升级）、敌人种。
## 已确认规则以设计文档 v0.7 为准；本文件填充其「待确认/待定」部分的自定方案。

const U := 15.0  ## 最小单位 15×15×15；路径每格最小 3U = 45×45
const TOWER_SIZE_SCALE := 0.25  ## 所有塔的占格边长与高度统一缩小到原来的 25%（最小 1 格）
const OUTLINE_THICKNESS := 0.5  ## 3D 轮廓线统一粗细（与塔预览轮廓一致）
const GROUND_COLOR := Color(0.20, 0.24, 0.30)  ## 所有地面块统一颜色（不再区分地面/墙/台阶）

const COLOR_INFO := {
	"red": {"name": "红", "rgb": Color(0.94, 0.30, 0.30)},
	"yellow": {"name": "黄", "rgb": Color(0.98, 0.82, 0.24)},
	"green": {"name": "绿", "rgb": Color(0.34, 0.84, 0.42)},
	"blue": {"name": "蓝", "rgb": Color(0.30, 0.60, 0.98)},
	"purple": {"name": "紫", "rgb": Color(0.72, 0.42, 0.94)},
	"white": {"name": "白", "rgb": Color(0.96, 0.97, 1.0)}
}

const SHAPE_INFO := {
	"circle": {"name": "圆形", "symbol": "●"},
	"triangle": {"name": "三角", "symbol": "▲"},
	"square": {"name": "方形", "symbol": "■"},
	"diamond": {"name": "菱形", "symbol": "◆"},
	"star": {"name": "星形", "symbol": "★"}
}

const TRAIT_INFO := {
	"flying": {"name": "飞行", "desc": "沿抬升高度移动，视线不受地面遮挡"},
	"shield": {"name": "护盾", "desc": "拥有独立护盾值，伤害先扣护盾（同样结算颜色系数）"},
	"split": {"name": "分裂", "desc": "死亡时在原地分裂出 2 个小敌人继续前进"},
	"heal": {"name": "治疗", "desc": "周期性回复周围 6U 内友军生命"},
	"stealth": {"name": "潜行", "desc": "默认仅在 5U 内被锁定，基础白塔可扩大侦测范围"},
	"frenzy": {"name": "狂暴", "desc": "生命低于 50% 时移动速度提升至 1.8 倍"}
}

const ROUTE_MAX_LEVEL := 5  ## 单条路线最高 5 级；总体形成 1 条 5 级、1 条 3 级、2 条 2 级
const ROLE_CAPACITY := {"main": 1, "sub": 1, "side": 2}
const ROLE_ORDER := ["main", "sub", "side"]
const DEFAULT_ROUTE_ROLES := ["main", "sub", "side", "side"]
const TOWER_ORDER := ["basic_white", "crimson", "azure", "verdant", "violet", "amber", "spectrum", "prism"]
const HERO_TOWER_ID := "hero_tower"  ## 英雄专属塔：不在商店列表，消耗部署次数和金钱
const ENEMY_ORDER := ["basic_white", "red_triangle", "blue_shield", "green_runner", "yellow_flyer",
	"purple_splitter", "purple_mini", "healer_duo", "white_stealth", "boss_prism"]
## 由数值字段推导的特性；其余特性（flying/stealth/frenzy）仅由显式 traits 开关控制。
const DERIVED_TRAITS := ["shield", "split", "heal"]
## 四条升级路线各自的 5 级名称（Infinitode 2 式每级独立命名）。
const ROUTE_LEVEL_NAMES := [
	["锋锐", "破甲", "重击", "穿心", "湮灭"],
	["疾发", "连射", "迅捷", "狂澜", "极速"],
	["远眺", "延展", "广域", "覆盖", "天穹"],
	["疾风", "追影", "瞬达", "流光", "光速"]
]


static func route_level_name(route_index: int, level: int) -> String:
	if route_index < 0 or route_index >= ROUTE_LEVEL_NAMES.size():
		return ""
	var names: Array = ROUTE_LEVEL_NAMES[route_index]
	if level < 0 or level >= names.size():
		return "已满级"
	return str(names[level])


static func face_tangents(normal: Vector3i) -> Array[Vector3i]:
	## 给定平台面法线，返回两条正交切向轴 (tu, tv)，满足 tu × normal = tv（右手系）。
	match normal:
		Vector3i(0, 1, 0):
			return [Vector3i(1, 0, 0), Vector3i(0, 0, 1)]
		Vector3i(0, -1, 0):
			return [Vector3i(1, 0, 0), Vector3i(0, 0, -1)]
		Vector3i(0, 0, 1):
			return [Vector3i(1, 0, 0), Vector3i(0, -1, 0)]
		Vector3i(0, 0, -1):
			return [Vector3i(1, 0, 0), Vector3i(0, 1, 0)]
		Vector3i(1, 0, 0):
			return [Vector3i(0, 1, 0), Vector3i(0, 0, -1)]
		Vector3i(-1, 0, 0):
			return [Vector3i(0, 1, 0), Vector3i(0, 0, 1)]
	return [Vector3i(1, 0, 0), Vector3i(0, 0, 1)]


static func face_key(voxel: Vector3i, normal: Vector3i) -> String:
	return "%d,%d,%d|%d,%d,%d" % [voxel.x, voxel.y, voxel.z, normal.x, normal.y, normal.z]


static func face_origin(voxel: Vector3i, normal: Vector3i) -> Vector3i:
	## 平台面局部坐标原点：与体素同法线轴坐标、其余两轴为 0，保证 origin + 切向局部格 == voxel。
	var origin := Vector3i.ZERO
	if normal.x != 0:
		origin.x = voxel.x
	elif normal.y != 0:
		origin.y = voxel.y
	else:
		origin.z = voxel.z
	return origin


static func face_center(voxel: Vector3i, normal: Vector3i, cell_size: float = U) -> Vector3:
	## 体素相邻外表面的中心点世界坐标。
	return (Vector3(voxel) + Vector3(normal) * 0.5 + Vector3.ONE * 0.5) * cell_size


static func surface_transform(origin_voxel: Vector3i, normal: Vector3i, cell_size: float = U) -> Transform3D:
	## 局部坐标 (x 沿 tu, y 沿 normal, z 沿 tv) → 世界坐标；局部 (0,0,0) 为 origin_voxel 外表面切向最小角。
	var tangents := face_tangents(normal)
	var bx := Vector3(tangents[0])
	var bz := Vector3(tangents[1])
	var origin := face_center(origin_voxel, normal, cell_size) - bx * cell_size * 0.5 - bz * cell_size * 0.5
	return Transform3D(Basis(bx, Vector3(normal), bz), origin)


static func color_text(weights: Dictionary) -> String:
	var parts: Array[String] = []
	for key in COLOR_INFO.keys():
		var w := float(weights.get(key, 0.0))
		if w > 0.001:
			parts.append("%s%d%%" % [COLOR_INFO[key]["name"], roundi(w * 100.0)])
	if parts.is_empty():
		return "无颜色"
	return " / ".join(parts)


static func color_entries(weights: Dictionary) -> Array:
	## 按占比降序返回所有非空颜色元素：{"key", "name", "rgb", "weight", "percent"}。
	var keys := COLOR_INFO.keys()
	var entries: Array = []
	for key in keys:
		var w := float(weights.get(key, 0.0))
		if w > 0.001:
			entries.append({
				"key": key, "name": COLOR_INFO[key]["name"], "rgb": COLOR_INFO[key]["rgb"],
				"weight": w, "percent": roundi(w * 100.0)
			})
	entries.sort_custom(func(a, b):
		if absf(float(a["weight"]) - float(b["weight"])) > 0.0001:
			return float(a["weight"]) > float(b["weight"])
		return keys.find(a["key"]) < keys.find(b["key"]))
	return entries


static func element_combo_name(weights: Dictionary) -> String:
	## 塔名称用颜色元素组合命名（按占比从高到低，如「红蓝绿塔」「白塔」）。
	var entries := color_entries(weights)
	if entries.is_empty():
		return "无色塔"
	var names := ""
	for entry in entries:
		names += str(entry["name"])
	return "%s塔" % names


static func tower_name_rich_text(spec: Dictionary) -> String:
	## 塔名称使用模板正式名，整体颜色与塔图案相同（初始颜色权重的混合纯色）。
	var hex: String = mix_color(spec["color_weights"]).to_html(false)
	return "[color=#%s]%s[/color]" % [hex, str(spec["name"])]


static func color_rich_text(weights: Dictionary) -> String:
	## 按 COLOR_INFO 固定顺序（红黄绿蓝紫白）显示游戏内所有颜色及其占比（含 0%），
	## 每个颜色名与占比使用对应颜色的纯色（BBCode）。每行 2 个颜色、共 3 行，
	## 与上方 1 行塔名称合计恰好 4 行。
	## 每个占比固定预留「颜色100%」宽度：不足 3 位的数字用透明 0 左补，
	## 使切换选中塔时颜色字与 % 符号的水平位置保持不变。
	var lines: Array[String] = []
	var parts: Array[String] = []
	var index := 0
	for key in COLOR_INFO.keys():
		var info: Dictionary = COLOR_INFO[key]
		var hex: String = (info["rgb"] as Color).to_html(false)
		var percent := clampi(roundi(maxf(0.0, float(weights.get(key, 0.0))) * 100.0), 0, 100)
		var digits := str(percent)
		var pad := "0".repeat(maxi(0, 3 - digits.length()))
		parts.append("[color=#%s]%s[/color]%s[color=#%s]%s%%[/color]" % [
			hex, str(info["name"]),
			"[color=#00000000]%s[/color]" % pad if not pad.is_empty() else "",
			hex, digits
		])
		index += 1
		if index % 2 == 0:
			lines.append("  ".join(parts))
			parts.clear()
	if not parts.is_empty():
		lines.append("  ".join(parts))
	return "\n".join(lines)


static func mix_color(weights: Dictionary) -> Color:
	## 按颜色权重占比混合塔颜色：线性空间加权平均后转回 sRGB；单色时直接返回原色。
	var entries: Array = []
	for key in COLOR_INFO.keys():
		var weight := maxf(0.0, float(weights.get(key, 0.0)))
		if weight > 0.0:
			entries.append([key, weight])
	if entries.is_empty():
		return Color.WHITE
	if entries.size() == 1:
		return COLOR_INFO[entries[0][0]]["rgb"]
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var total := 0.0
	for entry in entries:
		var lin: Color = (COLOR_INFO[entry[0]]["rgb"] as Color).srgb_to_linear()
		var weight := float(entry[1])
		r += lin.r * weight
		g += lin.g * weight
		b += lin.b * weight
		total += weight
	var mixed: Color = Color(r / total, g / total, b / total, 1.0).linear_to_srgb()
	mixed.a = 1.0
	return mixed


static func upgrade_cost(price: int, level: int) -> int:
	## level 为即将购买的等级（1..5）。
	return maxi(10, roundi(float(price) * (0.30 + 0.15 * float(level - 1))))


static func route_max_level(levels: Array, route_index: int, max_data_level: int = ROUTE_MAX_LEVEL) -> int:
	## 动态升级上限（不依赖路线角色）：
	## 任意两条路线达到 3 级时，另外两条最高升到 2 级；
	## 任意一条路线达到 4 级时，其他路线最高升到 3 级。
	## 因此四条路线最终最多为 5 / 3 / 2 / 2。
	var other_three := 0
	var other_four := 0
	for i in levels.size():
		if i == route_index:
			continue
		var lv := int(levels[i])
		if lv >= 3:
			other_three += 1
		if lv >= 4:
			other_four += 1
	var cap := ROUTE_MAX_LEVEL
	if other_three >= 2:
		cap = 2
	elif other_four >= 1:
		cap = 3
	return mini(cap, max_data_level)


static func enemy_traits(spec: Dictionary) -> Array[String]:
	## 敌人特性的唯一口径：显式特性与数值字段推导特性（shield/split/heal）合并去重。
	var result: Array[String] = []
	for raw in spec.get("traits", []):
		var trait_name := str(raw)
		if result.has(trait_name):
			continue
		if DERIVED_TRAITS.has(trait_name) and not _derived_trait_active(spec, trait_name):
			continue
		result.append(trait_name)
	for trait_name in DERIVED_TRAITS:
		if _derived_trait_active(spec, trait_name) and not result.has(trait_name):
			result.append(trait_name)
	return result


static func _derived_trait_active(spec: Dictionary, trait_name: String) -> bool:
	match trait_name:
		"shield":
			return float(spec.get("shield", 0.0)) > 0.0
		"split":
			return not str(spec.get("split_id", "")).is_empty() and int(spec.get("split_count", 0)) > 0
		"heal":
			return float(spec.get("heal_amount", 0.0)) > 0.0 and float(spec.get("heal_interval", 0.0)) > 0.0
	return false


static func _route(route_name: String, effect_desc: String, levels: Array) -> Dictionary:
	return {"name": route_name, "desc": effect_desc, "levels": levels}


static func _lv(effect: Dictionary, desc: String) -> Dictionary:
	return {"effect": effect, "desc": desc}


static func _flat_increase(key: String, steps: Array, suffix: String, digits: int = 1) -> Array:
	var out: Array = []
	var total := 0.0
	for step in steps:
		total += float(step)
		var value := str(total) if digits == 0 else ("%.1f" % total)
		out.append(_lv({key: float(step)}, "%s +%s%s" % [suffix, value if digits == 0 else str(step), ""]))
	return out


static func build_towers(hero_id: String = "blades") -> Dictionary:
	var towers := {}

	towers["basic_white"] = {
		"id": "basic_white",
		"name": "基础白塔",
		"desc": "单体弹道塔。白色无属性，不触发颜色免伤；基础伤害 10 为设计值（低于其他颜色的塔），不另做减伤。",
		"price": 100,
		"color_weights": {"white": 1.0},
		"base_damage": 10.0,  # 白色塔设计基础伤害（无额外减伤）
		"fire_rate": 1.0,
		"projectile_speed": 16.0,
		"range": 8.0,
		"footprint": [4, 4],
		"height": 2,
		"shape_bonus": {},
		"behaviors": {},
		"range_shape": "sphere",
		"routes": [
			_route("伤害强化", "每级提高单次伤害", [
				_lv({"damage": 5.0}, "伤害 +5"), _lv({"damage": 5.0}, "伤害 +5"),
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 10.0}, "伤害 +10"),
				_lv({"damage": 15.0}, "伤害 +15")
			]),
			_route("攻速强化", "每级提高攻击频率", [
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒")
			]),
			_route("射程强化", "每级扩大 3D 射程球半径", [
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U")
			]),
			_route("弹道速度强化", "每级提高追踪弹道速度", [
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒"), _lv({"projectile_speed": 4.0}, "弹速 +4U/秒"),
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒"), _lv({"projectile_speed": 4.0}, "弹速 +4U/秒"),
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒")
			])
		]
	}

	towers["crimson"] = {
		"id": "crimson", "name": "赤焰塔", "price": 160,
		"desc": "纯红高伤塔，自带溅射，升级可扩大溅射范围并提高对三角敌人的伤害。",
		"color_weights": {"red": 1.0}, "base_damage": 20.0,
		"fire_rate": 0.8, "projectile_speed": 20.0, "range": 9.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere",
		"routes": [
			_route("烈焰威力", "提高单次伤害", [
				_lv({"damage": 6.0}, "伤害 +6"), _lv({"damage": 6.0}, "伤害 +6"),
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 10.0}, "伤害 +10"),
				_lv({"damage": 15.0}, "伤害 +15")
			]),
			_route("爆燃射速", "提高攻击频率", [
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒")
			]),
			_route("爆燃溅射", "命中时对周围敌人造成 40% 溅射伤害", [
				_lv({"splash": 2.0}, "溅射半径 2.0U"), _lv({"splash": 3.0}, "溅射半径 3.0U"),
				_lv({"splash": 4.0}, "溅射半径 4.0U"), _lv({"splash": 5.0}, "溅射半径 5.0U"),
				_lv({"splash": 6.0}, "溅射半径 6.0U")
			]),
			_route("三角克星", "加算对三角形状敌人的伤害", [
				_lv({"shape_bonus": {"triangle": 0.3}}, "对三角 +30%"),
				_lv({"shape_bonus": {"triangle": 0.3}}, "对三角再 +30%"),
				_lv({"shape_bonus": {"triangle": 0.4}}, "对三角再 +40%"),
				_lv({"shape_bonus": {"triangle": 0.5}}, "对三角再 +50%"),
				_lv({"shape_bonus": {"triangle": 0.6}}, "对三角再 +60%")
			])
		]
	}

	towers["azure"] = {
		"id": "azure", "name": "苍蓝塔", "price": 160,
		"desc": "纯蓝控场塔，命中附带减速；Lv3 射程升级后射程形状变为圆柱。",
		"color_weights": {"blue": 1.0}, "base_damage": 20.0,
		"fire_rate": 0.9, "projectile_speed": 18.0, "range": 10.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {"slow": {"factor": 0.0, "duration": 2.0}},
		"range_shape": "sphere",
		"routes": [
			_route("寒冰威力", "提高单次伤害", [
				_lv({"damage": 4.0}, "伤害 +4"), _lv({"damage": 5.0}, "伤害 +5"),
				_lv({"damage": 6.0}, "伤害 +6"), _lv({"damage": 8.0}, "伤害 +8"),
				_lv({"damage": 10.0}, "伤害 +10")
			]),
			_route("凝霜射速", "提高攻击频率", [
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒")
			]),
			_route("减速强化", "加深减速幅度（最多减速 75%）", [
				_lv({"slow": 0.15}, "减速 +15%"), _lv({"slow": 0.10}, "减速 +10%"),
				_lv({"slow": 0.10}, "减速 +10%"), _lv({"slow": 0.10}, "减速 +10%"),
				_lv({"slow": 0.05}, "减速 +5%")
			]),
			_route("冰封远视", "扩大射程；Lv3 起射程变为圆柱", [
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0, "range_shape": "cylinder"}, "半径 +1U，射程变圆柱"),
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U")
			])
		]
	}

	towers["verdant"] = {
		"id": "verdant", "name": "翠绿塔", "price": 150,
		"desc": "纯绿高攻速持续光束塔，升级后弹道可连锁弹射至多个目标。",
		"color_weights": {"green": 1.0}, "base_damage": 20.0,
		"fire_rate": 1.2, "projectile_speed": 24.0, "range": 7.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere", "projectile_type": 3,
		"routes": [
			_route("荆棘威力", "提高单次伤害", [
				_lv({"damage": 4.0}, "伤害 +4"), _lv({"damage": 4.0}, "伤害 +4"),
				_lv({"damage": 6.0}, "伤害 +6"), _lv({"damage": 8.0}, "伤害 +8"),
				_lv({"damage": 10.0}, "伤害 +10")
			]),
			_route("连射攻速", "提高攻击频率", [
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒")
			]),
			_route("连锁弹射", "命中后弹射到附近其他敌人（每次 60% 伤害）", [
				_lv({"chain": 1}, "连锁 +1 次"), _lv({"chain": 1}, "连锁 +1 次"),
				_lv({"chain": 1}, "连锁 +1 次"), _lv({"chain": 1}, "连锁 +1 次"),
				_lv({"chain": 1}, "连锁 +1 次")
			]),
			_route("圆形克星", "加算对圆形形状敌人的伤害", [
				_lv({"shape_bonus": {"circle": 0.3}}, "对圆形 +30%"),
				_lv({"shape_bonus": {"circle": 0.3}}, "对圆形再 +30%"),
				_lv({"shape_bonus": {"circle": 0.4}}, "对圆形再 +40%"),
				_lv({"shape_bonus": {"circle": 0.5}}, "对圆形再 +50%"),
				_lv({"shape_bonus": {"circle": 0.5}}, "对圆形再 +50%")
			])
		]
	}

	towers["violet"] = {
		"id": "violet", "name": "紫电塔", "price": 190,
		"desc": "纯紫瞬间电弧塔，发射即扫描命中；Lv3 射程升级后变为圆柱。",
		"color_weights": {"purple": 1.0}, "base_damage": 24.0,
		"fire_rate": 0.7, "projectile_speed": 28.0, "range": 9.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere", "projectile_type": 1,
		"routes": [
			_route("电弧威力", "提高单次伤害", [
				_lv({"damage": 6.0}, "伤害 +6"), _lv({"damage": 7.0}, "伤害 +7"),
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 10.0}, "伤害 +10"),
				_lv({"damage": 12.0}, "伤害 +12")
			]),
			_route("蓄电攻速", "提高攻击频率", [
				_lv({"fire_rate": 0.1}, "攻速 +0.1/秒"), _lv({"fire_rate": 0.1}, "攻速 +0.1/秒"),
				_lv({"fire_rate": 0.1}, "攻速 +0.1/秒"), _lv({"fire_rate": 0.1}, "攻速 +0.1/秒"),
				_lv({"fire_rate": 0.1}, "攻速 +0.1/秒")
			]),
			_route("穿透强化", "弹道可额外贯穿敌人（每次 80% 伤害）", [
				_lv({"pierce": 1}, "穿透 +1"), _lv({"pierce": 1}, "穿透 +1"),
				_lv({"pierce": 1}, "穿透 +1"), _lv({"pierce": 1}, "穿透 +1"),
				_lv({"pierce": 1}, "穿透 +1")
			]),
			_route("星形克星", "扩大射程并加算对星形敌人的伤害；Lv3 起射程变圆柱", [
				_lv({"shape_bonus": {"star": 0.4}}, "对星形 +40%"),
				_lv({"range": 1.0, "shape_bonus": {"star": 0.4}}, "半径 +1U，对星形 +40%"),
				_lv({"range": 1.0, "range_shape": "cylinder", "shape_bonus": {"star": 0.4}},
					"射程变圆柱，对星形 +40%"),
				_lv({"range": 1.0, "shape_bonus": {"star": 0.4}}, "半径 +1U，对星形 +40%"),
				_lv({"range": 1.0, "shape_bonus": {"star": 0.4}}, "半径 +1U，对星形 +40%")
			])
		]
	}

	towers["amber"] = {
		"id": "amber", "name": "黄铜塔", "price": 140,
		"desc": "纯黄重炮穿透塔，直线贯穿多个敌人，擅长对付方形护盾单位。",
		"color_weights": {"yellow": 1.0}, "base_damage": 18.0,
		"fire_rate": 1.0, "projectile_speed": 16.0, "range": 8.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere", "projectile_type": 2,
		"routes": [
			_route("重弹威力", "提高单次伤害", [
				_lv({"damage": 7.0}, "伤害 +7"), _lv({"damage": 8.0}, "伤害 +8"),
				_lv({"damage": 10.0}, "伤害 +10"), _lv({"damage": 12.0}, "伤害 +12"),
				_lv({"damage": 15.0}, "伤害 +15")
			]),
			_route("装填攻速", "提高攻击频率", [
				_lv({"fire_rate": 0.12}, "攻速 +0.12/秒"), _lv({"fire_rate": 0.12}, "攻速 +0.12/秒"),
				_lv({"fire_rate": 0.12}, "攻速 +0.12/秒"), _lv({"fire_rate": 0.12}, "攻速 +0.12/秒"),
				_lv({"fire_rate": 0.12}, "攻速 +0.12/秒")
			]),
			_route("破甲重击", "加算对方形形状敌人的伤害", [
				_lv({"shape_bonus": {"square": 0.35}}, "对方形 +35%"),
				_lv({"shape_bonus": {"square": 0.35}}, "对方形再 +35%"),
				_lv({"shape_bonus": {"square": 0.40}}, "对方形再 +40%"),
				_lv({"shape_bonus": {"square": 0.40}}, "对方形再 +40%"),
				_lv({"shape_bonus": {"square": 0.50}}, "对方形再 +50%")
			]),
			_route("弹速强化", "提高弹道速度并小幅扩大射程", [
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒"),
				_lv({"projectile_speed": 4.0, "range": 1.0}, "弹速 +4U/秒，半径 +1U"),
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒"),
				_lv({"projectile_speed": 4.0, "range": 1.0}, "弹速 +4U/秒，半径 +1U"),
				_lv({"projectile_speed": 4.0}, "弹速 +4U/秒")
			])
		]
	}

	towers["spectrum"] = {
		"id": "spectrum", "name": "光谱塔", "price": 220,
		"desc": "红蓝绿三色混色塔，不含白色；可通过「色彩调谐」路线调整颜色比例。",
		"color_weights": {"red": 0.4, "blue": 0.3, "green": 0.3},
		"base_damage": 20.0, "fire_rate": 0.85, "projectile_speed": 18.0, "range": 9.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere",
		"routes": [
			_route("光谱增幅", "提高单次伤害", [
				_lv({"damage": 6.0}, "伤害 +6"), _lv({"damage": 6.0}, "伤害 +6"),
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 10.0}, "伤害 +10"),
				_lv({"damage": 12.0}, "伤害 +12")
			]),
			_route("棱镜射速", "提高攻击频率", [
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒")
			]),
			_route("射程扩展", "扩大 3D 射程", [
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U")
			]),
			_route("色彩调谐", "逐级提高红色占比，减少绿蓝占比", [
				_lv({"color_weights": {"red": 0.50, "blue": 0.30, "green": 0.20}}, "红50/蓝30/绿20"),
				_lv({"color_weights": {"red": 0.55, "blue": 0.30, "green": 0.15}}, "红55/蓝30/绿15"),
				_lv({"color_weights": {"red": 0.60, "blue": 0.25, "green": 0.15}}, "红60/蓝25/绿15"),
				_lv({"color_weights": {"red": 0.65, "blue": 0.20, "green": 0.15}}, "红65/蓝20/绿15"),
				_lv({"color_weights": {"red": 0.70, "blue": 0.20, "green": 0.10}}, "红70/蓝20/绿10")
			])
		]
	}

	towers["prism"] = {
		"id": "prism", "name": "棱镜塔", "price": 260,
		"desc": "2×2U 混色塔，白色保留无属性通用伤害，基础伤害按设计值取低；「白光净化」可逐级降低白色占比并获全形状增伤。",
		"color_weights": {"white": 0.30, "red": 0.25, "blue": 0.25, "yellow": 0.20},
		"base_damage": 17.0,  # 棱镜塔设计基础伤害（白色不额外减伤）
		"fire_rate": 1.1, "projectile_speed": 20.0, "range": 10.0,
		"footprint": [6, 6], "height": 2,
		"shape_bonus": {}, "behaviors": {}, "range_shape": "sphere",
		"routes": [
			_route("棱光增幅", "提高单次伤害", [
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 8.0}, "伤害 +8"),
				_lv({"damage": 10.0}, "伤害 +10"), _lv({"damage": 12.0}, "伤害 +12"),
				_lv({"damage": 15.0}, "伤害 +15")
			]),
			_route("多态射速", "提高攻击频率", [
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒"), _lv({"fire_rate": 0.15}, "攻速 +0.15/秒"),
				_lv({"fire_rate": 0.15}, "攻速 +0.15/秒")
			]),
			_route("广域射程", "扩大 3D 射程", [
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U")
			]),
			_route("白光净化", "降低白色占比（调整颜色分布），并获全形状增伤", [
				_lv({"color_weights": {"white": 0.20, "red": 0.30, "blue": 0.30, "yellow": 0.20},
					"shape_bonus_all": 0.10}, "白20%，全形状 +10%"),
				_lv({"color_weights": {"white": 0.10, "red": 0.35, "blue": 0.35, "yellow": 0.20},
					"shape_bonus_all": 0.10}, "白10%，全形状再 +10%"),
				_lv({"color_weights": {"white": 0.05, "red": 0.40, "blue": 0.35, "yellow": 0.20},
					"shape_bonus_all": 0.10}, "白5%，全形状再 +10%"),
				_lv({"color_weights": {"white": 0.0, "red": 0.40, "blue": 0.40, "yellow": 0.20},
					"shape_bonus_all": 0.10}, "白0%，全形状再 +10%"),
				_lv({"shape_bonus_all": 0.20}, "全形状再 +20%")
			])
		]
	}

	var sniper := hero_id == "sniper"
	towers[HERO_TOWER_ID] = {
		"id": HERO_TOWER_ID, "name": "狙击英雄塔" if sniper else "双刀英雄塔", "price": 100,
		"desc": "开局 2 次，每 2 波补充 1 次（上限 3 次），部署基础价 100 金币。双刀近距溅射，狙击远距穿透，经验等级可超过 10 级。",
		"color_weights": {"white": 0.40, "yellow": 0.40, "red": 0.20},
		"base_damage": 60.0 if sniper else 18.0, "fire_rate": 0.65 if sniper else 2.0,
		"projectile_speed": 40.0 if sniper else 26.0, "range": 15.0 if sniper else 6.0,
		"footprint": [4, 4], "height": 2,
		"shape_bonus": {}, "behaviors": {"pierce": 2} if sniper else {"splash": 1.5 * U},
		"range_shape": "sphere", "projectile_type": 2 if sniper else 1,
		"routes": [
			_route("英雄威能", "提高单次伤害", [
				_lv({"damage": 8.0}, "伤害 +8"), _lv({"damage": 8.0}, "伤害 +8"),
				_lv({"damage": 10.0}, "伤害 +10"), _lv({"damage": 12.0}, "伤害 +12"),
				_lv({"damage": 15.0}, "伤害 +15")
			]),
			_route("战意沸腾", "提高攻击频率", [
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒"), _lv({"fire_rate": 0.2}, "攻速 +0.2/秒"),
				_lv({"fire_rate": 0.2}, "攻速 +0.2/秒")
			]),
			_route("远望", "扩大 3D 射程球半径", [
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U"), _lv({"range": 1.0}, "半径 +1U"),
				_lv({"range": 1.0}, "半径 +1U")
			]),
			_route("贯穿", "增加穿透次数与爆裂范围", [
				_lv({"pierce": 1, "splash": 1.0}, "穿透 +1 · 溅射 +1U"),
				_lv({"pierce": 1, "splash": 1.0}, "穿透 +1 · 溅射 +1U"),
				_lv({"pierce": 1, "splash": 1.0}, "穿透 +1 · 溅射 +1U"),
				_lv({"pierce": 1, "splash": 1.0}, "穿透 +1 · 溅射 +1U"),
				_lv({"pierce": 1, "splash": 1.0}, "穿透 +1 · 溅射 +1U")
			])
		]
	}

	# 统一缩小所有塔的占格与高度至 TOWER_SIZE_SCALE（最小 1 格），
	# 塔实体、预览、图标、图鉴与升级面板均从 build_towers() 读取，因此自动同步。
	for spec in towers.values():
		spec["footprint"] = [
			maxi(1, roundi(float(spec["footprint"][0]) * TOWER_SIZE_SCALE)),
			maxi(1, roundi(float(spec["footprint"][1]) * TOWER_SIZE_SCALE))
		]
		spec["height"] = maxi(1, roundi(float(spec["height"]) * TOWER_SIZE_SCALE))
	return towers


static func build_enemies() -> Dictionary:
	return {
		"basic_white": {
			"id": "basic_white", "name": "白色基础敌人",
			"colors": ["white"], "shape_type": "circle", "traits": [],
			"max_health": 100.0, "speed": 1.2, "bounty": 15,
			"radius": 7.0, "desc": "无属性基础敌人，生命 100、速度 1.2U/秒，漏怪扣 1 生命。"
		},
		"red_triangle": {
			"id": "red_triangle", "name": "赤色三角兵",
			"colors": ["red"], "shape_type": "triangle", "traits": [],
			"max_health": 140.0, "speed": 1.5, "bounty": 22,
			"radius": 7.5, "desc": "红色三角敌人，对红色攻击 80% 免伤。"
		},
		"blue_shield": {
			"id": "blue_shield", "name": "苍蓝盾兵",
			"colors": ["blue"], "shape_type": "square", "traits": ["shield"],
			"max_health": 160.0, "shield": 80.0, "speed": 1.0, "bounty": 32,
			"radius": 8.0, "desc": "方形护盾单位，80 点护盾优先承伤（同样吃颜色系数）。"
		},
		"green_runner": {
			"id": "green_runner", "name": "翠绿疾行者",
			"colors": ["green"], "shape_type": "circle", "traits": ["frenzy"],
			"max_health": 90.0, "speed": 2.0, "bounty": 24,
			"radius": 6.5, "desc": "圆形高速单位，生命低于 50% 时速度提升至 1.8 倍。"
		},
		"yellow_flyer": {
			"id": "yellow_flyer", "name": "金黄飞行者",
			"colors": ["yellow"], "shape_type": "diamond", "traits": ["flying"],
			"max_health": 110.0, "speed": 1.6, "bounty": 28,
			"radius": 7.0, "desc": "菱形飞行单位，视线无视地形遮挡。"
		},
		"purple_splitter": {
			"id": "purple_splitter", "name": "紫晶分裂体",
			"colors": ["purple"], "shape_type": "star", "traits": ["split"],
			"max_health": 180.0, "speed": 1.1, "bounty": 35,
			"split_id": "purple_mini", "split_count": 2,
			"radius": 8.5, "desc": "星形单位，死亡时分裂为 2 个紫晶小体继续前进。"
		},
		"purple_mini": {
			"id": "purple_mini", "name": "紫晶小体",
			"colors": ["purple"], "shape_type": "star", "traits": [],
			"max_health": 45.0, "speed": 1.9, "bounty": 8,
			"radius": 5.0, "desc": "紫晶分裂体死亡后产生的碎片。"
		},
		"healer_duo": {
			"id": "healer_duo", "name": "红蓝治愈者",
			"colors": ["red", "blue"], "shape_type": "square", "traits": ["heal"],
			"max_health": 220.0, "speed": 0.9, "bounty": 45,
			"heal_amount": 8.0, "heal_interval": 2.0, "heal_radius": 6.0,
			"radius": 9.0, "desc": "双色方形单位，同时免疫红蓝攻击 80%，每 2 秒治疗 6U 内友军 8 点。"
		},
		"white_stealth": {
			"id": "white_stealth", "name": "白色潜行刺客",
			"colors": ["white"], "shape_type": "diamond", "traits": ["stealth"],
			"max_health": 130.0, "speed": 1.9, "bounty": 30,
			"radius": 6.5, "desc": "无属性潜行单位，默认仅在 5U 内被锁定。基础白塔可扩大侦测范围。"
		},
		"boss_prism": {
			"id": "boss_prism", "name": "三色棱晶主宰",
			"colors": ["red", "green", "blue"], "shape_type": "star",
			"traits": ["shield", "frenzy", "heal"],
			"max_health": 1200.0, "shield": 300.0, "speed": 0.7, "bounty": 200,
			"heal_amount": 15.0, "heal_interval": 3.0, "heal_radius": 6.0,
			"radius": 13.0, "desc": "红绿蓝三色首领，带护盾、狂暴与治疗；对三种颜色均 80% 免伤。"
		}
	}
