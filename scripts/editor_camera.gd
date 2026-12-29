extends Camera3D
## 编辑器相机：第一人称自由飞行（《我的世界》式）与环绕俯视两种模式共用一个 Camera3D。
## 右键拖拽旋转、WASD 平移、第一人称空格/Shift 升降、环绕模式 QE 升降与滚轮缩放。
## 焦点在输入控件上时不响应键盘移动，避免与编辑操作冲突。

const U := 15.0

var first_person := true
var view_position := Vector3(3.2 * U, 14.5 * U, -2.5 * U)
var movement_bounds := AABB()
var _has_movement_bounds := false

var target := Vector3.ZERO
var yaw := -0.65
var pitch := -0.75
var distance := 900.0
var min_distance := 120.0
var max_distance := 4000.0
var pan_speed := 220.0
var base_fov := 65.0
var zoom := 1.0


func _ready() -> void:
	rotation_order = EulerOrder.EULER_ORDER_YXZ
	_update_transform()


func setup_first_person(pos: Vector3, look_target: Vector3, bounds: AABB) -> void:
	first_person = true
	view_position = pos
	movement_bounds = bounds
	_has_movement_bounds = bounds.size.x > 0.0 and bounds.size.y > 0.0 and bounds.size.z > 0.0
	_clamp_position()
	var dir := (look_target - view_position).normalized()
	if dir.length_squared() > 0.000001:
		yaw = atan2(-dir.x, -dir.z)
		pitch = asin(clampf(dir.y, -1.0, 1.0))
	_update_transform()


func setup_orbit(center: Vector3, span: float) -> void:
	first_person = false
	target = center
	distance = clampf(maxf(500.0, span * 1.45), min_distance, max_distance)
	_update_transform()


func update_transform() -> void:
	## 公开接口：外部直接调整 view_position / yaw / pitch / zoom 后手动刷新相机变换。
	_update_transform()


func _process(delta: float) -> void:
	var focus: Control = get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is SpinBox or focus is TextEdit:
		return
	if Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META):
		return  # Ctrl+S / Ctrl+Z 等组合快捷键不触发 WASD 飞行
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move += forward
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move -= forward
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move += right
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move -= right
	if first_person:
		if Input.is_key_pressed(KEY_SPACE):
			move += Vector3.UP
		if Input.is_key_pressed(KEY_SHIFT):
			move -= Vector3.UP
	else:
		if Input.is_key_pressed(KEY_E):
			move += Vector3.UP
		if Input.is_key_pressed(KEY_Q):
			move -= Vector3.UP
	if move.length_squared() > 0.000001:
		var step := move.normalized() * pan_speed * delta / maxf(Engine.time_scale, 0.001)
		if first_person:
			view_position += step
			_clamp_position()
		else:
			target += step
		_update_transform()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		yaw -= event.relative.x * 0.006
		if first_person:
			pitch = clampf(pitch - event.relative.y * 0.006, -1.52, 1.52)
		else:
			pitch = clampf(pitch - event.relative.y * 0.006, -1.52, -0.08)
		_update_transform()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var mb: InputEventMouseButton = event
		if get_viewport().gui_get_hovered_control() != null:
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			if first_person:
				zoom = clampf(zoom * 0.9, 0.4, 1.5)
			else:
				distance = maxf(min_distance, distance * 0.88)
			_update_transform()
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if first_person:
				zoom = clampf(zoom * 1.1, 0.4, 1.5)
			else:
				distance = minf(max_distance, distance * 1.14)
			_update_transform()
			get_viewport().set_input_as_handled()


func _clamp_position() -> void:
	if _has_movement_bounds:
		view_position = view_position.clamp(movement_bounds.position, movement_bounds.end)


func _update_transform() -> void:
	if first_person:
		position = view_position
		rotation = Vector3(pitch, yaw, 0.0)
		fov = clampf(base_fov * zoom, 20.0, 100.0)
	else:
		fov = base_fov
		var offset := Vector3(
			sin(yaw) * cos(pitch),
			-sin(pitch),
			cos(yaw) * cos(pitch)
		) * distance
		position = target + offset
		look_at(target, Vector3.UP)
