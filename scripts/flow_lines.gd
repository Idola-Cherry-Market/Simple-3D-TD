extends RefCounted
## 内置关卡的三条流程线共用地形，按难度和压力派生波次，供选关预览和实战共用。
## 挑战禁用全部任务加成；普通无特殊要求；增量按当前回合数提升敌人生命与护盾。

const MissionData := preload("res://scripts/mission_data.gd")

const CHALLENGE := "challenge"
const NORMAL := "normal"
const INCREMENTAL := "incremental"

const DEFAULT_ID := NORMAL
const ORDER := [CHALLENGE, NORMAL, INCREMENTAL]
const MAX_PRESSURE := 3

const LINES := {
	CHALLENGE: {
		"name": "挑战",
		"desc": "禁用加成 · 各队增兵 25% · 出怪间隔缩短 15%",
		"enemy_growth_per_round": 0.0,
		"enemy_growth_cap": 0.0
	},
	NORMAL: {
		"name": "常规",
		"desc": "原始回合组 · 启用图鉴中的配置",
		"enemy_growth_per_round": 0.0,
		"enemy_growth_cap": 0.0
	},
	INCREMENTAL: {
		"name": "增量",
		"desc": "追加两波援军 · 每波生命与护盾 +5%，上限翻倍",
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


static func configure_waves(cfg: Dictionary, flow_id: String, pressure: int) -> void:
	## 只改当前关卡的拷贝。压力叠加在各线的基础编排上，每档各队 +20% 敌人。
	var waves: Array = cfg.get("waves", []).duplicate(true)
	if waves.is_empty():
		return
	if flow_id == INCREMENTAL:
		var last: Dictionary = waves.back()
		for extra in [1, 2]:
			var reinforcement := last.duplicate(true)
			for group in reinforcement["groups"]:
				group["count"] = int(group["count"]) + extra
			waves.append(reinforcement)
	var increase := clampi(pressure, 0, MAX_PRESSURE) * 20
	if flow_id == CHALLENGE:
		increase += 25
	for wave in waves:
		for group in wave["groups"]:
			group["count"] = ceili(int(group["count"]) * (100 + increase) / 100.0)
			if flow_id == CHALLENGE:
				group["interval"] = 0.85 * float(group.get("interval", 0.8))
	cfg["waves"] = waves


static func enemy_stat_multiplier(flow_id: String, round_index: int) -> float:
	## 增量线从第 2 回合起每回合 +5% 生命与护盾，第 21 回合起封顶 2.0 倍；其余线恒为 1.0。
	if normalize(flow_id) != INCREMENTAL:
		return 1.0
	var line: Dictionary = LINES[INCREMENTAL]
	var growth := minf(float(line["enemy_growth_cap"]),
		maxi(0, round_index - 1) * float(line["enemy_growth_per_round"]))
	return 1.0 + growth
