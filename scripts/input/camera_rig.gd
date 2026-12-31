class_name CameraRig
extends Camera2D
## WASD/arrow panning, middle-mouse drag panning and mouse-wheel zoom toward the cursor,
## clamped to the map. All of it is off while `input_locked` says so (Main's showcases); focus_on
## glides still run then.

signal zoom_changed(z: float)

const PAN_SPEED := 1100.0
const MIN_ZOOM := 0.2
const MAX_ZOOM := 1.6

## True while the middle mouse button is held (dragging the map).
var middle_dragging := false

var _focus_tween: Tween
## Returns true while the player may not move the camera (Main sets it to Main.input_locked).
var input_locked: Callable = func() -> bool: return false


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
	if input_locked.call():
		middle_dragging = false
		return
	var move := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if move != Vector2.ZERO:
		if focusing():
			_focus_tween.kill()
		position += move * PAN_SPEED * delta / zoom.x
		clamp_to_map()


func _unhandled_input(event: InputEvent) -> void:
	if input_locked.call():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		middle_dragging = event.pressed
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and middle_dragging:
		if not (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
			middle_dragging = false  # released outside the window
			return
		if focusing():
			_focus_tween.kill()
		# The map follows the cursor: move the camera opposite to the mouse, in world units.
		position -= event.relative / zoom.x
		clamp_to_map()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if _over_screen_ui():
			return  # the wheel over a panel or dialog (e.g. a scroll list at its end) never zooms the map
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at(1.12)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at(1.0 / 1.12)


## Whether the mouse is over screen UI: a hovered control under a CanvasLayer (the Hud, dialogs).
## World-space controls such as TownLabel (no CanvasLayer above them) don't block the zoom.
func _over_screen_ui() -> bool:
	var n: Node = get_viewport().gui_get_hovered_control()
	while n != null:
		if n is CanvasLayer:
			return true
		n = n.get_parent()
	return false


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


## Glide to world_pos (clamped to the map) over camera.focus_seconds of real time; the
## zoom stays. Keys or a middle drag during the glide take over from it.
func focus_on(world_pos: Vector2) -> void:
	if _focus_tween:
		_focus_tween.kill()
	var target := world_pos.clamp(Vector2.ZERO, map_limit())
	var secs := Config.num("camera.focus_seconds")
	if secs <= 0.0 or not is_inside_tree():
		position = target
		return
	_focus_tween = create_tween()
	_focus_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_focus_tween.set_ignore_time_scale(true)
	_focus_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_focus_tween.tween_property(self, "position", target, secs)


## True while focus_on is gliding.
func focusing() -> bool:
	return _focus_tween != null and _focus_tween.is_running()


func map_limit() -> Vector2:
	return Vector2(Hex.W * Hex.TILE_W + 60, Hex.H * Hex.ROW_H + 35)


func clamp_to_map() -> void:
	position = position.clamp(Vector2.ZERO, map_limit())
