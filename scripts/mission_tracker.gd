extends Node
## 局内任务统计与胜利结算：累计击杀、漏怪、伤害、塔数量与经验等级，
## 胜利时按关卡任务评估并写入全局存档（含解锁新塔）。

const MissionData := preload("res://scripts/mission_data.gd")
const SaveManager := preload("res://scripts/save_manager.gd")
const Career := preload("res://scripts/career.gd")

var _host: Node
var stats: Dictionary = MissionData.default_stats()
var _awarded := false


func setup(p_host: Node, starting_lives: int) -> void:
	_host = p_host
	stats = MissionData.default_stats()
	stats["starting_lives"] = starting_lives
	_awarded = false


func on_enemy_died(_enemy: Node3D) -> void:
	stats["enemies_killed"] = int(stats["enemies_killed"]) + 1


func on_enemy_reached_end(_enemy: Node3D) -> void:
	stats["lives_lost"] = int(stats["lives_lost"]) + 1


func on_damage_dealt(amount: float) -> void:
	if amount > 0.0:
		stats["total_damage"] = float(stats["total_damage"]) + amount


func on_tower_placed(tower: Node3D) -> void:
	stats["towers_placed"] = int(stats["towers_placed"]) + 1
	var count := 0
	for t in _host._towers:
		if is_instance_valid(t):
			count += 1
	stats["peak_towers"] = maxi(int(stats["peak_towers"]), count)
	var used: Array = stats["tower_ids_used"]
	if is_instance_valid(tower) and not used.has(tower.tower_id):
		used.append(tower.tower_id)
		stats["tower_ids_used"] = used


func settle(victory: bool) -> Dictionary:
	## 胜利才写入任务与解锁；失败只返回达成预览供结算界面展示。
	stats["victory"] = victory
	stats["pressure"] = _host._save_data.pressure
	stats["tower"] = _host._bonus.tower
	var max_exp := int(stats["max_exp_level"])
	for t in _host._towers:
		if is_instance_valid(t) and t.has_method("get_exp_level"):
			max_exp = maxi(max_exp, int(t.get_exp_level()))
	stats["max_exp_level"] = max_exp
	var completed: Array = (_host._save_data.get("completed_missions", []) as Array).duplicate()
	var candidates: Array[String] = []
	for m in MissionData.missions_for_level(str(_host.level_id), _host._flow_line):
		if not completed.has(str(m["id"])) and MissionData.evaluate(m, stats):
			candidates.append(str(m["id"]))
	var new_ids: Array = []
	var new_towers: Array = []
	var career_text := ""
	if victory and not _awarded and not _host._is_custom_level:
		_awarded = true
		career_text = Career.award(_host._save_data.career, _host.level_id, _host._flow_line,
			stats.pressure, int(stats.lives_lost) == 0)
		var result := SaveManager.complete_missions(candidates, _host._save_data)
		new_ids = result.get("new_ids", [])
		new_towers = result.get("new_towers", [])
	var new_missions: Array[Dictionary] = []
	for mid in new_ids:
		new_missions.append(MissionData.get_mission(str(mid)))
	return {
		"victory": victory,
		"new_missions": new_missions,
		"new_towers": new_towers,
		"career_text": career_text,
		"degree": int(_host._bonus.get("degree", 100))
	}
