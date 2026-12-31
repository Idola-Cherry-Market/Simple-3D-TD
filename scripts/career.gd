extends RefCounted
## 局外成长。记录每一关每条线的最佳成绩；重复通关可采集材料，经验只算创新高的差额。

const RESEARCH := {
	"money": {"name": "补给", "step": 15, "effect": "初始金币 +15"},
	"hero_damage_mul": {"name": "特训", "step": 0.05, "effect": "英雄伤害 +5%"},
	"range_mul": {"name": "测距", "step": 0.02, "effect": "塔射程 +2%"}
}
const MAX_RANK := 5


static func _read_int(raw: Variant, cap: int = 999999) -> int:
	if raw is int or raw is float:
		return clampi(int(raw), 0, cap)
	return 0


static func normalize(raw: Variant, levels: Array, flows: Array) -> Dictionary:
	var data: Dictionary = raw if raw is Dictionary else {}
	var best := {}
	var scores = data.get("best", {})
	if scores is Dictionary:
		for level_id in levels:
			for flow in flows:
				var key := "%s/%s" % [level_id, flow]
				if scores.has(key):
					best[key] = _read_int(scores[key], 300)
	var research := {}
	var ranks = data.get("research", {})
	for key in RESEARCH:
		research[key] = _read_int(ranks.get(key, 0), MAX_RANK) if ranks is Dictionary else 0
	return {"best": best, "alloy": _read_int(data.get("alloy")), "crystal": _read_int(data.get("crystal")),
		"research": research}


static func progress(career: Dictionary) -> Dictionary:
	var xp := 0
	for score in career["best"].values():
		xp += int(score)
	var level := 1
	while xp >= 80 + level * 20:
		xp -= 80 + level * 20
		level += 1
	return {"level": level, "xp": xp, "needed": 80 + level * 20}


static func summary(career: Dictionary) -> String:
	var p := progress(career)
	return "指挥官 Lv.%d   ·   %d / %d XP      合金 %d    晶体 %d" % [
		p.level, p.xp, p.needed, career.alloy, career.crystal]


static func award(career: Dictionary, level_id: String, flow: String, pressure: int, flawless: bool) -> String:
	var key := level_id + "/" + flow
	var score := 100 + (30 if flow != "normal" else 0) + pressure * 40 + (20 if flawless else 0)
	var before := int(career["best"].get(key, 0))
	career["best"][key] = maxi(before, score)
	var alloy := 6 + pressure * 2
	var crystal := (1 if flow == "normal" else 2) + pressure
	career["alloy"] = mini(999999, int(career["alloy"]) + alloy)
	career["crystal"] = mini(999999, int(career["crystal"]) + crystal)
	return "指挥官 Lv.%d   经验 +%d   合金 +%d   晶体 +%d" % [
		progress(career).level, maxi(0, score - before), alloy, crystal]


static func cost(career: Dictionary, key: String) -> Dictionary:
	var rank := int(career.research[key])
	var next := rank + 1
	var allowed := rank < MAX_RANK and int(progress(career).level) >= next + 1 \
		and int(career.alloy) >= 6 * next and int(career.crystal) >= next
	return {"level": next + 1, "alloy": 6 * next, "crystal": next, "allowed": allowed}


static func upgrade(career: Dictionary, key: String) -> bool:
	if not RESEARCH.has(key):
		return false
	var price := cost(career, key)
	if not price.allowed:
		return false
	career.alloy -= price.alloy
	career.crystal -= price.crystal
	career.research[key] += 1
	return true
