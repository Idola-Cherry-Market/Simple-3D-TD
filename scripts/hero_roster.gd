extends RefCounted
## 选关与局内共用的英雄资料。这里不依赖关卡或存档脚本。

const BLADES := "blades"
const SNIPER := "sniper"
const DEFAULT_ID := BLADES
const IDS := [BLADES, SNIPER]
const MAX_LEVEL := 100
const UNLOCK_LEVELS := [3, 10]

const HEROES := {
	BLADES: {
		"name": "双刀", "description": "近身双击 · 回旋斩 / 霜刃连击",
		"damage": 15.0, "interval": 0.45, "range": 5.0,
		"colors": {"white": 0.7, "red": 0.3},
		"skills": [
			{"name": "回旋斩", "cooldown": 5.0, "range": 7.0, "multiplier": 4.0},
			{"name": "霜刃连击", "cooldown": 10.0, "range": 6.0, "multiplier": 3.0}
		]
	},
	SNIPER: {
		"name": "狙击枪", "description": "远程瞬击 · 贯穿弹 / 爆破弹",
		"damage": 65.0, "interval": 1.4, "range": 28.0,
		"colors": {"white": 0.7, "yellow": 0.3},
		"skills": [
			{"name": "贯穿弹", "cooldown": 6.0, "range": 32.0, "multiplier": 1.8},
			{"name": "爆破弹", "cooldown": 12.0, "range": 28.0, "multiplier": 2.4}
		]
	}
}


static func normalize(id: String) -> String:
	return id if HEROES.has(id) else DEFAULT_ID


static func name_of(id: String) -> String:
	return HEROES[normalize(id)]["name"]


static func description(id: String) -> String:
	return HEROES[normalize(id)]["description"]
