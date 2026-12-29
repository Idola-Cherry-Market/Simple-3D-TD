extends RefCounted
## 固定回合组：预定义的波次序列模板，跨关卡共享。
## 出怪口物件通过 round_group 字段引用某个回合组 ID，并可用
## round_start（起始回合，1 起）与 round_count（截取回合数，0 表示用组默认）
## 从组内截取一段作为本关波次；未引用时沿用关卡自身波次。

const PathMarkers := preload("res://scripts/path_markers.gd")

const DEFAULT_ID := "starter_3"
const CENTURY_ROUNDS := 100  ## 长回合组固定 100 回合
const CENTURY_BOSS_INTERVAL := 20  ## 每 20 回合一次三色棱晶主宰压阵
const CENTURY_ELITE_INTERVAL := 10  ## 每 10 回合一次精英增压

static var GROUPS: Dictionary = {}

const SHORT_GROUPS := {
	"starter_3": {
		"name": "初阵 · 3 回合",
		"desc": "白基础与红三角，适合入门关卡",
		"waves": [
			{"reward": 30, "groups": [
				{"enemy": "basic_white", "count": 4, "interval": 0.85, "delay": 0.0}
			]},
			{"reward": 35, "groups": [
				{"enemy": "basic_white", "count": 5, "interval": 0.75, "delay": 0.0},
				{"enemy": "red_triangle", "count": 2, "interval": 0.9, "delay": 1.5}
			]},
			{"reward": 45, "groups": [
				{"enemy": "red_triangle", "count": 5, "interval": 0.7, "delay": 0.0}
			]}
		]
	},
	"skirmish_4": {
		"name": "前锋 · 4 回合",
		"desc": "白/红/绿混编，节奏逐步加快",
		"waves": [
			{"reward": 35, "groups": [
				{"enemy": "basic_white", "count": 5, "interval": 0.7, "delay": 0.0}
			]},
			{"reward": 40, "groups": [
				{"enemy": "red_triangle", "count": 5, "interval": 0.65, "delay": 0.0}
			]},
			{"reward": 50, "groups": [
				{"enemy": "green_runner", "count": 6, "interval": 0.5, "delay": 0.0},
				{"enemy": "basic_white", "count": 4, "interval": 0.7, "delay": 1.0}
			]},
			{"reward": 60, "groups": [
				{"enemy": "red_triangle", "count": 6, "interval": 0.6, "delay": 0.0},
				{"enemy": "green_runner", "count": 6, "interval": 0.45, "delay": 1.2}
			]}
		]
	},
	"armored_5": {
		"name": "铁壁 · 5 回合",
		"desc": "蓝护盾配治疗与红三角，考验单体伤害",
		"waves": [
			{"reward": 40, "groups": [
				{"enemy": "blue_shield", "count": 3, "interval": 0.9, "delay": 0.0}
			]},
			{"reward": 45, "groups": [
				{"enemy": "blue_shield", "count": 4, "interval": 0.85, "delay": 0.0},
				{"enemy": "basic_white", "count": 4, "interval": 0.65, "delay": 1.0}
			]},
			{"reward": 55, "groups": [
				{"enemy": "red_triangle", "count": 6, "interval": 0.6, "delay": 0.0},
				{"enemy": "healer_duo", "count": 2, "interval": 1.1, "delay": 1.2}
			]},
			{"reward": 65, "groups": [
				{"enemy": "blue_shield", "count": 5, "interval": 0.8, "delay": 0.0},
				{"enemy": "healer_duo", "count": 2, "interval": 1.0, "delay": 1.5}
			]},
			{"reward": 80, "groups": [
				{"enemy": "blue_shield", "count": 6, "interval": 0.75, "delay": 0.0},
				{"enemy": "red_triangle", "count": 7, "interval": 0.55, "delay": 1.0},
				{"enemy": "healer_duo", "count": 3, "interval": 1.0, "delay": 2.0}
			]}
		]
	},
	"swarm_5": {
		"name": "疾袭 · 5 回合",
		"desc": "绿疾行、黄飞行与紫分裂群体推进",
		"waves": [
			{"reward": 40, "groups": [
				{"enemy": "green_runner", "count": 7, "interval": 0.45, "delay": 0.0}
			]},
			{"reward": 45, "groups": [
				{"enemy": "yellow_flyer", "count": 5, "interval": 0.65, "delay": 0.0}
			]},
			{"reward": 55, "groups": [
				{"enemy": "purple_splitter", "count": 3, "interval": 1.0, "delay": 0.0},
				{"enemy": "green_runner", "count": 6, "interval": 0.45, "delay": 1.0}
			]},
			{"reward": 65, "groups": [
				{"enemy": "yellow_flyer", "count": 6, "interval": 0.55, "delay": 0.0},
				{"enemy": "purple_splitter", "count": 4, "interval": 0.9, "delay": 1.5}
			]},
			{"reward": 80, "groups": [
				{"enemy": "green_runner", "count": 8, "interval": 0.4, "delay": 0.0},
				{"enemy": "yellow_flyer", "count": 6, "interval": 0.5, "delay": 1.0},
				{"enemy": "purple_splitter", "count": 5, "interval": 0.85, "delay": 2.0}
			]}
		]
	},
	"stealth_6": {
		"name": "潜影 · 6 回合",
		"desc": "白潜行、双治疗与蓝护盾持续施压",
		"waves": [
			{"reward": 45, "groups": [
				{"enemy": "white_stealth", "count": 4, "interval": 0.7, "delay": 0.0}
			]},
			{"reward": 50, "groups": [
				{"enemy": "white_stealth", "count": 5, "interval": 0.65, "delay": 0.0},
				{"enemy": "healer_duo", "count": 2, "interval": 1.0, "delay": 1.0}
			]},
			{"reward": 60, "groups": [
				{"enemy": "blue_shield", "count": 5, "interval": 0.8, "delay": 0.0},
				{"enemy": "white_stealth", "count": 4, "interval": 0.65, "delay": 1.5}
			]},
			{"reward": 70, "groups": [
				{"enemy": "purple_splitter", "count": 4, "interval": 0.9, "delay": 0.0},
				{"enemy": "healer_duo", "count": 3, "interval": 1.0, "delay": 1.5}
			]},
			{"reward": 80, "groups": [
				{"enemy": "white_stealth", "count": 7, "interval": 0.55, "delay": 0.0},
				{"enemy": "blue_shield", "count": 5, "interval": 0.75, "delay": 1.0}
			]},
			{"reward": 95, "groups": [
				{"enemy": "white_stealth", "count": 8, "interval": 0.5, "delay": 0.0},
				{"enemy": "purple_splitter", "count": 5, "interval": 0.85, "delay": 1.0},
				{"enemy": "healer_duo", "count": 3, "interval": 1.0, "delay": 2.0}
			]}
		]
	},
	"boss_6": {
		"name": "终焉 · 6 回合",
		"desc": "全兵种混编，末回合三色棱晶主宰压阵",
		"waves": [
			{"reward": 50, "groups": [
				{"enemy": "red_triangle", "count": 6, "interval": 0.6, "delay": 0.0},
				{"enemy": "green_runner", "count": 5, "interval": 0.5, "delay": 1.0}
			]},
			{"reward": 60, "groups": [
				{"enemy": "blue_shield", "count": 5, "interval": 0.8, "delay": 0.0},
				{"enemy": "yellow_flyer", "count": 5, "interval": 0.6, "delay": 1.0}
			]},
			{"reward": 70, "groups": [
				{"enemy": "purple_splitter", "count": 5, "interval": 0.85, "delay": 0.0},
				{"enemy": "white_stealth", "count": 5, "interval": 0.6, "delay": 1.5}
			]},
			{"reward": 85, "groups": [
				{"enemy": "healer_duo", "count": 3, "interval": 1.0, "delay": 0.0},
				{"enemy": "blue_shield", "count": 6, "interval": 0.75, "delay": 1.0},
				{"enemy": "green_runner", "count": 7, "interval": 0.45, "delay": 2.0}
			]},
			{"reward": 100, "groups": [
				{"enemy": "yellow_flyer", "count": 7, "interval": 0.5, "delay": 0.0},
				{"enemy": "purple_splitter", "count": 6, "interval": 0.8, "delay": 1.0},
				{"enemy": "white_stealth", "count": 6, "interval": 0.55, "delay": 2.0}
			]},
			{"reward": 160, "groups": [
				{"enemy": "boss_prism", "count": 1, "interval": 1.0, "delay": 0.0},
				{"enemy": "healer_duo", "count": 4, "interval": 0.9, "delay": 1.0},
				{"enemy": "purple_splitter", "count": 6, "interval": 0.75, "delay": 2.0},
				{"enemy": "green_runner", "count": 10, "interval": 0.4, "delay": 3.0}
			]}
		]
	}
}

static func _init_groups() -> Dictionary:
	if not GROUPS.is_empty():
		return GROUPS
	GROUPS = SHORT_GROUPS.duplicate(true)
	GROUPS["century_vanguard"] = {
		"name": "百年先锋 · 100 回合",
		"desc": "经典混编进阶：白/红开局逐步解锁全兵种，每 10 回合精英、每 20 回合主宰压阵",
		"default_count": 6,
		"waves": _build_vanguard_waves()
	}
	GROUPS["century_swarm"] = {
		"name": "百年疾潮 · 100 回合",
		"desc": "疾行/飞行/分裂高频推进，每 5 回合脉冲、每 10 回合潜行奇袭、每 20 回合主宰压阵",
		"default_count": 6,
		"waves": _build_swarm_waves()
	}
	GROUPS["century_bulwark"] = {
		"name": "百年铁壁 · 100 回合",
		"desc": "护盾/治疗/分裂重甲消耗，每 10 回合阵列、每 20 回合主宰与双治疗阵压阵",
		"default_count": 6,
		"waves": _build_bulwark_waves()
	}
	return GROUPS


static func _g(enemy: String, count: int, interval: float, delay: float = 0.0) -> Dictionary:
	return {
		"enemy": enemy, "count": maxi(1, count),
		"interval": maxf(0.25, interval), "delay": maxf(0.0, delay)
	}


static func _w(reward: int, groups: Array) -> Dictionary:
	return {"reward": maxi(0, reward), "groups": groups}


static func _build_vanguard_waves() -> Array:
	## 百年先锋：均衡成长曲线，10 回合精英、20 回合 Boss，60 回合起双主宰。
	var waves: Array = []
	var pool_early := ["basic_white", "red_triangle"]
	var pool_mid := ["red_triangle", "green_runner", "blue_shield"]
	var pool_late := ["yellow_flyer", "purple_splitter", "white_stealth", "red_triangle", "blue_shield"]
	for r in range(1, CENTURY_ROUNDS + 1):
		var groups: Array = []
		var reward := 30 + r * 3
		var is_boss := r % CENTURY_BOSS_INTERVAL == 0
		var is_elite := r % CENTURY_ELITE_INTERVAL == 0 and not is_boss
		var interval := maxf(0.32, 0.85 - r * 0.005)
		var main_pool: Array = pool_early if r <= 10 else (pool_mid if r <= 28 else pool_late)
		groups.append(_g(str(main_pool[(r - 1) % main_pool.size()]),
			4 + int(r * 0.14), interval, 0.0))
		if r >= 4:
			var sub_enemy := "red_triangle" if r <= 20 else ("blue_shield" if r <= 48 else "healer_duo")
			groups.append(_g(sub_enemy, 2 + int(r * 0.07), interval + 0.08,
				0.8 + (r % 3) * 0.35))
		if r >= 12 and r % 3 == 0:
			var aux_enemy := "green_runner" if r <= 40 else "purple_splitter"
			groups.append(_g(aux_enemy, 2 + int(r * 0.06), maxf(0.3, interval - 0.1), 1.4))
		if is_elite:
			reward += 28
			groups.append(_g("blue_shield" if r < 50 else "healer_duo",
				2 + int(r / 20), 0.85, 1.6))
		if is_boss:
			reward += 85
			groups.append(_g("boss_prism", 2 if r >= 60 else 1, 1.2, 0.5))
			groups.append(_g("healer_duo", 2 + int(r / 20), 0.95, 1.5))
			groups.append(_g("purple_splitter", 4 + int(r / 10), 0.75, 2.2))
			groups.append(_g("green_runner", 7 + int(r / 10), 0.4, 3.0))
		waves.append(_w(reward, groups))
	return waves


static func _build_swarm_waves() -> Array:
	## 百年疾潮：高频密集混编，5 回合脉冲、10 回合潜行奇袭、20 回合 Boss 配高速护卫。
	var waves: Array = []
	var cycle := ["green_runner", "yellow_flyer", "purple_splitter", "white_stealth"]
	for r in range(1, CENTURY_ROUNDS + 1):
		var groups: Array = []
		var reward := 35 + r * 3
		var is_boss := r % CENTURY_BOSS_INTERVAL == 0
		var is_elite := r % CENTURY_ELITE_INTERVAL == 0 and not is_boss
		var is_pulse := r % 5 == 0 and not is_elite and not is_boss
		var interval := maxf(0.25, 0.65 - r * 0.0035)
		var main_enemy := "green_runner" if r <= 4 else str(cycle[(r - 1) % cycle.size()])
		groups.append(_g(main_enemy, 6 + int(r * 0.16), interval, 0.0))
		if r >= 3:
			groups.append(_g("yellow_flyer" if r % 2 == 0 else "green_runner",
				3 + int(r * 0.09), maxf(0.28, interval + 0.05), 0.7 + (r % 4) * 0.25))
		if r >= 10 and r % 4 == 0:
			groups.append(_g("purple_splitter", 2 + int(r * 0.05), 0.85, 1.5))
		if is_pulse:
			reward += 18
			groups.append(_g("white_stealth" if r >= 20 else "green_runner",
				3 + int(r * 0.06), 0.45, 1.2))
		if is_elite:
			reward += 30
			groups.append(_g("white_stealth", 4 + int(r * 0.07), 0.4, 1.0))
			groups.append(_g("purple_splitter", 3 + int(r / 15), 0.8, 1.8))
		if is_boss:
			reward += 95
			groups.append(_g("boss_prism", 2 if r >= 60 else 1, 1.1, 0.4))
			groups.append(_g("green_runner", 10 + int(r / 8), 0.3, 1.0))
			groups.append(_g("yellow_flyer", 6 + int(r / 10), 0.4, 1.8))
			groups.append(_g("white_stealth", 5 + int(r / 12), 0.4, 2.5))
		waves.append(_w(reward, groups))
	return waves


static func _build_bulwark_waves() -> Array:
	## 百年铁壁：护盾与治疗阵列消耗战，10 回合阵列、20 回合主宰与多重护卫。
	var waves: Array = []
	var cycle := ["blue_shield", "red_triangle", "purple_splitter", "healer_duo"]
	for r in range(1, CENTURY_ROUNDS + 1):
		var groups: Array = []
		var reward := 40 + r * 3
		var is_boss := r % CENTURY_BOSS_INTERVAL == 0
		var is_elite := r % CENTURY_ELITE_INTERVAL == 0 and not is_boss
		var interval := maxf(0.6, 0.95 - r * 0.003)
		var main_enemy := "blue_shield" if r <= 6 else str(cycle[(r - 1) % cycle.size()])
		groups.append(_g(main_enemy, 3 + int(r * 0.09), interval, 0.0))
		if r >= 5:
			groups.append(_g("red_triangle" if r <= 20 else "purple_splitter",
				2 + int(r * 0.06), interval + 0.05, 1.1 + (r % 3) * 0.4))
		if r >= 15 and r % 4 == 0:
			groups.append(_g("healer_duo", 1 + int(r / 25), 1.1, 1.8))
		if is_elite:
			reward += 32
			groups.append(_g("blue_shield", 3 + int(r / 15), 0.8, 1.4))
			groups.append(_g("healer_duo", 2 + int(r / 20), 1.0, 2.2))
		if is_boss:
			reward += 105
			groups.append(_g("boss_prism", 2 if r >= 60 else 1, 1.3, 0.6))
			groups.append(_g("healer_duo", 3 + int(r / 20), 0.9, 1.5))
			groups.append(_g("blue_shield", 4 + int(r / 10), 0.8, 2.2))
			groups.append(_g("purple_splitter", 3 + int(r / 12), 0.85, 3.0))
		waves.append(_w(reward, groups))
	return waves


static func ids() -> Array[String]:
	var out: Array[String] = []
	for id in _init_groups().keys():
		out.append(str(id))
	out.sort()
	return out


static func has(id: String) -> bool:
	return _init_groups().has(id)


static func get_group(id: String) -> Dictionary:
	return (_init_groups().get(id, {}) as Dictionary).duplicate(true)


static func default_count(id: String) -> int:
	## 未显式指定截取回合数时使用的默认长度：短组取全组，100 回合长组取前 6 回合。
	var group: Dictionary = get_group(id)
	var total := (group.get("waves", []) as Array).size()
	if total <= 0:
		return 0
	if group.has("default_count"):
		return clampi(int(group["default_count"]), 1, total)
	return total


static func waves_of(id: String, start: int = 1, count: int = 0) -> Array:
	## 按 1 起闭区间截取组内回合；count<=0 时使用组的默认截取长度。
	var waves: Array = get_group(id).get("waves", [])
	var total := waves.size()
	if total <= 0:
		return []
	var s := clampi(start, 1, total)
	var n := count if count > 0 else default_count(id)
	var e := mini(total, s + maxi(1, n) - 1)
	return (waves.slice(s - 1, e) as Array).duplicate(true)


static func spawn_group_id(cfg: Dictionary) -> String:
	## 返回第一个出怪口引用的固定回合组 ID；空串表示未绑定。
	for entry in cfg.get("markers", []):
		if not (entry is Dictionary):
			continue
		if int(entry.get("kind", -1)) == PathMarkers.KIND_SPAWN:
			return str(entry.get("round_group", ""))
	return ""


static func spawn_range(cfg: Dictionary) -> Array:
	## 返回第一个出怪口的 [起始回合, 截取回合数]（1 起；回合数 0 表示用组默认）。
	for entry in cfg.get("markers", []):
		if not (entry is Dictionary):
			continue
		if int(entry.get("kind", -1)) == PathMarkers.KIND_SPAWN:
			return [maxi(1, int(entry.get("round_start", 1))),
				maxi(0, int(entry.get("round_count", 0)))]
	return [1, 0]


static func range_of(id: String, cfg: Dictionary) -> Array:
	## 返回实际生效的 [起始回合, 结束回合]（1 起闭区间）。
	var total := (get_group(id).get("waves", []) as Array).size()
	if total <= 0:
		return [1, 0]
	var r := spawn_range(cfg)
	var s := clampi(int(r[0]), 1, total)
	var n := int(r[1]) if int(r[1]) > 0 else default_count(id)
	return [s, mini(total, s + maxi(1, n) - 1)]


static func apply_to_cfg(cfg: Dictionary) -> Dictionary:
	## 出怪口绑定了固定回合组时，按出怪口区间截取波次覆盖 cfg["waves"]（返回副本，不改存档）。
	var id := spawn_group_id(cfg)
	if id.is_empty() or not has(id):
		return cfg
	var r := range_of(id, cfg)
	var out := cfg.duplicate(true)
	out["waves"] = waves_of(id, r[0], r[1] - r[0] + 1)
	return out
