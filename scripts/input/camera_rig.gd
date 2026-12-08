class_name CameraRig
extends Camera2D
## WASD/arrow panning, middle-mouse drag panning and mouse-wheel zoom toward the cursor,
## clamped to the map.

signal zoom_changed(z: float)

const PAN_SPEED := 1100.0
const MIN_ZOOM := 0.2
const MAX_ZOOM := 1.6

## True while the middle mouse button is held (dragging the map).
var middle_dragging := false


func _ready() -> void:
	var binds := {
		"move_up": [KEY_W, KEY_UP], "move_down": [KEY_S, KEY_DOWN],
		"move_left": [KEY_A, KEY_LEFT], "move_right": [KEY_D, KEY_RIGHT],
	}
	for action in binds:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for key in binds[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)


func _process(delta: float) -> void:
	var move := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if move != Vector2.ZERO:
		position += move * PAN_SPEED * delta / zoom.x
		clamp_to_map()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		middle_dragging = event.pressed
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and middle_dragging:
		if not (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
			middle_dragging = false  # released outside the window
			return
		# The map follows the cursor: move the camera opposite to the mouse, in world units.
		position -= event.relative / zoom.x
		clamp_to_map()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at(1.12)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at(1.0 / 1.12)


func zoom_at(f: float) -> void:
	var vp := get_viewport().get_visible_rect().size
	var off := get_viewport().get_mouse_position() - vp * 0.5
	var world := position + off / zoom.x
	var z := clampf(zoom.x * f, MIN_ZOOM, MAX_ZOOM)
	zoom = Vector2(z, z)
	position = world - off / z
	clamp_to_map()
	zoom_changed.emit(z)


func set_zoom_level(z: float) -> void:
	zoom = Vector2(z, z)
	zoom_changed.emit(z)


func clamp_to_map() -> void:
	position = position.clamp(Vector2.ZERO, Vector2(Hex.W * Hex.TILE_W + 60, Hex.H * Hex.ROW_H + 35))
