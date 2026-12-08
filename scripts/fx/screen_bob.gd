class_name ScreenBob
extends CanvasLayer
## Screen-space "bob" when something is built: the pixels around the spot dip and spring
## back (screen_bob.gdshader). Sits on canvas layer 1, above the world and below the Hud
## (layer 2), so only the world wobbles. The full-screen rect is hidden while no pulse runs.
## Building pulses with direction BUILD (dip down first), removing with REMOVE (lift up first).

const SHADER := preload("res://scripts/fx/screen_bob.gdshader")
const MAX_PULSES := 8  # must match MAX_PULSES in the shader
const BUILD := 1.0
const REMOVE := -1.0

var _rect: ColorRect
var _mat: ShaderMaterial
var _duration := 0.45
var _pulses: Array[Dictionary] = []  # {pos: world Vector2, age: float, dir: BUILD|REMOVE}


func _ready() -> void:
	layer = 1
	process_mode = Node.PROCESS_MODE_ALWAYS  # finish a pulse even if the year dialog pauses
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	var d = RenderingServer.shader_get_parameter_default(SHADER.get_rid(), "duration")
	if d != null:
		_duration = float(d)
	_rect = ColorRect.new()
	_rect.name = "ScreenBob"
	_rect.material = _mat
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.visible = false
	add_child(_rect)


## Start a bob centred on a world position; direction is BUILD or REMOVE.
## The oldest pulse makes way past MAX_PULSES.
func pulse(world_pos: Vector2, direction := BUILD) -> void:
	if _pulses.size() >= MAX_PULSES:
		_pulses.pop_front()
	_pulses.append({"pos": world_pos, "age": 0.0, "dir": direction})
	_upload()


## Directions of the running pulses, oldest first (tests).
func pulse_directions() -> Array[float]:
	var out: Array[float] = []
	for p in _pulses:
		out.append(p["dir"])
	return out


func active_pulses() -> int:
	return _pulses.size()


func is_active() -> bool:
	return _rect.visible


func _process(delta: float) -> void:
	if _pulses.is_empty():
		return
	for p in _pulses:
		p["age"] += delta
	_pulses = _pulses.filter(func(p): return p["age"] < _duration)
	_upload()


func _upload() -> void:
	_rect.visible = not _pulses.is_empty()
	if _pulses.is_empty():
		return
	var xf := get_viewport().get_canvas_transform()
	var pos := PackedVector2Array()
	var age := PackedFloat32Array()
	var dir := PackedFloat32Array()
	pos.resize(MAX_PULSES)
	age.resize(MAX_PULSES)
	dir.resize(MAX_PULSES)
	for i in _pulses.size():
		pos[i] = xf * (_pulses[i]["pos"] as Vector2)
		age[i] = _pulses[i]["age"]
		dir[i] = _pulses[i]["dir"]
	_mat.set_shader_parameter("pulse_pos", pos)
	_mat.set_shader_parameter("pulse_age", age)
	_mat.set_shader_parameter("pulse_dir", dir)
	_mat.set_shader_parameter("pulse_count", _pulses.size())
	_mat.set_shader_parameter("zoom", xf.get_scale().x)
