extends Node
## 关卡内容：波次队列、敌人生成与生命周期、波次奖励、胜负判定与血条朝向。

const GameData := preload("res://scripts/game_data.gd")
const TowerGrowth := preload("res://scripts/tower_growth.gd")
const Enemy := preload("res://scripts/enemy.gd")
const FlowLines := preload("res://scripts/flow_lines.gd")

const U := GameData.U
const HERO_TOWER_WAVE_INTERVAL := 2  ## 与 level.gd 保持一致：每 2 波 +1 次英雄塔部署

var _host: Node
var _enemy_specs := GameData.build_enemies()
var _pending_wave_reward := 0


func setup(p_host: Node) -> void:
	_host = p_host


func on_next_wave_pressed() -> void:
	if _host._game_over or _host._wave_index >= _host._level_cfg["waves"].size() or _host._wave_active:
		return
	var cfg: Dictionary = _host._level_cfg
	var wave: Dictionary = cfg["waves"][_host._wave_index]
	_host._wave_index += 1
	_host._wave_active = true
	var reward_mul := clampf(float(_host._bonus.get("player", {}).get("wave_reward_mul", 0.0)), 0.0, 1.0)
	_pending_wave_reward = int(round(int(wave.get("reward", 0)) * (1.0 + reward_mul)))
	for group in wave["groups"]:
		_host._spawn_queue.append({
			"enemy": str(group["enemy"]),
			"remaining": int(group["count"]),
			"interval": float(group.get("interval", 0.8)),
			"timer": float(group.get("delay", 0.0))
		})
	_host._play("wave")
	_host._update_wave_button()
	_host._update_hud()
	_host._save_game()


func update(delta: float) -> void:
	_update_enemy_health_bar_facing()
	_update_spawn_queue(delta)
	_check_wave_clear()
	_check_result()


func get_enemies() -> Array[Node3D]:
	return _host._enemies

func _update_spawn_queue(delta: float) -> void:
	var index := 0
	while index < _host._spawn_queue.size():
		var task: Dictionary = _host._spawn_queue[index]
		task["timer"] = float(task["timer"]) - delta
		if float(task["timer"]) <= 0.0 and int(task["remaining"]) > 0:
			_spawn_enemy(str(task["enemy"]))
			task["remaining"] = int(task["remaining"]) - 1
			task["timer"] = float(task["interval"])
		if int(task["remaining"]) <= 0:
			_host._spawn_queue.remove_at(index)
		else:
			index += 1


func _spawn_enemy(
	enemy_id: String,
	start_distance: float = 0.0,
	path_override: Path3D = null
) -> void:
	var spec: Dictionary = (_enemy_specs.get(enemy_id, _enemy_specs["basic_white"]) as Dictionary).duplicate(true)
	var stat_mul := FlowLines.enemy_stat_multiplier(_host._flow_line, _host._wave_index)
	if stat_mul > 1.0:
		spec["max_health"] = float(spec.get("max_health", 0.0)) * stat_mul
		spec["shield"] = float(spec.get("shield", 0.0)) * stat_mul
	var enemy_path := path_override
	var air_path: Path3D = _host._world._air_path
	if enemy_path == null:
		if air_path != null and (_host._world._enemy_path == null or GameData.enemy_traits(spec).has("flying")):
			enemy_path = air_path
		elif _host._spawn_paths.is_empty():
			enemy_path = _host._world._enemy_path
		else:
			# 默认固定从三个箭头的中间一格出生。
			enemy_path = _host._spawn_paths[_host._spawn_cell_cursor % _host._spawn_paths.size()]
	var enemy := Enemy.new()
	enemy.cell_size = U
	# 分裂子体继承父路径。航线的高度已由编辑器指定，抵达末端才进家，不检查地面终点。
	enemy.on_air_route = air_path != null and enemy_path == air_path
	if not enemy.on_air_route:
		enemy.goal_areas = _host._world._goal_areas
	enemy.setup(spec, enemy_path, start_distance)
	enemy.died.connect(_on_enemy_died)
	enemy.reached_end.connect(_on_enemy_reached_end)
	enemy.split_requested.connect(_on_enemy_split_requested)
	enemy.heal_pulse.connect(_on_enemy_heal_pulse)
	_host.add_child(enemy)
	_host._enemies.append(enemy)
	_host._save.record_enemy(enemy.enemy_id, false)


func _on_enemy_died(enemy: Node3D) -> void:
	_host._enemies.erase(enemy)
	_host._change_money(int(enemy.bounty))
	_host._save.record_enemy(enemy.enemy_id, true)
	_host._mission_tracker.on_enemy_died(enemy)
	_host._play("kill")


func _on_enemy_reached_end(enemy: Node3D) -> void:
	_host._enemies.erase(enemy)
	_host._lives = maxi(0, _host._lives - 1)
	_host._mission_tracker.on_enemy_reached_end(enemy)
	_host._play("leak")
	_host._show_notice("敌人抵达终点，生命 -1")
	_host._update_hud()


func _on_enemy_split_requested(enemy_id: String, distance: float, path_node: Path3D = null) -> void:
	_spawn_enemy(enemy_id, distance, path_node)


func _on_enemy_heal_pulse(position: Vector3, radius: float, amount: float) -> void:
	for enemy in _host._enemies:
		if is_instance_valid(enemy) and enemy.get_center().distance_to(position) <= radius:
			enemy.restore_health(amount)


func _check_wave_clear() -> void:
	if not _host._wave_active or _host._game_over or _host._lives <= 0:
		return
	if _host._spawn_queue.is_empty() and _host._enemies.is_empty():
		_host._wave_active = false
		if _host._wave_index > 0 and _host._wave_index % HERO_TOWER_WAVE_INTERVAL == 0:
			_host._grant_hero_tower_charge()
		# 固定奖励独立于地图和加成，配置为零的回合以及最后一波也会发放。
		var gold := TowerGrowth.WAVE_GOLD + maxi(0, _pending_wave_reward)
		_pending_wave_reward = 0
		_host._add_shared_xp(TowerGrowth.WAVE_XP)
		_host._change_money(gold)
		_host._show_notice("波次完成，金币 +%d，可分配经验 +%d" % [gold, TowerGrowth.WAVE_XP])
		_host._play("wave")
		_host._update_wave_button()
		if _host._wave_index < _host._level_cfg["waves"].size():
			_host._save_game()


func _check_result() -> void:
	if _host._game_over:
		return
	if _host._lives <= 0:
		_finish_game("失败：生命耗尽", false)
	elif _host._wave_index >= _host._level_cfg["waves"].size() and not _host._wave_active and _host._spawn_queue.is_empty() and _host._enemies.is_empty():
		_finish_game("胜利：守住了全部波次", true)


func _finish_game(text: String, victory: bool) -> void:
	_host._game_over = true
	_host._spawn_queue.clear()
	var settlement: Dictionary = {}
	# 试玩只展示结果，不能写入正式图鉴、任务、通关记录或清除局内进度。
	if not _host._is_custom_level:
		if victory:
			_host._save.record_clear()
		if _host._mission_tracker != null:
			settlement = _host._mission_tracker.settle(victory)
		if victory:
			_host._save.clear_game_state()
	_host._ui.finish_game_ui(text, victory, settlement)
	_host._play("win" if victory else "lose")
	_host._update_wave_button()


func _update_enemy_health_bar_facing() -> void:
	## 所有敌人血条统一与相机平面平行（+X 屏幕右、+Y 屏幕上、+Z 朝向玩家）：
	## 直接使用相机基，避免按某个敌人到相机方向推导导致血条相对画面倾斜或左右颠倒。
	if _host._enemies.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var basis := camera.global_transform.basis.orthonormalized()
	for enemy in _host._enemies:
		if is_instance_valid(enemy):
			enemy.set_health_bar_facing(basis)
