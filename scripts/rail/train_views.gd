class_name TrainViews
extends Node
## Trains seen from every direction. The 2D train sprites exist from one angle only, so at
## start-up this renders the Kenney Train Kit 3D models (assets/trains/models/, one per
## sprite, same name) once, in a hidden 3D view, at FRAMES screen directions, and keeps the
## pictures in memory (nothing is written to disk). Train.face, BuildGhost and ToolIcon then
## pick the frame whose screen direction is nearest the way the train moves.
##
## Where there is no renderer (headless tests) or a model is missing, has_views() is false
## and callers fall back to the 2D sprite with Train.face's mirroring rule.

## Frames per model, at even screen angles (every 15°: hits all six hex directions and the
## vertical / 30° chord directions exactly). Frame k shows the front heading at k * 360/FRAMES
## degrees on screen (0 = east, 90 = south, y down).
const FRAMES := 24
## Camera pitch: how far the view looks down. 35° matches the angle of the 2D sprites.
const PITCH_DEG := 35.0
## Size of a model unit in frame pixels (a locomotive is 2.6 units long).
const PX_PER_UNIT := 22.0
## One frame's size; the point under the model's centre sits at GROUND in it.
const CELL := Vector2i(80, 80)
const GROUND := Vector2(40, 52)
## Sprite offset that puts that ground point on the sprite's position.
const OFFSET := Vector2(0, -12)
## Where the chimney is on the locomotive models (model units: forward, up).
const CHIMNEY := Vector2(0.75, 1.6)
const MODEL_DIR := "res://assets/trains/models/"
## Members of this group are redrawn once the frames are ready.
const LISTENERS := "train_views_listeners"

static var _frames := {}  # 2D sprite path -> Array[Texture2D]
static var baked := false
static var _baking := false


func _ready() -> void:
	if baked or _baking or DisplayServer.get_name() == "headless":
		return
	_bake.call_deferred()


## The 3D model shown instead of a 2D train sprite: same file name, in MODEL_DIR.
static func model_path(sprite_path: String) -> String:
	return MODEL_DIR + sprite_path.get_file().get_basename() + ".glb"


static func all_sprites() -> Array[String]:
	var out: Array[String] = []
	for p in Train.SPRITES + [Train.CAR_EMPTY] + Train.CAR_FULL:
		if p not in out:
			out.append(p)
	return out


static func has_views(sprite_path: String) -> bool:
	return _frames.has(sprite_path)


## Which frame shows a train heading along screen direction dir.
static func frame_index(dir: Vector2) -> int:
	return posmod(roundi(dir.angle() / (TAU / FRAMES)), FRAMES)


## The picture of sprite_path's model heading along dir, or null if not baked.
static func frame(sprite_path: String, dir: Vector2) -> Texture2D:
	var f: Array = _frames.get(sprite_path, [])
	return f[frame_index(dir)] if not f.is_empty() else null


## Model yaw (radians, about +Y; the models' front is +Z) that shows on screen heading at
## screen angle phi, given the camera pitch.
static func yaw_for(phi: float) -> float:
	return atan2(cos(phi), sin(phi) / sin(deg_to_rad(PITCH_DEG)))


## The chimney's position relative to a locomotive sprite heading along dir, in sprite
## pixels before the sprite's scale (for the smoke).
static func chimney_offset(dir: Vector2) -> Vector2:
	var th := yaw_for(TAU / FRAMES * frame_index(dir))
	var p := deg_to_rad(PITCH_DEG)
	var fwd := CHIMNEY.x
	return Vector2(fwd * sin(th), fwd * cos(th) * sin(p) - CHIMNEY.y * cos(p)) * PX_PER_UNIT + OFFSET


func _bake() -> void:
	_baking = true
	var cols := 6
	var rows := FRAMES / cols
	var vp := SubViewport.new()
	vp.size = Vector2i(CELL.x * cols, CELL.y * rows)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(vp)
	var pitch := deg_to_rad(PITCH_DEG)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = vp.size.y / PX_PER_UNIT
	cam.rotation = Vector3(-pitch, 0, 0)
	vp.add_child(cam)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -30, 0)
	vp.add_child(light)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.6
	vp.add_child(env)
	# The camera looks at the ground point of the viewport's centre. With an orthographic
	# camera every model in the grid is seen from exactly the same angle.
	cam.position = cam.basis.z * 20.0
	var centre := Vector2(vp.size) * 0.5
	for sprite_path in all_sprites():
		var mp := model_path(sprite_path)
		if not ResourceLoader.exists(mp):
			continue
		var scene: PackedScene = load(mp)
		var models: Array[Node3D] = []
		for k in FRAMES:
			var m := scene.instantiate() as Node3D
			m.rotation.y = yaw_for(TAU / FRAMES * k)
			# Ground point of cell k, from the viewport centre, in pixels (y down).
			var px := Vector2((k % cols) * CELL.x, (k / cols) * CELL.y) + GROUND - centre
			# A ground point moved by z (toward the camera) shows z * sin(pitch) lower.
			m.position = Vector3(px.x / PX_PER_UNIT, 0, px.y / PX_PER_UNIT / sin(pitch))
			vp.add_child(m)
			models.append(m)
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		for m in models:
			m.queue_free()
		if img == null or img.is_empty():
			continue
		var sheet := ImageTexture.create_from_image(img)
		var frames: Array[Texture2D] = []
		for k in FRAMES:
			var at := AtlasTexture.new()
			at.atlas = sheet
			at.region = Rect2(Vector2((k % cols) * CELL.x, (k / cols) * CELL.y), Vector2(CELL))
			frames.append(at)
		_frames[sprite_path] = frames
	vp.queue_free()
	baked = true
	_baking = false
	if is_inside_tree():
		get_tree().call_group(LISTENERS, "queue_redraw")
