extends Node3D
## 第一人称飞行视角（参考 Minecraft 创造模式）：
## 实体本身永不旋转（rotation 恒为 0，关卡坐标与角度完全不变），
## 只旋转作为子节点的相机朝向；WASD 前后左右、空格升高、Shift 降低、滚轮调速。

var yaw := 0.0
var pitch := deg_to_rad(-35.0)
var move_speed := 260.0
var min_speed := 40.0
var max_speed := 1200.0
var rotate_sensitivity := 0.006
var base_fov := 65.0
var min_fov := 20.0
var max_fov := 100.0
var zoom := 1.0  # <1 放大，>1 缩小
var movement_bounds := AABB()  # 玩家可移动的立方体屏障（世界坐标）
var _has_movement_bounds := false

var _camera: Camera3D


func _ready() -> void:
	rotation = Vector3.ZERO
	_camera = Camera3D.new()
	_camera.name = "ViewCamera"
	_camera.fov = base_fov
	_camera.rotation_order = EulerOrder.EULER_ORDER_YXZ
	_camera.position = Vector3.ZERO
	add_child(_camera)
	_camera.make_current()
	_update_camera()


func get_camera() -> Camera3D:
	return _camera


func set_movement_bounds(bounds: AABB) -> void:
	## 设置玩家可移动的立方体屏障；size 任一轴非正时不启用限制。
	movement_bounds = bounds
	_has_movement_bounds = bounds.size.x > 0.0 and bounds.size.y > 0.0 and bounds.size.z > 0.0
	_clamp_to_bounds()


func _clamp_to_bounds() -> void:
	if not _has_movement_bounds:
		return
	position = position.clamp(movement_bounds.position, movement_bounds.end)


func set_look_at(target: Vector3) -> void:
	## 以当前位置计算朝向目标的 yaw / pitch，仅改变相机朝向。
	var direction := (target - global_position).normalized()
	if direction.length_squared() < 0.000001:
		return
	yaw = atan2(-direction.x, -direction.z)
	pitch = asin(clampf(direction.y, -1.0, 1.0))
	_update_camera()


func get_look_forward() -> Vector3:
	## 含俯仰的视线正前方（仅作参考；W / S 使用水平前向）。
	return Vector3(
		-sin(yaw) * cos(pitch),
		sin(pitch),
		-cos(yaw) * cos(pitch)
	)


func get_view_forward() -> Vector3:
	## 水平正前方（供放置预览左上角锚点判定）。
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


func get_view_right() -> Vector3:
	## 水平右方向。
	return Vector3(cos(yaw), 0.0, -sin(yaw))


func _process(delta: float) -> void:
	var move := Vector3.ZERO
	var forward := get_view_forward()  # W / S 不含俯仰角
	var right := get_view_right()
	if Input.is_key_pressed(KEY_W):
		move += forward
	if Input.is_key_pressed(KEY_S):
		move -= forward
	if Input.is_key_pressed(KEY_D):
		move += right
	if Input.is_key_pressed(KEY_A):
		move -= right
	if Input.is_key_pressed(KEY_SPACE):
		move += Vector3.UP
	if Input.is_key_pressed(KEY_SHIFT):
		move -= Vector3.UP
	if move.length_squared() <= 0.000001:
		return
	# 倍速（Engine.time_scale）只影响游戏逻辑，玩家移速按真实时间计算。
	apply_movement(move, delta / maxf(Engine.time_scale, 0.001))


func apply_movement(move: Vector3, delta: float) -> void:
	## 按方向移动并夹紧到立方体屏障内；_process 与测试共用此入口。
	if move.length_squared() <= 0.000001:
		return
	position += move.normalized() * move_speed * delta
	_clamp_to_bounds()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		yaw -= event.relative.x * rotate_sensitivity
		pitch = clamp(
			pitch - event.relative.y * rotate_sensitivity,
			deg_to_rad(-85.0),
			deg_to_rad(85.0)
		)
		_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		var mb: InputEventMouseButton = event
		var is_wheel_up: bool = mb.button_index == MOUSE_BUTTON_WHEEL_UP
		var is_wheel_down: bool = mb.button_index == MOUSE_BUTTON_WHEEL_DOWN
		if not (is_wheel_up or is_wheel_down):
			return
		# 鼠标悬停在 UI（如塔列表）上时，滚轮交给 UI 处理，不缩放镜头。
		if get_viewport().gui_get_hovered_control() != null:
			return
		var shift_held: bool = Input.is_key_pressed(KEY_SHIFT) or mb.shift_pressed
		if shift_held:
			move_speed = clampf(move_speed * (1.15 if is_wheel_up else 1.0 / 1.15), min_speed, max_speed)
		else:
			zoom = clampf(zoom * (0.9 if is_wheel_up else 1.1), 0.30, 1.6)
			_update_camera()


func _update_camera() -> void:
	## 只旋转相机自身；实体 rotation 永远为零，关卡不发生任何旋转。
	rotation = Vector3.ZERO
	if _camera != null:
		_camera.position = Vector3.ZERO
		_camera.rotation = Vector3(pitch, yaw, 0.0)
		_camera.fov = clampf(base_fov * zoom, min_fov, max_fov)
