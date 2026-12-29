extends RefCounted
## 关卡任务、奖励与加成聚合（纯数据层）。
## 任务在关卡胜利时结算；奖励包含玩家数据加成、塔数据加成与永久解锁新塔。
## 加成启用程度（0~100%，步进 10）只缩放数值加成，塔解锁为永久奖励不缩放。

const GameData := preload("res://scripts/game_data.gd")

const DEGREE_MIN := 0
const DEGREE_MAX := 100
const DEGREE_STEP := 10
const DEFAULT_TOWER := "basic_white"

const PLAYER_STAT_KEYS := ["lives", "money", "wave_reward_mul", "sell_refund_mul", "hero_damage_mul"]
const TOWER_STAT_KEYS := ["damage_mul", "fire_rate_mul", "range_mul", "speed_mul", "price_discount"]


static func missions() -> Array[Dictionary]:
	## 每关 4~5 个任务；cond/param 与 mission_tracker.gd 的局内统计字段对应。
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


static func missions_for_level(level_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in missions():
		if str(m["level_id"]) == level_id:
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


static func aggregate(completed_ids: Array, degree: Variant) -> Dictionary:
	## 按「已完成全部任务 × 加成启用程度」计算本局实际生效的玩家/塔加成与解锁塔。
	var pct := float(normalize_degree(degree)) / 100.0
	var player := {"lives": 0.0, "money": 0.0, "wave_reward_mul": 0.0,
		"sell_refund_mul": 0.0, "hero_damage_mul": 0.0}
	var tower := {"damage_mul": 0.0, "fire_rate_mul": 0.0, "range_mul": 0.0,
		"speed_mul": 0.0, "price_discount": 0.0}
	var unlocked: Array = [DEFAULT_TOWER]
	var known: Dictionary = {}
	for m in missions():
		known[str(m["id"])] = m
	for raw_id in completed_ids:
		var m: Dictionary = known.get(str(raw_id), {})
		if m.is_empty():
			continue
		var reward: Dictionary = m.get("reward", {})
		var p: Dictionary = reward.get("player", {})
		var t: Dictionary = reward.get("tower", {})
		for key in PLAYER_STAT_KEYS:
			player[key] = float(player[key]) + float(p.get(key, 0.0))
		for key in TOWER_STAT_KEYS:
			tower[key] = float(tower[key]) + float(t.get(key, 0.0))
		for tid in reward.get("unlock_towers", []):
			var tower_id := str(tid)
			if not unlocked.has(tower_id):
				unlocked.append(tower_id)
	player["lives"] = int(round(float(player["lives"]) * pct))
	player["money"] = int(round(float(player["money"]) * pct))
	for key in ["wave_reward_mul", "sell_refund_mul", "hero_damage_mul"]:
		player[key] = float(player[key]) * pct
	for key in TOWER_STAT_KEYS:
		var cap := 0.4 if key == "price_discount" else 0.6
		tower[key] = minf(cap, float(tower[key]) * pct)
	return {
		"degree": normalize_degree(degree),
		"player": player,
		"tower": tower,
		"unlock_towers": unlocked
	}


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
			return "完成任务「%s」解锁" % str(m["name"])
	return "暂未配置解锁任务"


static func tower_name(tower_id: String) -> String:
	var towers: Dictionary = GameData.build_towers()
	if towers.has(tower_id):
		return str(towers[tower_id]["name"])
	return tower_id


static func _percent_text(value: float) -> String:
	return "%d%%" % int(round(value * 100.0))


static func describe_reward(reward: Dictionary, degree: Variant) -> String:
	## 面向任务列表的单条奖励说明（数值按当前启用程度缩放，解锁不缩放）。
	var pct := float(normalize_degree(degree)) / 100.0
	var parts: Array[String] = []
	var p: Dictionary = reward.get("player", {})
	var t: Dictionary = reward.get("tower", {})
	var lives := int(round(float(p.get("lives", 0.0)) * pct))
	var money := int(round(float(p.get("money", 0.0)) * pct))
	if lives > 0:
		parts.append("生命+%d" % lives)
	if money > 0:
		parts.append("金钱+%d" % money)
	var wave_mul := float(p.get("wave_reward_mul", 0.0)) * pct
	if wave_mul > 0.0:
		parts.append("波次奖励+%s" % _percent_text(wave_mul))
	var refund_mul := float(p.get("sell_refund_mul", 0.0)) * pct
	if refund_mul > 0.0:
		parts.append("出售返还+%s" % _percent_text(refund_mul))
	var hero_mul := float(p.get("hero_damage_mul", 0.0)) * pct
	if hero_mul > 0.0:
		parts.append("英雄伤害+%s" % _percent_text(hero_mul))
	var labels := {
		"damage_mul": "伤害", "fire_rate_mul": "攻速", "range_mul": "射程",
		"speed_mul": "弹速", "price_discount": "建造降价"
	}
	for key in TOWER_STAT_KEYS:
		var val := float(t.get(key, 0.0)) * pct
		if val > 0.0:
			parts.append("塔%s+%s" % [str(labels[key]), _percent_text(val)])
	for tid in reward_unlocks(reward):
		parts.append("解锁%s" % tower_name(str(tid)))
	return " · ".join(parts) if not parts.is_empty() else "无数值加成"


static func describe_bonuses(bonus: Dictionary) -> String:
	## 加成总览（两行：玩家 / 塔 + 解锁塔数量）。
	var p: Dictionary = bonus.get("player", {})
	var t: Dictionary = bonus.get("tower", {})
	var p_parts: Array[String] = []
	if int(p.get("lives", 0)) != 0:
		p_parts.append("初始生命+%d" % int(p["lives"]))
	if int(p.get("money", 0)) != 0:
		p_parts.append("初始金钱+%d" % int(p["money"]))
	if float(p.get("wave_reward_mul", 0.0)) > 0.0:
		p_parts.append("波次奖励+%s" % _percent_text(float(p["wave_reward_mul"])))
	if float(p.get("sell_refund_mul", 0.0)) > 0.0:
		p_parts.append("出售返还+%s" % _percent_text(float(p["sell_refund_mul"])))
	if float(p.get("hero_damage_mul", 0.0)) > 0.0:
		p_parts.append("英雄伤害+%s" % _percent_text(float(p["hero_damage_mul"])))
	var t_parts: Array[String] = []
	var labels := {
		"damage_mul": "伤害", "fire_rate_mul": "攻速", "range_mul": "射程",
		"speed_mul": "弹速", "price_discount": "降价"
	}
	for key in TOWER_STAT_KEYS:
		var val := float(t.get(key, 0.0))
		if val > 0.0:
			t_parts.append("%s+%s" % [str(labels[key]), _percent_text(val)])
	var unlocked: Array = bonus.get("unlock_towers", [DEFAULT_TOWER])
	var p_line := "玩家：" + (" · ".join(p_parts) if not p_parts.is_empty() else "无加成")
	var t_line := "塔：" + (" · ".join(t_parts) if not t_parts.is_empty() else "无加成")
	return "%s\n%s\n已解锁塔：%d / %d" % [
		p_line, t_line, unlocked.size(), GameData.TOWER_ORDER.size()
	]
