extends Camera3D

var target := Vector3.ZERO
var distance := 600.0
var yaw := deg_to_rad(145.0)
var pitch := deg_to_rad(28.0)
var min_distance := 160.0
var max_distance := 1600.0
var rotate_sensitivity := 0.006
var pan_speed := 320.0


func _ready() -> void:
	_update_camera()


func _process(delta: float) -> void:
	var move := Vector2.ZERO
	if Input.is_key_pressed(KEY_A):
		move.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		move.x += 1.0
	if Input.is_key_pressed(KEY_W):
		move.y += 1.0
	if Input.is_key_pressed(KEY_S):
		move.y -= 1.0

	if move != Vector2.ZERO:
		move = move.normalized()
		var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var right := Vector3(cos(yaw), 0.0, -sin(yaw))
		target += (right * move.x + forward * move.y) * pan_speed * delta
		_update_camera()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			yaw -= event.relative.x * rotate_sensitivity
			pitch = clamp(
				pitch - event.relative.y * rotate_sensitivity,
				deg_to_rad(5.0),
				deg_to_rad(85.0)
			)
			_update_camera()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			distance = clamp(distance * 0.9, min_distance, max_distance)
			_update_camera()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			distance = clamp(distance * 1.1, min_distance, max_distance)
			_update_camera()


func _update_camera() -> void:
	var offset := Vector3(
		cos(pitch) * sin(yaw),
		sin(pitch),
		cos(pitch) * cos(yaw)
	) * distance
	global_position = target + offset
	look_at(target, Vector3.UP)
