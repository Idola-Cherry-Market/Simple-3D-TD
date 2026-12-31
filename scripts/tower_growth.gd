extends RefCounted
## 塔经验与被动表。界面和战斗共用数值，经验为累计个人经验（含已分配的部分）。

const GameData := preload("res://scripts/game_data.gd")
const MAX_LEVEL := 10
const FIRST_COST := 10
const WAVE_XP := 20
const WAVE_GOLD := 20


static func threshold(level: int) -> float:
	## 从 1 级到当前等级的累计消耗，等于 10 + 20 + … + 10 × (level - 1)。
	return 0.5 * FIRST_COST * level * (level - 1)


static func level_from_xp(xp: float) -> int:
	# 取累计消耗公式的正根，可直接跨多级，英雄塔无需循环逐级尝试。
	return floori(0.5 + sqrt(0.25 + 2.0 * maxf(0.0, xp) / FIRST_COST))


static func passive_value(tower_id: String, level: int, hero_id: String) -> float:
	match tower_id:
		"basic_white": return 0.3 * level
		"crimson": return 0.8 + 0.2 * level
		"azure": return 0.05 + 0.02 * level
		"verdant": return 0.10 + 0.05 * level
		"violet": return 0.15 + 0.05 * level
		"amber": return 0.20 + 0.06 * level
		"spectrum": return 0.05 + 0.04 * level
		"prism": return 0.20 + 0.05 * level
		GameData.HERO_TOWER_ID:
			return 0.06 * level if hero_id == "sniper" else 0.05 * level
	return 0.0


static func passive_text(tower_id: String, level: int = 1, hero_id: String = "blades") -> String:
	var amount := passive_value(tower_id, level, hero_id)
	var percent := roundi(100.0 * amount)
	match tower_id:
		"basic_white": return "哨戒 · 潜行侦测距离 +%.1fU" % amount
		"crimson": return "余烬 · 溅射半径 +%.1fU" % amount
		"azure": return "霜缚 · 命中减速 +%d%%，持续 2 秒" % percent
		"verdant": return "绞藤 · 对半血及以下敌人增伤 %d%%" % percent
		"violet": return "引雷 · 对飞行敌人增伤 %d%%" % percent
		"amber": return "碎甲 · 对有剩余护盾的敌人增伤 %d%%" % percent
		"spectrum": return "共鸣 · 对多色敌人增伤 %d%%" % percent
		"prism": return "折射 · 弹射一次，造成 %d%% 伤害" % percent
		GameData.HERO_TOWER_ID:
			if hero_id == "sniper":
				return "鹰眼 · 对距发弹点至少 8U 的敌人增伤 %d%%" % percent
			return "旋舞 · 对距发弹点不超过 3U 的敌人增伤 %d%%" % percent
	return ""
