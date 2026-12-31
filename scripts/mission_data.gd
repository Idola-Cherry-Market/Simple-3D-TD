extends RefCounted
## 关卡任务、奖励与加成聚合（纯数据层）。
## 任务在关卡胜利时结算；奖励包含玩家数据加成、塔数据加成与永久解锁新塔。
## 加成启用程度（0~100%，步进 10）只缩放数值加成，塔解锁为永久奖励不缩放。

const GameData := preload("res://scripts/game_data.gd")
const Career := preload("res://scripts/career.gd")

const DEGREE_MIN := 0
const DEGREE_MAX := 100
const DEGREE_STEP := 10
const DEFAULT_TOWER := "basic_white"

const PLAYER_STAT_KEYS := ["lives", "money", "wave_reward_mul", "sell_refund_mul", "hero_damage_mul"]
const TOWER_STAT_KEYS := ["damage_mul", "fire_rate_mul", "range_mul", "speed_mul", "price_discount"]
const ATTRIBUTES := {
	"lives": "开局生命", "money": "开局金币", "wave_reward_mul": "波次奖励",
	"sell_refund_mul": "出售返还", "hero_damage_mul": "英雄伤害",
	"damage_mul": "塔伤害", "fire_rate_mul": "塔攻速", "range_mul": "塔射程",
	"speed_mul": "塔弹速", "price_discount": "建造折扣"
}
const REDUCIBLE := ["damage_mul", "fire_rate_mul", "range_mul", "speed_mul"]
const FOCUS := ["basic_white", "crimson", "azure"]


static func missions() -> Array[Dictionary]:
	var all := _normal_missions()
	for task in all:
		task["flow"] = "normal"
	for i in FOCUS.size():
		var tid: String = FOCUS[i]
		var level := "0.%d" % i
		# 保留旧任务 ID 和奖励。每一关的三种难度都有各自的通关限制。
		all.append(_task(level, "normal", "pressure", "迎击增援", "压力至少 2 档通关",
			"pressure_ge", 2, {"specific": {tid: {"damage_mul": 0.08, "range_mul": -0.03}}}))
		all.append(_task(level, "normal", "reduced", "节制火力", "全塔伤害加成 ≤ -10% 时通关",
			"reduced", "damage_mul", {"player": {"money": 10}}))
		all.append(_task(level, "challenge", "survive", "孤军奋战", "无加成通关挑战",
			"victory", 0, {"specific": {tid: {"fire_rate_mul": 0.06}}}))
		all.append(_task(level, "challenge", "perfect", "严防死守", "挑战全程不漏怪",
			"no_leak", 0, {"tower": {"speed_mul": 0.03}}))
		all.append(_task(level, "challenge", "pressure", "背水一战", "挑战压力 3 档通关",
			"pressure_ge", 3, {"player": {"hero_damage_mul": 0.04}}))
		all.append(_task(level, "incremental", "reinforcements", "持久防线", "守住增量最后两波援军",
			"victory", 0, {"player": {"wave_reward_mul": 0.025}}))
		all.append(_task(level, "incremental", "reduced", "贴身防御", "全塔射程加成 ≤ -10% 时通关",
			"reduced", "range_mul", {"specific": {tid: {"range_mul": 0.08}}}))
		all.append(_task(level, "incremental", "pressure", "坚韧不拔", "增量压力至少 2 档通关",
			"pressure_ge", 2, {"tower": {"damage_mul": 0.025}}))
	return all


static func _task(level_id: String, flow: String, suffix: String, title: String,
		description: String, cond: String, param: Variant, reward: Dictionary) -> Dictionary:
	return {"id": flow + "_" + level_id + "_" + suffix, "level_id": level_id,
		"flow": flow, "name": title, "desc": description, "cond": cond, "param": param, "reward": reward}


static func _normal_missions() -> Array[Dictionary]:
	return [
		{
			"id": "m01_clear", "level_id": "0.0",
			"name": "守住第1关", "desc": "完成第1关全部波次",
			"cond": "victory", "param": 0,
			"reward": {"player": {"money": 20}, "tower": {"damage_mul": 0.04}, "unlock_towers": []}
		},
		{
			"id": "m02_no_leak", "level_id": "0.0",
			"name": "滴水不漏", "desc": "第1关全程无敌人抵达终点",
			"cond": "no_leak", "param": 0,
			"reward": {"player": {"lives": 1, "sell_refund_mul": 0.05},
				"tower": {}, "unlock_towers": []}
		},
		{
			"id": "m03_kills", "level_id": "0.0",
			"name": "清剿先锋", "desc": "第1关单局累计击杀 20 名敌人",
			"cond": "kills_ge", "param": 20,
			"reward": {"player": {}, "tower": {"fire_rate_mul": 0.05},
				"unlock_towers": ["crimson"]}
		},
		{
			"id": "m04_build", "level_id": "0.0",
			"name": "防线初成", "desc": "第1关同时建造至少 3 座塔",
			"cond": "towers_ge", "param": 3,
			"reward": {"player": {"money": 30, "hero_damage_mul": 0.10},
				"tower": {"range_mul": 0.05}, "unlock_towers": []}
		},
		{
			"id": "m11_clear", "level_id": "0.1",
			"name": "守住第2关", "desc": "完成第2关全部波次",
			"cond": "victory", "param": 0,
			"reward": {"player": {"money": 30}, "tower": {"damage_mul": 0.05},
				"unlock_towers": []}
		},
		{
			"id": "m12_no_leak", "level_id": "0.1",
			"name": "高台无失", "desc": "第2关全程无敌人抵达终点",
			"cond": "no_leak", "param": 0,
			"reward": {"player": {"lives": 1}, "tower": {"price_discount": 0.03},
				"unlock_towers": []}
		},
		{
			"id": "m13_damage", "level_id": "0.1",
			"name": "火力压制", "desc": "第2关单局累计造成 1500 点伤害",
			"cond": "damage_ge", "param": 1500,
			"reward": {"player": {"hero_damage_mul": 0.12}, "tower": {"fire_rate_mul": 0.06},
				"unlock_towers": ["azure"]}
		},
		{
			"id": "m14_crimson", "level_id": "0.1",
			"name": "赤焰出阵", "desc": "第2关建造并使用至少 1 座赤焰塔",
			"cond": "tower_type", "param": "crimson",
			"reward": {"player": {"wave_reward_mul": 0.08},
				"tower": {"damage_mul": 0.05}, "unlock_towers": []}
		},
		{
			"id": "m21_clear", "level_id": "0.2",
			"name": "守住第3关", "desc": "完成第3关全部波次",
			"cond": "victory", "param": 0,
			"reward": {"player": {"money": 40}, "tower": {"damage_mul": 0.06},
				"unlock_towers": ["verdant"]}
		},
		{
			"id": "m22_no_leak", "level_id": "0.2",
			"name": "立体防线", "desc": "第3关全程无敌人抵达终点（含爬墙与天花板段）",
			"cond": "no_leak", "param": 0,
			"reward": {"player": {"lives": 2}, "tower": {"speed_mul": 0.08},
				"unlock_towers": ["spectrum"]}
		},
		{
			"id": "m23_exp", "level_id": "0.2",
			"name": "百战之塔", "desc": "第3关单座塔经验等级达到 3 级",
			"cond": "exp_level_ge", "param": 3,
			"reward": {"player": {}, "tower": {"range_mul": 0.08},
				"unlock_towers": ["violet"]}
		},
		{
			"id": "m24_build", "level_id": "0.2",
			"name": "钢铁阵线", "desc": "第3关同时建造至少 6 座塔",
			"cond": "towers_ge", "param": 6,
			"reward": {"player": {"wave_reward_mul": 0.10}, "tower": {},
				"unlock_towers": ["amber"]}
		},
		{
			"id": "m25_damage", "level_id": "0.2",
			"name": "终极火力", "desc": "第3关单局累计造成 5000 点伤害",
			"cond": "damage_ge", "param": 5000,
			"reward": {"player": {"money": 50, "hero_damage_mul": 0.15},
				"tower": {"damage_mul": 0.05}, "unlock_towers": ["prism"]}
		}
	]


static func mission_ids() -> Array:
	var out: Array = []
	for m in missions():
		out.append(str(m["id"]))
	return out


static func get_mission(mission_id: String) -> Dictionary:
	for m in missions():
		if str(m["id"]) == mission_id:
			return m
	return {}


static func missions_for_level(level_id: String, flow: String = "normal") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in missions():
		if str(m["level_id"]) == level_id and m["flow"] == flow:
			out.append(m)
	return out


static func default_stats() -> Dictionary:
	return {
		"victory": false,
		"starting_lives": 5,
		"lives_lost": 0,
		"enemies_killed": 0,
		"towers_placed": 0,
		"peak_towers": 0,
		"total_damage": 0.0,
		"max_exp_level": 0,
		"tower_ids_used": []
	}


static func evaluate(mission: Dictionary, stats: Dictionary) -> bool:
	if mission.is_empty():
		return false
	var cond := str(mission.get("cond", ""))
	var param: Variant = mission.get("param", 0)
	match cond:
		"pressure_ge":
			return bool(stats.get("victory")) and int(stats.get("pressure", 0)) >= int(param)
		"reduced":
			return bool(stats.get("victory")) and float(stats.get("tower", {}).get(param, 0)) <= -0.099999
		"victory":
			return bool(stats.get("victory", false))
		"no_leak":
			return bool(stats.get("victory", false)) and int(stats.get("lives_lost", 0)) == 0
		"kills_ge":
			return int(stats.get("enemies_killed", 0)) >= int(param)
		"towers_ge":
			return int(stats.get("peak_towers", 0)) >= int(param)
		"damage_ge":
			return float(stats.get("total_damage", 0.0)) >= float(param)
		"exp_level_ge":
			return int(stats.get("max_exp_level", 0)) >= int(param)
		"tower_type":
			var used: Array = stats.get("tower_ids_used", [])
			return used.has(str(param))
	return false


static func normalize_degree(value: Variant) -> int:
	var raw := 0
	if value is int or value is float:
		raw = int(value)
	elif value is String and value.is_valid_int():
		raw = value.to_int()
	raw = clampi(raw, DEGREE_MIN, DEGREE_MAX)
	return int(round(float(raw) / float(DEGREE_STEP)) * float(DEGREE_STEP))


static func normalize_config(raw: Variant) -> Dictionary:
	var cfg: Dictionary = raw if raw is Dictionary else {}
	var rates := {}
	var input = cfg.get("rates", {})
	if input is Dictionary:
		for key in ATTRIBUTES.keys() + FOCUS:
			var value = input.get(key, 100)
			if value is int or value is float:
				var lower := -30 if REDUCIBLE.has(key) else 0
				var rate := clampi(roundi(float(value) / 10.0) * 10, lower, 100)
				if rate != 100:
					rates[key] = rate
	return {"degree": normalize_degree(cfg.get("degree", 100)), "rates": rates}


static func aggregate(completed_ids: Array, degree: Variant, rates: Dictionary = {},
		research: Dictionary = {}) -> Dictionary:
	## 正值按累计奖励百分比启用。负档直接指定相对基础值的惩罚，最后统一应用总开关。
	var pct := float(normalize_degree(degree)) / 100.0
	var result := {"degree": normalize_degree(degree), "player": {}, "tower": {},
		"specific": {}, "unlock_towers": [DEFAULT_TOWER]}
	for key in ATTRIBUTES:
		var group := "player" if PLAYER_STAT_KEYS.has(key) else "tower"
		result[group][key] = float(Career.RESEARCH.get(key, {}).get("step", 0)) * int(research.get(key, 0))
	for m in missions():
		if not completed_ids.has(m.id):
			continue
		var reward: Dictionary = m.reward
		for group in ["player", "tower"]:
			for key in reward.get(group, {}):
				result[group][key] += reward[group][key]
		for tid in reward.get("specific", {}):
			var focus: Dictionary = result.specific.get(tid, {})
			for key in reward.specific[tid]:
				focus[key] = float(focus.get(key, 0)) + float(reward.specific[tid][key])
			result.specific[tid] = focus
		for tid in reward_unlocks(reward):
			if not result.unlock_towers.has(tid):
				result.unlock_towers.append(tid)
	for key in ATTRIBUTES:
		var group := "player" if PLAYER_STAT_KEYS.has(key) else "tower"
		var rate := float(rates.get(key, 100)) / 100.0
		var value := rate if rate < 0 else float(result[group][key]) * rate
		value *= pct
		if key in ["lives", "money"]:
			result[group][key] = roundi(value)
		else:
			result[group][key] = minf(0.4 if key == "price_discount" else 0.6, value)
	for tid in result.specific:
		for key in result.specific[tid]:
			result.specific[tid][key] *= pct * float(rates.get(tid, 100)) / 100.0
	return result


static func tower_bonus(bonus: Dictionary, tid: String) -> Dictionary:
	var combined: Dictionary = bonus.get("tower", {}).duplicate()
	var unique: Dictionary = bonus.get("specific", {}).get(tid, {})
	for key in unique:
		combined[key] = clampf(float(combined.get(key, 0)) + float(unique[key]), -0.4, 0.6)
	return combined


static func empty_bonus() -> Dictionary:
	return aggregate([], 0)


static func reward_unlocks(reward: Dictionary) -> Array:
	var out: Array = []
	for tid in reward.get("unlock_towers", []):
		var tower_id := str(tid)
		if not out.has(tower_id):
			out.append(tower_id)
	return out


static func unlock_hint(tower_id: String) -> String:
	if tower_id == DEFAULT_TOWER:
		return "初始可用"
	for m in missions():
		if reward_unlocks(m.get("reward", {})).has(tower_id):
			return "完成常规任务「%s」解锁" % str(m["name"])
	return "暂未配置解锁任务"


static func tower_name(tower_id: String) -> String:
	var towers: Dictionary = GameData.build_towers()
	if towers.has(tower_id):
		return str(towers[tower_id]["name"])
	return tower_id


static func stat_text(key: String, value: float) -> String:
	if key in ["lives", "money"]:
		return "%+d" % roundi(value)
	return "%+.1f%%" % (value * 100.0)


static func _describe_group(values: Dictionary, pct: float) -> String:
	var parts: Array[String] = []
	for key in values:
		var amount := float(values[key]) * pct
		if not is_zero_approx(amount):
			parts.append(ATTRIBUTES[key] + stat_text(key, amount))
	return " · ".join(parts)


static func describe_reward(reward: Dictionary, degree: Variant) -> String:
	var pct := float(normalize_degree(degree)) / 100.0
	var parts: Array[String] = []
	for key in ["player", "tower"]:
		var line := _describe_group(reward.get(key, {}), pct)
		if not line.is_empty():
			parts.append(line)
	for tid in reward.get("specific", {}):
		var line := _describe_group(reward.specific[tid], pct)
		if not line.is_empty():
			parts.append(tower_name(tid) + " " + line)
	for tid in reward_unlocks(reward):
		parts.append("解锁" + tower_name(str(tid)))
	return " · ".join(parts) if not parts.is_empty() else "无数值加成"


static func describe_bonuses(bonus: Dictionary) -> String:
	var parts: Array[String] = []
	for group in ["player", "tower"]:
		var line := _describe_group(bonus.get(group, {}), 1.0)
		if not line.is_empty():
			parts.append(line)
	for tid in bonus.get("specific", {}):
		var line := _describe_group(bonus.specific[tid], 1.0)
		if not line.is_empty():
			parts.append(tower_name(tid) + " " + line)
	return " · ".join(parts) if not parts.is_empty() else "无数值加成"
