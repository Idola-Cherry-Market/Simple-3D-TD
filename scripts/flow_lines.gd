extends RefCounted
## 三条流程线：挑战 / 普通 / 增量，共用关卡与回合组。
## 挑战禁用全部任务加成；普通无特殊要求；增量按当前回合数提升敌人生命与护盾。

const MissionData := preload("res://scripts/mission_data.gd")

const CHALLENGE := "challenge"
const NORMAL := "normal"
const INCREMENTAL := "incremental"

const DEFAULT_ID := NORMAL
const ORDER := [CHALLENGE, NORMAL, INCREMENTAL]

const LINES := {
	CHALLENGE: {
		"name": "挑战",
		"desc": "禁用全部任务加成，以纯原难度作战",
		"enemy_growth_per_round": 0.0,
		"enemy_growth_cap": 0.0
	},
	NORMAL: {
		"name": "普通",
		"desc": "无特殊要求，按加成启用程度生效",
		"enemy_growth_per_round": 0.0,
		"enemy_growth_cap": 0.0
	},
	INCREMENTAL: {
		"name": "增量",
		"desc": "每回合敌人生命与护盾 +5%，第 21 回合起封顶 +100%",
		"enemy_growth_per_round": 0.05,
		"enemy_growth_cap": 1.0
	}
}


static func has(id: String) -> bool:
	return LINES.has(id)


static func normalize(id: String) -> String:
	return id if has(id) else DEFAULT_ID


static func get_line(id: String) -> Dictionary:
	return (LINES.get(normalize(id), {}) as Dictionary).duplicate(true)


static func name_of(id: String) -> String:
	return str(get_line(id).get("name", id))


static func desc_of(id: String) -> String:
	return str(get_line(id).get("desc", ""))


static func effective_degree(flow_id: String, degree: Variant) -> int:
	## 挑战线强制 0% 加成；其余沿用玩家设置的加成启用程度。
	if normalize(flow_id) == CHALLENGE:
		return 0
	return MissionData.normalize_degree(degree)


static func enemy_stat_multiplier(flow_id: String, round_index: int) -> float:
	## 增量线从第 2 回合起每回合 +5% 生命与护盾，第 21 回合起封顶 2.0 倍；其余线恒为 1.0。
	if normalize(flow_id) != INCREMENTAL:
		return 1.0
	var line: Dictionary = LINES[INCREMENTAL]
	var growth := minf(float(line["enemy_growth_cap"]),
		maxi(0, round_index - 1) * float(line["enemy_growth_per_round"]))
	return 1.0 + growth
