class_name Train
extends Node2D
## A train running a TrainLine: it loops the line's waypoints A -> B -> C -> A. A waypoint on a
## station is a stop (the train brakes, unloads for train.unload_seconds, then loads for
## train.load_seconds, using the stop's pick-up and drop-off lists, which live in the line);
## any other waypoint is a pass-through point (no braking, no cargo).
## Cargo handling happens in Logistics; this script moves and animates the train.
## Congestion (one train per tile, junction reservations, passing) is decided by Traffic
## (world.traffic); see _pick_next for detours and when a blocked train passes through another.

## UNLOADING then LOADING at a station stop. WAITING: holding on a tile because the next tile is
## held or reserved by another train (see Traffic). COLLIDED (train.passthrough false only): stopped
## nose to nose with another train in a wait cycle; after train.collision_pause_seconds it backs off
## the way it came (_start_back_off).
enum State { IDLE, MOVING, UNLOADING, LOADING, NO_ROUTE, WAITING, COLLIDED }
const PICKUP := TrainLine.PICKUP
const DROPOFF := TrainLine.DROPOFF
const NO_CELL := Vector2i(-1, -1)

const CARRIAGE_GAP := 42.0   # distance along the track between cars (2D fallback, screen px)
# Model lengths along their forward axis (model units), from the .glb position-accessor
# bounds in assets/trains/models/: carriages 2.7, locomotives 2.4-2.8 (largest used).
const CAR_MODEL_LEN := 2.7
const LOCO_MODEL_LEN := 2.8
const MODEL_GAP_MARGIN := 4.0   # ground px between model ends
const TRAIL_STEP := 4.0
const PASS_LOOKAHEAD_TILES := 4   # plan tiles past the next tile in upcoming_tiles (pass pairs, head-on check)

var world  # Main: provides network, logistics, traffic, stations, train_conflict_distance()
var number := 0
var cell: Vector2i            # last tile reached
var next_cell := NO_CELL
var progress := 0.0
var speed := 0.0
## The line this train runs (its waypoints and stops are read from it).
var line: TrainLine
## Index of the waypoint the train is heading for (or working at).
var stop_index := 0
## The line's stops: [{station, pickup, dropoff}], one per waypoint.
var stops: Array[Dictionary]:
	get:
		return line.stops if line else []
var cargo: Array = []         # lots, see Cargo
## Total units the train can carry: carriages * capacity_per_carriage (each resource aboard
## has its own carriage, so one resource fills at most capacity_per_carriage; see space_for).
var capacity: int:
	get:
		return Config.integer("train.carriages") * Config.integer("train.capacity_per_carriage")
var state := State.IDLE
var selected := false:
	set(v):
		selected = v
		queue_redraw()

var _max_speed := 260.0
var _accel := 180.0
var _brake := 300.0
var _load_time := 1.0
var _unload_time := 1.0
var _wait := 0.0
var _steps: Array = []  # goods (carriages) still to unload or load at this stop, in order
var _tiles_left := 0
var _plan: Array[Vector2i] = []        # path from `cell` to the current stop, set by _pick_next
var _route: Array[Vector2i] = []       # this leg's planned path (see _leg_path)
var _route_stop := -1                  # stop_index, network version, line and waypoint it was planned for
var _route_version := -1
var _route_line: TrainLine
var _route_wp := NO_CELL
var _prev_cell := NO_CELL              # the tile we were on before `cell`
var _corner_curve: Array = []          # [[angle degrees, speed factor], ...] sorted by angle
var _lookahead := 2                    # tiles of the plan checked for corners
var _terrain_factor := {}              # GameData.Terrain value -> speed factor
var _waiting_on: Train                 # the train a WAITING train waits for
var _split_wait_tile := NO_CELL       # all station tiles held, we wait on the split for this one
var _far_pick := NO_CELL              # platform _target_cell picked for stop _far_pick_stop (prefer_far_platform)
var _far_pick_stop := -1
var _conflict_with: Train              # the train conflict_distance found nearest (passing)
var _blocked_for := 0.0                # game seconds spent WAITING for the current block
var _detour_cd := 0.0                  # game seconds until the next detour search while waiting
var _shared_wait := false              # waiting at the entry of a two-way stretch (_two_way_blocker)
var _block_wait := false               # waiting for a block ahead (passthrough off, _block_chain)
var _back_from: Train                  # backing off after a collision with this train (_start_back_off)
var _back_path: Array[Vector2i] = []   # the tiles we back over, ending at the tile we stop on
var _history: Array[Vector2i] = []     # recent tiles we drove over, oldest first (the way we came)
var _stuck_for := 0.0                  # game seconds NO_ROUTE / IDLE without moving (stuck for good)
var _collided_with: Train              # the train we collided with (State.COLLIDED, see _collide)
var _collide_t := 0.0                  # game seconds since that collision
var _adapting := false                 # adapt window after a feasible line edit (begin_adapt)
var _adapt_left := 0.0                 # game seconds left of it
var _turning := false                  # extra turnaround time is being served (status text)
var _turned := false                   # the turnaround for this stop is already done
var _anim_t := 0.0
var _bob_tween: Tween
var _car_tweens: Array[Tween] = []
var _body: Node2D
var _sprite: Sprite2D
var _num_label: Label
var _smoke: CPUParticles2D
var _cars: Array[Sprite2D] = []
var _loaded_cars := 0                  # carriages drawn: one per kind of cargo aboard
var _trail := PackedVector2Array()  # recent positions, newest first
var _heading := Vector2.ZERO
var _badge: Node2D           # small icons above the train showing its cargo
var _off_line_tinted := false  # the locomotive and carriages carry ui.train_off_line_tint (see _update_off_line_tint)
var _badge_key := ""
var _badge_glows := false      # a tier 2+ good is on the badge: redraw every frame (halo pulse)
var _badge_tex := {}          # res -> icon texture (see _badge_texture)

const SPRITES := [
	"res://assets/trains/train-locomotive-b.png",
	"res://assets/trains/train-locomotive-a.png",
	"res://assets/trains/train-locomotive-c.png",
	"res://assets/trains/train-diesel-a.png",
]
const SPRITE_SCALE := 1.1
const SPRITE_OFFSET := Vector2(0, -14)
const CAR_EMPTY := "res://assets/trains/train-carriage-flatbed.png"
const CAR_FULL := [
	"res://assets/trains/train-carriage-container-red.png",
	"res://assets/trains/train-carriage-container-blue.png",
	"res://assets/trains/train-carriage-container-green.png",
	"res://assets/trains/train-carriage-box.png",
]


func _ready() -> void:
	_max_speed = Config.num("train.max_speed")
	_accel = Config.num("train.acceleration")
	_brake = Config.num("train.braking")
	_load_time = Config.num("train.load_seconds")
	_unload_time = Config.num("train.unload_seconds")
	_lookahead = Config.integer("train.corner_lookahead_tiles")
	_build_speed_tables()
	position = world.network.anchor(cell)
	_trail.append(position)
	_history = [cell] as Array[Vector2i]
	for i in Config.integer("train.carriages"):
		var car := Sprite2D.new()
		set_art(car, CAR_EMPTY)
		car.top_level = true
		car.offset = Vector2(0, -12)
		car.position = position
		add_child(car)
		_cars.append(car)
	_make_smoke()
	_body = Node2D.new()
	_body.z_index = 1
	add_child(_body)
	_sprite = Sprite2D.new()
	set_art(_sprite, SPRITES[(number - 1) % SPRITES.size()])
	_sprite.scale = Vector2.ONE * SPRITE_SCALE
	_sprite.offset = SPRITE_OFFSET
	_body.add_child(_sprite)
	_num_label = Label.new()
	_num_label.text = str(number)
	_num_label.add_theme_font_size_override("font_size", UiKit.size(14))
	_num_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_num_label.add_theme_constant_override("outline_size", 5)
	_num_label.position = Vector2(-6, -62)
	_num_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_num_label)
	_badge = Node2D.new()
	_badge.z_index = 2
	_badge.position = Vector2(0, -86)
	_badge.draw.connect(_draw_badge)
	add_child(_badge)
	update_cars()


func _make_smoke() -> void:
	_smoke = CPUParticles2D.new()
	_smoke.texture = load("res://assets/fx/puff.png")
	_smoke.local_coords = false
	_smoke.amount = 10
	_smoke.lifetime = 1.4
	_smoke.emitting = false
	_smoke.direction = Vector2(0, -1)
	_smoke.spread = 20.0
	_smoke.gravity = Vector2(0, -25)
	_smoke.initial_velocity_min = 20.0
	_smoke.initial_velocity_max = 35.0
	_smoke.scale_amount_min = 0.07
	_smoke.scale_amount_max = 0.1
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.6))
	grow.add_point(Vector2(1, 1.6))
	_smoke.scale_amount_curve = grow
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0.75))
	fade.set_color(1, Color(0.85, 0.85, 0.85, 0.0))
	_smoke.color_ramp = fade
	add_child(_smoke)


func _draw() -> void:
	if selected:
		draw_arc(Vector2(0, -10), 36, 0, TAU, 32, Color(1, 0.9, 0.2), 4.0)


# ---------------------------------------------------------------- orders

func cargo_count() -> int:
	return Cargo.total(cargo)


## Units of one resource a train can hold (one carriage's worth).
func capacity_per_carriage() -> int:
	return Config.integer("train.capacity_per_carriage")


## The resources aboard (units > 0), in the order they were loaded.
func cargo_types() -> Array:
	var out := []
	for lot in cargo:
		if lot["n"] > 0 and lot["res"] not in out:
			out.append(lot["res"])
	return out


## How many more units of resource r fit: 0 if r isn't aboard and train.max_cargo_types other
## kinds already are, else capacity_per_carriage minus what of r is aboard.
func space_for(r: int) -> int:
	var aboard := Cargo.total(cargo, r)
	if aboard == 0 and cargo_types().size() >= Config.integer("train.max_cargo_types"):
		return 0
	return maxi(capacity_per_carriage() - aboard, 0)


## A station tile was bulldozed: nobody holds or reserves cell c any more (see Traffic.forget).
func forget_cell(c: Vector2i) -> void:
	if _traffic():
		_traffic().forget(c)


## Resources the line's stop i picks up / drops off right now (kind is PICKUP or DROPOFF).
func stop_resources(i: int, kind: String) -> Array:
	return line.stop_resources(i, kind)


## The station of the waypoint the train is heading for or working at (null: plain track).
func current_station() -> Station:
	return stops[stop_index]["station"] if stop_index < stops.size() else null


func status_text() -> String:
	var st := current_station()
	var where := st.display_name if st else "waypoint %d" % (stop_index + 1)
	if line == null or stops.size() < 2:
		return "Idle"
	match state:
		State.UNLOADING:
			return "Unloading at %s" % where
		State.LOADING:
			return "Turning around" if _turning else "Loading at %s" % where
		State.WAITING:
			if not is_instance_valid(_waiting_on):
				return "Waiting for track"
			if is_instance_valid(_back_from):
				return "Backing off after collision with train %d" % _back_from.number
			if _block_wait:
				return "Waiting for train %d (track ahead occupied)" % _waiting_on.number
			return "Waiting for train %d%s" % [_waiting_on.number, " (shared track)" if _shared_wait else ""]
		State.COLLIDED:
			if not is_instance_valid(_collided_with):
				return "Collided!"
			return "Collided with train %d" % _collided_with.number
		State.NO_ROUTE:
			return "No route to %s!" % where
		State.IDLE:
			return "Idle"
		_:
			if is_instance_valid(_back_from):
				return "Backing off after collision with train %d" % _back_from.number
			return "Rejoining line" if is_off_line() else "Heading to %s" % where


## Whether the train stands on a cell its line doesn't cover (e.g. the line was redrawn away from
## it); it then drives back onto the line over any track (see _find).
func is_off_line() -> bool:
	return line != null and not line.covered_cells(world.network).has(cell)


## Tint the locomotive and carriages with config ui.train_off_line_tint while off the line, and
## clear it once back on a line cell. The badge keeps its colour. Sets modulate only on a change.
func _update_off_line_tint() -> void:
	var off := is_off_line()
	if off == _off_line_tinted:
		return
	_off_line_tinted = off
	var col := Color(str(Config.value("ui.train_off_line_tint"))) if off else Color.WHITE
	_sprite.modulate = col
	for car in _cars:
		car.modulate = col


# ---------------------------------------------------------------- movement

func _process(real_delta: float) -> void:
	# Game time (scaled by the speed bar, 0 while paused); see Main.sim_delta.
	var delta: float = world.sim_delta(real_delta)
	_smoke.speed_scale = maxf(world.speed, 0.001)
	if _adapting:
		_adapt_left -= delta
		if _adapt_left <= 0.0:
			_adapting = false
	match state:
		State.UNLOADING:
			speed = 0.0
			_wait -= delta
			if _wait <= 0.0 and not _next_unload_step():
				# Every carriage unloaded: load carriage by carriage.
				state = State.LOADING
				_steps = _load_steps()
				_wait = 0.0
				_next_load_step()
		State.LOADING:
			speed = 0.0
			_wait -= delta
			if _wait <= 0.0 and _next_load_step():
				pass  # another carriage loaded: wait train.load_seconds for it
			elif _wait <= 0.0:
				if not _turned and _needs_turnaround():
					# Leaving back the way we came: spend extra time reversing (station stays held).
					_turned = true
					_turning = true
					_wait = Config.num("train.turnaround_seconds")
				else:
					_turning = false
					_advance_stop()
					state = State.MOVING
					_whistle()
		State.WAITING:
			speed = 0.0
			if delta > 0.0:
				# Look again every frame (detour searches are throttled by _detour_cd);
				# _pick_next sets WAITING again while we are still blocked.
				_blocked_for += delta
				_detour_cd -= delta
				state = State.MOVING
				_pick_next()
		State.COLLIDED:
			speed = 0.0
			if delta > 0.0:
				_update_collision(delta)
		State.NO_ROUTE:
			speed = 0.0
			_stuck_for += delta
			_wait -= delta
			if _wait <= 0.0:
				state = State.MOVING
		State.MOVING:
			_move(delta)
		State.IDLE:
			speed = 0.0
			_stuck_for += delta
			# Still stands on its tile (Traffic keeps it held); it just waits for nobody.
			if _traffic():
				_traffic().clear_waiting(self)
			_waiting_on = null
			_shared_wait = false
			_block_wait = false
			_collided_with = null
			_back_from = null
	_animate(delta)
	_refresh_badge()
	_update_off_line_tint()


## Real time (ms) of the last whistle of any train (audio.whistle_cooldown_seconds between them).
static var _last_whistle_ms := -1000000


## Leaving a station stop: whistle (sfx "whistle"), only when the game runs, this train is on
## screen (inside the camera's visible rect) and no train whistled in the last
## audio.whistle_cooldown_seconds of real time.
func _whistle() -> void:
	if world == null or world.sfx == null or world.is_sim_paused() or not is_inside_tree():
		return
	var now := Time.get_ticks_msec()
	if now - _last_whistle_ms < int(Config.num("audio.whistle_cooldown_seconds") * 1000.0):
		return
	var vp := get_viewport()
	var view := vp.get_canvas_transform().affine_inverse() * vp.get_visible_rect()
	if not view.has_point(global_position):
		return
	_last_whistle_ms = now
	world.sfx.play_burst("whistle", Config.num("audio.whistle_start"), Config.num("audio.whistle_seconds"),
		Config.num("audio.whistle_fade_seconds"), Config.num("audio.whistle_pitch"),
		Config.num("audio.whistle_fade_in_seconds"))


func _advance_stop() -> void:
	_far_pick = NO_CELL
	_far_pick_stop = -1
	if not stops.is_empty():
		stop_index = (stop_index + 1) % stops.size()


func _exit_tree() -> void:
	_release_all()


# ---------------------------------------------------------------- occupancy (see Traffic)

func _traffic() -> Traffic:
	if world == null or not is_instance_valid(world) or not is_instance_valid(world.traffic):
		return null
	return world.traffic


## Another train holds or reserved tile c right now (and isn't passing us).
func _tile_busy(c: Vector2i) -> bool:
	return _traffic() != null and _traffic().blocker(self, c) != null


func _release_all() -> void:
	if _traffic():
		_traffic().release(self)


## Whether tile c lies ahead of us on the current plan (from our tile on), or is the tile we enter.
## Traffic keeps a junction reservation only while this holds (or we are on the tile).
func upcoming(c: Vector2i) -> bool:
	if c == next_cell:
		return true
	var i := _plan.find(cell)
	return i >= 0 and _plan.find(c, i) >= 0


## Whether tile c is still ahead of us: upcoming(c), or (while we wait and have no plan) on our
## route after our tile. Traffic keeps a block reservation while this holds for its entry tile.
func heads_for(c: Vector2i) -> bool:
	if upcoming(c):
		return true
	if not _plan.is_empty():
		return false
	var i := _route.find(cell)
	return i >= 0 and _route.find(c, i) >= 0


## Whether any of `tiles` (cell -> anything) is still ahead of us (heads_for).
func heads_for_any(tiles: Dictionary) -> bool:
	for c in tiles:
		if heads_for(c):
			return true
	return false


## The train we collided with while COLLIDED (see _collide), else null.
func collided_with() -> Train:
	return _collided_with if state == State.COLLIDED and is_instance_valid(_collided_with) else null


## The tiles ahead of this train, in driving order: its tile, the tile it enters (heading()), then
## up to `n` more tiles of its plan (or of its route while it waits). Used to keep pass pairs
## alive (Traffic.update) and by _head_on.
func upcoming_tiles(n := PASS_LOOKAHEAD_TILES) -> Array[Vector2i]:
	var out: Array[Vector2i] = [cell]
	var h := heading()
	if h != NO_CELL:
		out.append(h)
	var src: Array[Vector2i] = _plan if not _plan.is_empty() and _plan[0] == cell else _route
	var i := src.find(cell)
	if i >= 0:
		for j in range(i + 1, mini(src.size(), i + 2 + n)):
			if not out.has(src[j]):
				out.append(src[j])
	return out


## The tile this train is about to move to: next_cell, or the next tile of its route while it
## waits; NO_CELL when it isn't going anywhere yet (working at a stop, idle).
func heading() -> Vector2i:
	if next_cell != NO_CELL:
		return next_cell
	if state != State.WAITING and state != State.COLLIDED:
		return NO_CELL
	var i := _route.find(cell)
	return _route[i + 1] if i >= 0 and i + 1 < _route.size() else NO_CELL


## Whether the train is at its current stop: on a tile of the stop's station, or on the waypoint.
func _at_stop(idx: int) -> bool:
	var st: Station = stops[idx]["station"]
	if st == null or _same_station_leg(idx):
		return cell == line.waypoints[idx]  # a plain waypoint, or exactly this platform (same-station leg)
	return st.has_tile(cell)


## Whether the leg into stop idx runs between two different platforms of one station (the stop
## before it is the same station on another cell, v0.2.10): the train then drives to stop idx's own
## platform instead of any free one (_target_cell, _at_stop).
func _same_station_leg(idx: int) -> bool:
	if line == null or stops.size() < 2 or idx < 0 or idx >= stops.size():
		return false
	var st: Station = stops[idx]["station"]
	var prev := (idx - 1 + stops.size()) % stops.size()
	return st != null and stops[prev]["station"] == st and line.waypoints[prev] != line.waypoints[idx]


## The cells this train may plan over: its line's routes (TrainLine.covered_cells).
func _allowed() -> Dictionary:
	return line.covered_cells(world.network) if line else {}


## Fastest route from a to b over the line's cells (see _allowed). A train that stands off its
## line (e.g. the line was redrawn) may use any track to get back onto it. `avoid`: see
## TrackNetwork.find_path (detours stay on the line).
func _find(a: Vector2i, b: Vector2i, avoid := {}) -> Array[Vector2i]:
	var net: TrackNetwork = world.network
	var allowed := _allowed()  # first: also brings line.covered_key up to date
	var p: Array[Vector2i] = net.find_path(a, b, avoid, allowed, line.covered_key if line else 0)
	if p.is_empty() and avoid.is_empty() and not allowed.has(a):
		p = net.find_path(a, b)
	return p


## Where to head for waypoint idx: the waypoint's cell, or for a station the free tile on the
## line's routes (covered_cells) with the longest path (station.prefer_far_platform; false: the
## nearest), so platforms in a row fill from the far end. A tile is free when no other train holds it
## nor (far mode) another platform of the station on the way to it. If all are held: the split cell, the last
## cell the routes to all of them share, so the train waits there rather than on one branch (the
## nearest tile itself when we already stand on the split or past it). NO_CELL: no route.
func _target_cell(idx: int, from: Vector2i) -> Vector2i:
	var st: Station = stops[idx]["station"]
	if st == null:
		return line.waypoints[idx]
	if _same_station_leg(idx):
		_split_wait_tile = NO_CELL
		return line.waypoints[idx]  # this platform exactly (platform -> platform in one station)
	var best := NO_CELL
	var best_free := false
	var best_len := 1 << 30
	var best_key := 0.0
	var common: Array[Vector2i] = []
	var any := false
	var allowed := _allowed()
	var far: bool = Config.value("station.prefer_far_platform") == true
	var keep_far := false  # the platform picked earlier for this stop is still free: stay with it
	for tc in st.tiles:
		# Only tiles the line's routes reach (TrainLine drops branches to far tiles of the station,
		# station.branch_max_extra); the waypoint tile is always covered.
		if line and not allowed.has(tc) and tc != line.waypoints[idx]:
			continue
		var p: Array[Vector2i] = _find(from, tc)
		if p.is_empty():
			continue
		if not any:
			common = p.duplicate()
			any = true
		else:
			var k := 0
			while k < common.size() and k < p.size() and common[k] == p[k]:
				k += 1
			common.resize(k)
		var free := not _tile_busy(tc)
		if far and free:
			# A platform only counts as free if no other platform of this station on the way to it is taken.
			for c in p:
				if c != tc and c != from and st.has_tile(c) and _tile_busy(c):
					free = false
					break
		if far and free and tc == _far_pick and _far_pick_stop == idx:
			keep_far = true
		# Among free platforms: the furthest (station.prefer_far_platform; ties: the one further away
		# in a straight line) or the nearest; among held ones always the nearest (where we wait).
		var key := p.size() + 0.001 * Hex.center(tc).distance_to(Hex.center(from))
		var better := key > best_key if far and free else p.size() < best_len
		if best == NO_CELL or (free and not best_free) or (free == best_free and better):
			best = tc
			best_free = free
			best_len = p.size()
			best_key = key
	if far:
		# Once picked, a free platform stays the target while we drive to it (path lengths change on
		# the way, which must not make us switch); a held one is picked afresh.
		if keep_far:
			best = _far_pick
			best_free = true
		_far_pick = best if best_free else NO_CELL
		_far_pick_stop = idx
	_split_wait_tile = NO_CELL
	# With blocks (passthrough off) we head for the held tile itself: its block can't be reserved, so
	# we wait before the junction instead of on the split.
	if best != NO_CELL and not best_free and not common.is_empty() and not st.has_tile(common.back()) \
			and _passthrough():
		if common.size() == 1:
			_split_wait_tile = best  # we are on the split: wait here for that tile (see _pick_next)
		return common.back()
	return best


## Whether leaving the current stop for the next waypoint means going back the way we came.
func _needs_turnaround() -> bool:
	if stops.size() < 2 or _prev_cell == NO_CELL:
		return false
	var nxt := (stop_index + 1) % stops.size()
	var target := _target_cell(nxt, cell)
	if target == NO_CELL or target == cell:
		return false
	var path := _find(cell, target)
	return path.size() >= 2 and path[1] == _prev_cell


func _move(delta: float) -> void:
	if line == null or stops.is_empty():
		state = State.IDLE
		return
	if next_cell == NO_CELL and not _pick_next():
		return
	if not world.network.has_edge(cell, next_cell):
		# Track was removed ahead of us; re-plan from the tile we're on.
		next_cell = NO_CELL
		position = world.network.anchor(cell)
		return
	var seg := _segment_length(cell, next_cell)
	# Top speed here: slower over sand, marsh, rivers... (the slower of this and the next tile),
	# and eased down ahead of corners.
	var target_speed := minf(_max_speed * minf(_terrain_speed(cell), _terrain_speed(next_cell)), _corner_limit(seg))
	if stops[stop_index]["station"] != null:
		# Brake so we come to rest exactly at the stop (plain waypoints are rolled through).
		var dist_left := (_tiles_left - progress) * seg
		target_speed = minf(target_speed, sqrt(2.0 * _brake * maxf(dist_left, 0.0)) + 25.0)
	if _plan.size() > 2 and _plan[0] == cell and _plan[1] == next_cell and _traffic():
		# The tile after next is held by another train, or it starts a junction cluster we can't
		# reserve yet (a free one is reserved right here), or (blocks) a block we would have to
		# reserve from the next tile is taken: be ready to stop at the end of this segment.
		# Blocks: check the chain first; try_enter reserves a free junction cluster, which we must
		# only do when the blocks past it are free too (else we would hold a junction we can't leave).
		var ahead: Train = _chain_blocker(_plan, 1)
		if ahead == null:
			ahead = _traffic().try_enter(self, _plan, 2)
		if ahead != null:
			var stop_v := sqrt(2.0 * _brake * (1.0 - progress) * seg) + 25.0
			if not _passthrough() and ahead.state == State.MOVING and ahead.speed > 1.0 \
					and ahead._heading.dot(_heading) > 0.0:
				# A leader driving on the same way (one-way track): match its speed and keep about
				# a tile between our locomotive and its last carriage instead of stopping.
				var pts := ahead.car_points()
				var gap := _gdist(position, pts[pts.size() - 1]) - Hex.TILE_W
				stop_v = maxf(stop_v, ahead.speed + gap * 1.5)
			target_speed = minf(target_speed, stop_v)
	# Slow down to pass through a train we may pass (see Traffic.allow_pass); start braking early
	# enough to be at passing speed by the time it is within passing distance. Two trains heading
	# at each other close the gap twice as fast, hence the factor of 2.
	var pass_speed := _max_speed * Config.num("train.passing_speed_factor")
	# Once a pass starts, both trains keep passing speed for at least train.passing_min_seconds
	# (Traffic.begin_pass_slow), even if they clear each other sooner.
	# The distance is measured along our path, and only to a pass partner already on our next tiles
	# (conflict_distance), so trains on separate track never slow each other.
	var slow_zone := Config.num("train.passing_distance") + 2.0 * (speed * speed - pass_speed * pass_speed) / (2.0 * _brake) + 8.0
	var near: bool = world.train_conflict_distance(self) < maxf(slow_zone, Config.num("train.passing_distance"))
	var traffic := _traffic()
	if near or (traffic and traffic.pass_slow(self)):
		target_speed = minf(target_speed, pass_speed)
	# Forced on into a train still working its station (it leaves toward us when done): stop just
	# short of it, out on the track; it sets off and the crash happens there, not in its station.
	var fpw: Train = traffic.forced_partner(self) if traffic != null and not _passthrough() else null
	if fpw != null and (fpw.state == State.UNLOADING or fpw.state == State.LOADING):
		var nd := INF
		for q in fpw.car_points():
			nd = minf(nd, _gdist(position, q))
		var free_d := nd - Config.num("train.collision_contact_distance") - Hex.TILE_W * 0.5
		target_speed = minf(target_speed, sqrt(2.0 * _brake * maxf(free_d, 0.0)))
	if speed < target_speed:
		speed = minf(target_speed, speed + _accel * delta)
	else:
		speed = maxf(target_speed, speed - _brake * delta)
	var step := speed * delta
	# Forced on into a deadlocked train (Traffic.force_pair): drive at it until our locomotive is
	# train.collision_contact_distance from its nearest part, then both stop (_collide).
	var partner: Train = traffic.forced_partner(self) if traffic != null and not _passthrough() else null
	if partner != null and traffic.soft_forced(self, partner):
		partner = null  # adapt window: we pass through it slowly (conflict_distance), no collision
	if partner != null and _approaching(partner):
		# Nose to the partner's nearest part: its locomotive head-on, a carriage on a side or rear hit.
		var nearest := INF
		for q in partner.car_points():
			nearest = minf(nearest, _gdist(position, q))
		var room := nearest - Config.num("train.collision_contact_distance")
		if room <= 1.0:
			_collide(partner)
			return
		step = minf(step, room * (0.5 if partner.speed > 1.0 else 1.0))
	while step > 0.0:
		var seg_len := _segment_length(cell, next_cell)
		var room := (1.0 - progress) * seg_len
		if step < room:
			progress += step / seg_len
			position = _segment_point(cell, next_cell, progress)
			break
		# Reached the next tile; carry leftover movement into the following segment.
		step -= room
		_prev_cell = cell
		cell = next_cell
		next_cell = NO_CELL
		progress = 0.0
		position = world.network.anchor(cell)
		world.network.bob_tile(cell)  # the tile dips under the train and springs back
		_note_history(cell)
		if not _pick_next():
			break


## The path from tile a to its neighbour b, matching how the rails are drawn: from a's
## anchor to the shared edge midpoint, then to b's anchor (anchors are the tile centre,
## or the middle of a straight chord; see TrackTile.is_chord).
func _segment(a: Vector2i, b: Vector2i) -> PackedVector2Array:
	var net: TrackNetwork = world.network
	return PackedVector2Array([net.anchor(a), TrackNetwork.edge_mid(a, b), net.anchor(b)])


func _segment_length(a: Vector2i, b: Vector2i) -> float:
	var p := _segment(a, b)
	return p[0].distance_to(p[1]) + p[1].distance_to(p[2])


## Point at fraction t (0..1, by distance) along the a -> b path; also sets _heading.
func _segment_point(a: Vector2i, b: Vector2i, t: float) -> Vector2:
	var p := _segment(a, b)
	var l1 := p[0].distance_to(p[1])
	var l2 := p[1].distance_to(p[2])
	var d := t * (l1 + l2)
	if d <= l1 and l1 > 0.0:
		_heading = p[1] - p[0]
		return p[0].lerp(p[1], d / l1)
	_heading = p[2] - p[1]
	return p[1].lerp(p[2], clampf((d - l1) / maxf(l2, 0.001), 0.0, 1.0))


## Choose the next tile toward the current stop. Returns false if we arrived, have no route or
## must wait. One train per tile (Traffic): when the next tile (or the route through a junction
## cluster) is taken by train b:
## 1. a detour that avoids every held tile, at most train.detour_factor × as long, is taken
##    (not when b just runs ahead of us the same way: followers queue);
## 2. otherwise we wait (WAITING) and look again every frame. We pass through b slowly
##    (Traffic.allow_pass, slowed by conflict_distance) only when waiting can never resolve it
##    (_should_pass): a deadlock (trains waiting on each other in a cycle, e.g. two trains meeting
##    head-on on single track; a follower only when the whole cycle is followers), or b stuck for
##    good (NO_ROUTE / IDLE) after train.block_timeout seconds. A blocker that can still move is
##    always waited for.
## A train waiting to work a station tile another train holds never times out (it queues).
## With train.passthrough false (v0.2.9) nobody passes: before try_enter, every block up to our next
## safe stop must be free (_block_chain; else we wait where we are, "track ahead occupied"), detours
## must pass the same check, and a lasting wait cycle (or a blocker stuck for good) forces a pair of
## trains on (_try_force): they drive into each other and collide out on the track (_move, _collide).
## Backing off after a collision: _start_back_off. A line edit re-plans at once: line_changed.
func _pick_next() -> bool:
	var traffic := _traffic()
	if _back_from != null:
		var i := _back_path.find(cell)
		if i < 0 or i >= _back_path.size() - 1 or not world.network.has_edge(cell, _back_path[i + 1]):
			_end_back_off()  # backed off far enough: turn round and carry on (below)
		else:
			var nxt := _back_path[i + 1]
			var bh: Train = traffic.blocker(self, nxt) if traffic else null
			if bh != null and bh != _back_from and not _wait_cycle(bh).is_empty():
				# A third train behind us waits (directly or through others) for us: we can never back
				# off further. Stop backing off here and carry on under the normal rules (below), which
				# force the wait cycle.
				_end_back_off()
			elif bh != null and bh != _back_from:
				# A third train behind us: wait for it (never drive into it).
				state = State.WAITING
				speed = 0.0
				_waiting_on = bh
				_plan = _back_path.slice(i)
				if traffic:
					traffic.set_waiting(self, bh)
				return false
			else:
				if traffic:
					traffic.claim(self, nxt)
					traffic.clear_waiting(self)
					if not _passthrough():
						traffic.reserve(self, traffic.block_id(nxt), nxt)
				state = State.MOVING
				_plan = _back_path.slice(i)
				next_cell = nxt
				_tiles_left = _back_path.size() - 1 - i
				_waiting_on = null
				_straighten_trail_for(next_cell)
				return true
	for guard in stops.size() + 1:
		if stop_index >= stops.size():
			stop_index = 0
		if _at_stop(stop_index):
			if stops[stop_index]["station"] != null:
				var holder: Train = traffic.blocker(self, cell) if traffic else null
				# Unless it is coming toward this tile, the holder just runs ahead of us (or works
				# the tile): a same-way wait, passed only in an all-same-way deadlock.
				var follow := holder != null and _queues_behind_tile(cell, holder)
				if holder != null and _passthrough() and traffic.deadlocked(self, holder, follow):
					traffic.allow_pass(self, holder, follow)
					holder = null
				elif holder != null and not _passthrough() and _try_force(holder) \
						and traffic.forced(self, holder):
					# Blocks: never pass through. A lasting deadlock here forces us both on: we work
					# the tile and drive off, and if we meet we collide (_move).
					holder = null
				if holder != null:
					# Another train is working this tile (e.g. several trains bought at once):
					# wait for it to leave, then unload/load carriage by carriage ourselves.
					_wait_for(holder, follow)
					return false
				_arrive()
				return false
			_advance_stop()  # a plain waypoint: roll through, no braking, no cargo
			continue
		var path := _leg_path()
		if path.size() == 1 and _split_wait_tile != NO_CELL:
			# Every tile of the station is held and we stand where the routes to them split:
			# wait here for the nearest one (_target_cell).
			var h: Train = traffic.blocker(self, _split_wait_tile) if traffic else null
			if h != null:
				_wait_for(h, _queues_behind_tile(_split_wait_tile, h))
				return false
		if path.size() < 2:
			state = State.NO_ROUTE
			_wait = 1.0
			return false
		if traffic:
			var signalled := not _passthrough()
			if signalled:
				# Blocks: every block up to our next safe stop must be free, else we wait where we
				# are (a station tile or the plain block before a junction), unless a detour into
				# free blocks exists. A deadlock with no way out forces both trains on.
				var ch := _block_chain(path)
				var bb: Train = ch["blocker"]
				if bb != null and _detour_cd <= 0.0:
					_detour_cd = 0.5
					var bdet := _detour(path, bb)
					if not bdet.is_empty():
						path = bdet
						ch = _block_chain(path)
						bb = ch["blocker"]
				if bb != null and _try_force(bb, -2, path):
					ch = _block_chain(path)
					bb = ch["blocker"]
				var partner := traffic.forced_partner(self)
				if bb == null and partner != null and _blocked_for > 0.0 \
						and world.stations.has(partner.cell) \
						and not world.stations.has(cell) and path.find(partner.cell) > 0 \
						and (partner.state == State.WAITING or partner.state == State.MOVING) \
						and partner._approaches(self):
					# We already stand here: the train on a station tile, ready to leave toward us, is the
					# one that sets off (the crash happens out on the track, not in the station), so we
					# wait for it. A train still driving on keeps going (forced ahead of time).
					bb = partner
				if bb != null:
					_wait_for(bb)
					_block_wait = true
					return false
			else:
				# About to enter a stretch our line drives both ways (right here, or just past the
				# junction ahead) while a train comes the other way on it: wait on this tile, never on
				# a junction (checked before try_enter so we reserve nothing).
				var tw := _two_way_blocker(path)
				if tw != null:
					_wait_for(tw)
					_shared_wait = true
					_blocked_for = 0.0  # no timeout pass for this wait (see _should_pass)
					return false
			var b := traffic.try_enter(self, path, 1)
			# Route searches (detour, way around b) at most every 0.5 s while waiting.
			var search := _detour_cd <= 0.0
			if b != null and search:
				_detour_cd = 0.5
			for attempt in 4:
				if b == null:
					break
				var det := _detour(path, b) if search else ([] as Array[Vector2i])
				if not det.is_empty():
					path = det
				elif signalled:
					if not _try_force(b, -2, path) or traffic.forced_partner(self) == null:
						_wait_for(b, _queues_behind(path, b))
						return false
					# (forced on: no passing through, we drive on and collide)
				elif _should_pass(path, b):
					traffic.allow_pass(self, b, _queues_behind(path, b))
				else:
					_wait_for(b, _queues_behind(path, b))
					return false
				b = traffic.try_enter(self, path, 1)
			if b != null:
				_wait_for(b, _queues_behind(path, b))
				return false
			traffic.claim(self, path[1])
			traffic.clear_waiting(self)
			if signalled:
				_reserve_chain(_block_chain(path))
				_force_ahead(path)
		_plan = path
		next_cell = path[1]
		_tiles_left = path.size() - 1
		_waiting_on = null
		_shared_wait = false
		_block_wait = false
		_collided_with = null
		_blocked_for = 0.0
		_stuck_for = 0.0
		_detour_cd = 0.0
		_straighten_trail_for(next_cell)
		return true
	return false


## The train coming the other way on the two-way stretch we are about to enter, or null.
## We only ever wait on a plain tile, never on a junction (that would block other trains): on a
## junction tile (Traffic.cluster_id >= 0), or once inside a stretch (_prev_cell -> cell is two-way
## for our line), this returns null. From a plain tile we look one step ahead past the junction
## cluster in front: path[1..m] are its tiles (m = 0 if path[1] isn't a junction), and the stretch
## entry e is the first index in 0..m+1 whose step path[e] -> path[e+1] our line drives both ways
## (TrainLine.is_two_way). e = 0 is the plain case (e.g. leaving a station); e = m is the usual
## merge on a junction; none found -> null. The stretch then runs along `path` while the steps stay
## two-way, up to train.two_way_lookahead tiles: interior path[e+1..k-1], far end path[k].
## Opposing (any line, not us, not going our way, not stuck for good): it holds an interior tile,
## or stands on the far end entering toward us (a train just standing at the far end doesn't count).
## Off when train.wait_for_two_way is false.
func _two_way_blocker(path: Array[Vector2i]) -> Train:
	if line == null or path.size() < 2 or not Config.value("train.wait_for_two_way"):
		return null
	var traffic := _traffic()
	if traffic == null or traffic.cluster_id(cell) >= 0:
		return null  # never wait on a junction
	var net: TrackNetwork = world.network
	if _prev_cell != NO_CELL and line.is_two_way(_prev_cell, cell, net):
		return null  # already inside the stretch
	# The junction cluster right ahead: path[1..m].
	var m := 0
	while m + 1 < path.size() and traffic.cluster_id(path[m + 1]) >= 0:
		m += 1
	var e := -1
	for i in range(0, mini(m + 1, path.size() - 2) + 1):
		if line.is_two_way(path[i], path[i + 1], net):
			e = i
			break
	if e < 0:
		return null
	var limit := mini(path.size() - 1, e + maxi(1, Config.integer("train.two_way_lookahead")))
	var k := e + 1
	while k < limit and line.is_two_way(path[k], path[k + 1], net):
		k += 1
	for i in range(e + 1, k):
		var h := traffic.holder(path[i])
		if _opposing(path, h):
			return h
	var far := path[k]
	var h_far := traffic.holder(far)
	if h_far != null and h_far.cell == far and h_far.next_cell == path[k - 1] \
			and _opposing(path, h_far):
		return h_far
	return null


## Whether train b (on our two-way stretch) counts as coming the other way: a real other train
## that isn't going our way and isn't stuck for good (NO_ROUTE / IDLE; those are passed instead).
func _opposing(path: Array[Vector2i], b: Train) -> bool:
	return b != null and b != self and is_instance_valid(b) \
			and b.state != State.NO_ROUTE and b.state != State.IDLE \
			and not _goes_our_way(path, b)


## Hold on this tile until train b gets out of the way (see _pick_next). `same_way`: b isn't coming
## toward us (_queues_behind): we just queue behind it; Traffic.deadlocked can ask for such waits only.
func _wait_for(b: Train, same_way := false) -> void:
	if b != _waiting_on:
		_blocked_for = 0.0  # a new train to wait for: the wait (and its timeouts) start again
	state = State.WAITING
	speed = 0.0
	_waiting_on = b
	_shared_wait = false
	_block_wait = false
	_collided_with = null
	_plan = []
	if _traffic():
		_traffic().set_waiting(self, b, same_way)


## Train b, blocking us, moves on ahead along our path the same way we go (or its locomotive is off
## our path, so it is leaving it). Used by _detour (no detour around a train going our way) and
## _opposing (the two-way wait). A train standing still or turning off our path is NOT counted here,
## so we still detour around a train working a station; for waits and passing see _queues_behind.
func _goes_our_way(path: Array[Vector2i], b: Train) -> bool:
	var ib := path.find(b.cell)
	if ib < 0:
		return true
	var h := b.heading()
	if h == NO_CELL:
		return false
	return path.find(h) > ib


## Whether waiting for train b is a same-way queue: true unless b is actually coming toward us
## along `path`. b's locomotive off our path, b standing still (heading() is NO_CELL: working a
## station, waiting with no route) or b turning off our path all count as queueing behind it; b
## heading for an earlier tile of our path than its own (or for the tile we came from) is coming
## toward us. Same-way waits never lead to a pass except in an all-same-way deadlock (a loop
## packed with trains), so trains behind each other never pass through and slow each other; a
## mixed deadlock is broken by the train actually coming the other way.
func _queues_behind(path: Array[Vector2i], b: Train) -> bool:
	var ib := path.find(b.cell)
	if ib < 0:
		return true
	var h := b.heading()
	if h == NO_CELL:
		return true
	if h == _prev_cell and h != NO_CELL and h != cell:
		return false
	var ih := path.find(h)
	return ih < 0 or ih > ib


## _queues_behind for a train b holding tile c that isn't on a planned path (our station tile, or
## the station tile we wait for where the routes split): same-way unless b is heading for c (c is
## one of its upcoming tiles after its own).
func _queues_behind_tile(c: Vector2i, b: Train) -> bool:
	if b.cell == c:
		return true  # standing on it (working the tile): it will move off, not toward it
	return not b.upcoming_tiles().has(c)


## A route around the trains in our way to the same end tile, if one exists that is at most
## train.detour_factor × as long (in tiles) as `path`; it replaces the planned route. Empty if
## none, or if b runs ahead of us the same way (queue instead).
func _detour(path: Array[Vector2i], b: Train) -> Array[Vector2i]:
	var none: Array[Vector2i] = []
	if _goes_our_way(path, b):
		return none
	var avoid := _traffic().avoid_set(self)
	var target: Vector2i = path.back()
	if avoid.has(target):
		return none
	var cap := Config.num("train.detour_factor") * (path.size() - 1)
	var det := _find(cell, target, avoid)
	if det.size() < 2 or det.size() - 1 > cap:
		return none
	if not _passthrough():
		# Signalled blocks: only a detour whose stretches pass the block check, so it never
		# leads into an oncoming train. Try again around each stretch that fails.
		for attempt in 4:
			var ch := _block_chain(det)
			if ch["blocker"] == null:
				break
			if attempt == 3:
				return none
			for c in _traffic().block_tiles(ch["bad"]):
				avoid[c] = true
			if avoid.has(target):
				return none
			det = _find(cell, target, avoid)
			if det.size() < 2 or det.size() - 1 > cap:
				return none
	_route = det
	return det.duplicate()


## Whether to pass through train b instead of waiting for it. Trains pass only when waiting can
## never resolve the block:
## - a deadlock: b (through the trains it waits for) waits for us. A head-on train on single
##   track counts once it arrives and waits on us. A follower (b isn't coming toward us,
##   _queues_behind: running ahead the same way, standing still or turning off) passes only when
##   every wait in the cycle is such a follow (a loop packed with trains); a mixed deadlock is
##   broken by one of its other trains;
## - b is stuck for good (NO_ROUTE / IDLE) and we have waited train.block_timeout seconds.
## A blocker that can still move is always waited for (no timeout).
## With train.passthrough false _try_force decides instead (forced pairs, collisions).
func _should_pass(path: Array[Vector2i], b: Train) -> bool:
	var traffic := _traffic()
	if _passthrough():
		if traffic.deadlocked(self, b, _queues_behind(path, b)):
			return true
		return (b.state == State.NO_ROUTE or b.state == State.IDLE) \
				and _blocked_for >= Config.num("train.block_timeout")
	# Blocks: see _try_force (the callers use that instead).
	return (b.state == State.NO_ROUTE or b.state == State.IDLE) \
			and b._stuck_for >= Config.num("train.block_timeout")


# ---------------------------------------------------------------- blocks and collisions

## Config train.passthrough: true = trains pass through each other (v0.2.8 rules); false = they
## never do (blocks, forced collisions).
func _passthrough() -> bool:
	return bool(Config.value("train.passthrough"))


## The blocks (Traffic.block_id) to reserve before moving from path[i0] to path[i0 + 1]: nothing
## while path[i0 + 1] is still in our block; else the blocks along `path` up to the next safe stop:
## the block holding the path's end (the station tile we head for), a non-junction block whose next
## block is a junction (we can wait at its end), or a one-way tile (plus, if free, the one-way tiles
## we need to brake); at most train.block_lookahead tiles. Returns {blocks, entries (the path tile
## where each block is entered), blocker (the first train holding one of them, else null), bad (its
## block id)}.
func _block_chain(path: Array[Vector2i], i0 := 0) -> Dictionary:
	var out := {"blocks": [], "entries": [], "blocker": null, "bad": -1}
	var tr := _traffic()
	if tr == null or i0 + 1 >= path.size():
		return out
	var cur := tr.block_id(path[i0])
	if tr.block_id(path[i0 + 1]) == cur:
		return out
	var lim := mini(path.size(), i0 + 1 + maxi(1, Config.integer("train.block_lookahead")))
	var i := i0 + 1
	var j := i
	var last_kind := ""
	while i < path.size():
		var b := tr.block_id(path[i])
		if b < 0:
			break
		out["blocks"].append(b)
		out["entries"].append(path[i])
		j = i
		while j < path.size() and tr.block_id(path[j]) == b:
			j += 1
		last_kind = tr.block_kind(b)
		if j >= path.size() or j >= lim or last_kind == "oneway":
			break
		if last_kind != "junction" and tr.block_kind(tr.block_id(path[j])) == "junction":
			break
		i = j
	for k in out["blocks"].size():
		var h := tr.block_holder(self, out["blocks"][k])
		if h != null:
			out["blocker"] = h
			out["bad"] = out["blocks"][k]
			return out
	if last_kind == "oneway":
		# One-way track: reserve ahead only as far as we need to brake (tiles that are free).
		var need := ceili(speed * speed / (2.0 * _brake) / Hex.TILE_W)
		while need > 0 and j < lim:
			var b := tr.block_id(path[j])
			if tr.block_kind(b) != "oneway" or tr.block_holder(self, b) != null:
				break
			out["blocks"].append(b)
			out["entries"].append(path[j])
			j += 1
			need -= 1
	return out


## The train holding a block we would have to reserve moving on from path[i0] (_block_chain), or
## null. Always null with passthrough on.
func _chain_blocker(path: Array[Vector2i], i0 := 0) -> Train:
	if _passthrough() or _traffic() == null:
		return null
	return _block_chain(path, i0)["blocker"]


func _reserve_chain(ch: Dictionary) -> void:
	var tr := _traffic()
	if tr == null:
		return
	for k in ch["blocks"].size():
		tr.reserve(self, ch["blocks"][k], ch["entries"][k])


## Whether our forced partner p is on the track right ahead of us (its tiles touch our upcoming
## tiles), so we are driving into it.
func _approaching(p: Train) -> bool:
	var tr := _traffic()
	if tr == null:
		return false
	var mine := upcoming_tiles(2)
	for c in tr.tiles_of(p):
		if mine.has(c):
			return true
	return false


## We ran into train b: stop nose to nose (our forced pair ends). The first time for the pair a
## metal clank plays (clank / clank2); each train bumps once and b stops too. After
## train.collision_pause_seconds both back off the way they came (_update_collision).
func _collide(b: Train) -> void:
	var tr := _traffic()
	var stop_b := b.state == State.WAITING or (tr != null and tr.forced(self, b) and b.state == State.MOVING)
	if tr:
		tr.end_force(self)
	var fresh := _collided_with != b
	state = State.COLLIDED
	speed = 0.0
	_plan = []
	_waiting_on = b
	_shared_wait = false
	_block_wait = false
	_back_from = null
	_collided_with = b
	if tr:
		tr.set_waiting(self, b)
	if not fresh:
		return
	_collide_t = 0.0
	bounce()
	if tr and tr.note_collision(self, b):
		if world.sfx != null:
			world.sfx.play("clank" if randi() % 2 == 0 else "clank2")
		if world.has_method("on_trains_collided"):
			world.on_trains_collided(self, b)
	if stop_b:
		b._collide(self)


## COLLIDED, every game frame: stand still for train.collision_pause_seconds, then back off the
## way we came (_start_back_off). If the other train is gone, just carry on.
func _update_collision(delta: float) -> void:
	_collide_t += delta
	if is_instance_valid(_collided_with) and _collide_t < Config.num("train.collision_pause_seconds"):
		return
	var o := _collided_with
	_collided_with = null
	if is_instance_valid(o):
		_start_back_off(o)
		return
	state = State.MOVING
	if next_cell == NO_CELL:
		_pick_next()


## Back off after colliding with o: reverse (in mid-segment if need be) and drive back over the
## tiles we came by (_history), against the line's direction, until we have cleared the nearest
## junction behind us (we stop on the first tile past it, never on the junction) or reach a station
## tile. Then we turn round and carry on under the normal block rules (_end_back_off).
func _start_back_off(o: Train) -> void:
	_back_from = o
	_waiting_on = null
	_blocked_for = 0.0
	if _traffic():
		_traffic().clear_waiting(self)
	# The way we came, newest first, starting at our tile.
	var back: Array[Vector2i] = [cell]
	for k in range(_history.size() - 1, -1, -1):
		var c := _history[k]
		if c != back.back() and world.network.has_edge(back.back(), c):
			back.append(c)
		elif c != back.back():
			break  # the record is broken (track changed): back off only this far
	var tr := _traffic()
	var stop := back.size() - 1
	for k in back.size():
		if world.stations.has(back[k]):
			stop = k
			break
		if k > 0 and tr != null and tr.cluster_id(back[k]) < 0 and tr.cluster_id(back[k - 1]) >= 0:
			stop = k
			break
	# Never end on a junction (a broken record): stop on the last plain tile before it.
	while stop > 0 and tr != null and tr.cluster_id(back[stop]) >= 0:
		stop -= 1
	_back_path = back.slice(0, stop + 1)
	state = State.MOVING
	if next_cell != NO_CELL:
		_reverse_in_segment()  # now heading back to `cell` (= _back_path[0])
	else:
		_pick_next()


## Done backing off: plan the leg again from here (it may turn us round once more).
func _end_back_off() -> void:
	_back_from = null
	_back_path = []
	_route_version = -1
	_waiting_on = null
	_blocked_for = 0.0


## Our line was edited (Main: redraw_line and the waypoint edits). Drop the collision pause, the
## back-off and any forced pair, free the reservations made ahead along the old route (keeping the
## blocks we stand on) and plan the new route at once. In mid-segment we reverse on the spot if the
## new route starts the other way, else we finish this tile and follow it. The new route goes
## through the normal block rules. A train working a station (unloading, loading) finishes there
## and plans when it leaves.
func line_changed() -> void:
	# Main ran LineConflicts.check for the line first: feasible -> adapt (deadlocks in the window are
	# passed through slowly); infeasible -> the normal rules (forced collisions), and Main warns.
	var lc = world.get("line_conflicts") if world != null else null
	if lc != null and line != null and lc.conflicts_of(line).is_empty():
		begin_adapt()
	else:
		_adapting = false
	var tr := _traffic()
	if tr != null:
		tr.release_ahead(self)
	_back_from = null
	_back_path = []
	_collided_with = null
	_collide_t = 0.0
	_waiting_on = null
	_shared_wait = false
	_block_wait = false
	_split_wait_tile = NO_CELL
	_blocked_for = 0.0
	_detour_cd = 0.0
	_stuck_for = 0.0
	_route_version = -1
	_route = []
	_plan = []
	if state == State.UNLOADING or state == State.LOADING:
		return
	state = State.MOVING
	if next_cell == NO_CELL:
		speed = 0.0
		return  # standing on a tile: _move plans the new route next frame (_pick_next)
	var p := _find(cell, _target_cell(stop_index, cell))
	if not p.is_empty() and (p.size() == 1 or p[1] != next_cell):
		speed = 0.0
		_reverse_in_segment()  # the new route leaves our tile the way we came: turn round here
		return
	var plan: Array[Vector2i] = [cell, next_cell]
	_plan = plan
	_tiles_left = 1  # finish this tile, then _pick_next plans the new route


## Start the adapt window (after a line edit LineConflicts found feasible): until we reach a stop
## (train.adapt_until_stop) or for train.adapt_seconds of game time, a forced pair with us
## (Traffic.force_pair) passes through slowly instead of colliding. Only with train.passthrough false.
func begin_adapt() -> void:
	_adapting = true
	_adapt_left = Config.num("train.adapt_seconds")


## Whether the adapt window (begin_adapt) is running.
func is_adapting() -> bool:
	return _adapting


## Record that we reached tile c (the way we came, for backing off). While backing off we drive
## back over the record, so it is shortened instead.
func _note_history(c: Vector2i) -> void:
	if _back_from != null:
		while not _history.is_empty() and _history.back() != c:
			_history.pop_back()
		if not _history.is_empty():
			return
	if _history.is_empty() or _history.back() != c:
		_history.append(c)
	if _history.size() > 64:
		_history.pop_front()


## Our route ahead (plan, or route while waiting), after our tile, up to train.block_lookahead tiles.
func _route_ahead() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var src: Array[Vector2i] = _plan if not _plan.is_empty() and _plan[0] == cell else _route
	var i := src.find(cell)
	if i < 0:
		var h := heading()
		if h != NO_CELL:
			out.append(h)
		return out
	var lim := mini(src.size(), i + 1 + maxi(1, Config.integer("train.block_lookahead")))
	for j in range(i + 1, lim):
		out.append(src[j])
	return out


## Whether train o is the first other train along our route ahead (we drive toward it).
func _approaches(o: Train) -> bool:
	var tr := _traffic()
	if tr == null:
		return false
	for c in _route_ahead():
		var h := tr.holder(c)
		if h != null and h != self:
			return h == o
		if c == o.cell:
			return true
	return false


## The trains of the wait cycle through b ([us, b, ..., the train that waits for us]; each waits for
## the next, the last for us), or [] if waiting for b doesn't close a cycle.
func _wait_cycle(b: Train) -> Array[Train]:
	var none: Array[Train] = []
	var tr := _traffic()
	if tr == null:
		return none
	var members: Array[Train] = [self]
	var x: Train = b
	for k in 64:
		if x == null or x == self:
			break
		if members.has(x):
			return none  # a cycle further on that we only queue into
		members.append(x)
		x = tr.waiting_on(x)
	return members if x == self else none


## Blocks (passthrough off): we wait for b, standing in block stop_block (default: our tile's).
## Force a pair on (Traffic.force_pair) when waiting can never end (_doomed), and return true if
## one was forced. For a wait cycle the pair is two trains of the cycle driving toward each other if
## there are any (head-on, or one turning back through the other), else the longest-waiting train
## not on a station tile and the train it waits for: it drives on into that train's nearest part (a
## side or rear hit, see _move). That pair may not include us (then we keep waiting; the forced
## train moves). Fallback (a cycle that formed some other way): every train of it has stood WAITING
## for train.collision_retry_seconds.
func _try_force(b: Train, stop_block := -2, path: Array[Vector2i] = []) -> bool:
	var tr := _traffic()
	if tr == null:
		return false
	if stop_block == -2:
		stop_block = tr.block_id(cell)
	var members := _wait_cycle(b)
	if not members.is_empty() and (_cycle_waiting(members, 0.0) \
			or _cycle_waiting(members, Config.num("train.collision_retry_seconds"))):
		for i in members.size():
			for j in range(i + 1, members.size()):
				if members[i]._approaches(members[j]) and members[j]._approaches(members[i]):
					return tr.force_pair(members[i], members[j])
		var best := -1
		for k in members.size():
			var on_station: bool = world.stations.has(members[k].cell)
			if best < 0 or (not on_station and (world.stations.has(members[best].cell) \
					or members[k]._blocked_for > members[best]._blocked_for)):
				best = k
		return tr.force_pair(members[best], members[(best + 1) % members.size()])
	if _doomed(b, stop_block, path):
		return tr.force_pair(self, b)
	return false


## Whether every train of the wait cycle `members` but us stands WAITING (not working a station,
## collided or backing off), each for at least `secs` game seconds (and us too when secs > 0).
func _cycle_waiting(members: Array[Train], secs: float) -> bool:
	if secs > 0.0 and _blocked_for < secs:
		return false
	for k in range(1, members.size()):
		var m: Train = members[k]
		if m.state != State.WAITING or m._back_from != null or m._blocked_for < secs:
			return false
	return true


## Waiting for train b (it holds or reserved a block we need) can never end, if we would stop in
## block stop_block:
## - the wait cycle closes now: b (directly, or through the trains it waits for) waits for us, and
##   all of them stand WAITING;
## - a head-on is predicted: b drives toward us (MOVING or WAITING, not backing off; a train working
##   a station counts with the leg it drives when it leaves, _next_leg) and its route past its own
##   blocks, up to its next safe stop, runs through stop_block: b would wait for us;
## - b is stuck for good (NO_ROUTE / IDLE without a break for train.block_timeout).
## `ahead` (_force_ahead, we are still moving): a wait cycle counts only if the train in it that waits
## for us needs stop_block (else its wait ends as we drive on, e.g. our tail leaving its station).
## Given our route `path`, a predicted head-on must also be mutual (our route needs the block b would
## wait in) and there must be no way round b (_way_round). The callers check our detour into free
## blocks first.
func _doomed(b: Train, stop_block: int, path: Array[Vector2i] = [], ahead := false) -> bool:
	if b == null or b == self:
		return false
	if (b.state == State.NO_ROUTE or b.state == State.IDLE) \
			and b._stuck_for >= Config.num("train.block_timeout"):
		return true
	var members := _wait_cycle(b)
	if not members.is_empty() and _cycle_waiting(members, 0.0) \
			and (not ahead or members.back()._needs_block(stop_block)):
		return true
	var working := b.state == State.UNLOADING or b.state == State.LOADING
	if stop_block < 0 or b._back_from != null \
			or (b.state != State.MOVING and b.state != State.WAITING and not working):
		return false
	var tr := _traffic()
	if tr.block_id(b.cell) == stop_block:
		return false  # b is in our block already (e.g. on our station tile): it is leaving, not coming
	var bp := b._next_leg() if working else b._path_ahead()
	if bp.size() < 2:
		return false
	# b's own blocks: the ones it stands in or reserved, from its tile on.
	var i_r := 0
	while i_r + 1 < bp.size() and tr.owns_block(b, tr.block_id(bp[i_r + 1])):
		i_r += 1
	var hits := false
	for k in range(0, i_r + 1):
		if tr.block_id(bp[k]) == stop_block:
			hits = true
	if not hits and not b._block_chain(bp, i_r)["blocks"].has(stop_block):
		return false
	if path.is_empty():
		return true
	# Mutual: our route (path) also needs the block b would wait in (its last own non-junction block),
	# else b just waits for us to pass and nobody is stuck.
	var wb := -1
	for k in range(0, i_r + 1):
		var id := tr.block_id(bp[k])
		if id >= 0 and tr.block_kind(id) != "junction":
			wb = id
	if wb >= 0:
		var needs := false
		for c in path:
			if tr.block_id(c) == wb:
				needs = true
				break
		if not needs:
			return false
	# A way round (e.g. the other track of a double line), for us or for b, means waiting (the other
	# one goes round), not a collision.
	if _way_round(path, b, bp.slice(0, i_r + 1)):
		return false
	var i_s := 0
	while i_s + 1 < path.size() and tr.owns_block(self, tr.block_id(path[i_s + 1])):
		i_s += 1
	return not b._way_round(bp, self, path.slice(0, i_s + 1))


## Whether we can reach the end of `path` (or another free tile of its station) without the tiles
## train b stands on and the plain / station blocks of `bp`: the part of b's route ahead in the blocks
## it holds or reserved, where it waits for us (junction clusters it passes through and clears don't
## count); at most train.detour_factor × as long. Used by _doomed: such a way round means waiting (b
## waits where it is, we go round), not forcing.
func _way_round(path: Array[Vector2i], b: Train, bp: Array[Vector2i]) -> bool:
	var tr := _traffic()
	if tr == null or path.size() < 2:
		return false
	var target: Vector2i = path.back()
	var mine := tr.tiles_of(self)
	var avoid := {}
	for c in tr.tiles_of(b):
		avoid[c] = true
	var seen := {}
	for k in bp.size():
		var id := tr.block_id(bp[k])
		if id < 0 or seen.has(id) or tr.block_kind(id) == "junction":
			continue
		seen[id] = true
		for c in tr.block_tiles(id):
			avoid[c] = true
	for c in mine:
		avoid.erase(c)
	if avoid.has(target) and stops[stop_index]["station"] != null:
		target = _target_cell(stop_index, cell)  # another (free) tile of the same station
	if target == NO_CELL or avoid.has(target):
		return false
	var det := _find(cell, target, avoid)
	return det.size() >= 2 and det.size() - 1 <= Config.num("train.detour_factor") * (path.size() - 1)


## Whether our route ahead (or, working a station, our next leg) runs through block id.
func _needs_block(id: int) -> bool:
	var tr := _traffic()
	if tr == null or id < 0:
		return false
	var working := state == State.UNLOADING or state == State.LOADING
	for c in (_next_leg() if working else _path_ahead()):
		if tr.block_id(c) == id:
			return true
	return false


## A train working a station (unloading, loading): the leg it drives when it leaves, from its tile
## to its next stop. Empty if there is none.
func _next_leg() -> Array[Vector2i]:
	var none: Array[Vector2i] = []
	if stops.is_empty() or line == null:
		return none
	var nxt := (stop_index + 1) % stops.size()
	var target := _target_cell(nxt, cell)
	return _find(cell, target) if target != NO_CELL else none


## Our tiles ahead, from our tile: the plan (moving), else the leg route (waiting). Empty when we
## aren't heading anywhere (working a station, backing off).
func _path_ahead() -> Array[Vector2i]:
	var none: Array[Vector2i] = []
	if _back_from != null:
		return none
	if _plan.size() >= 2 and _plan[0] == cell:
		return _plan
	var i := _route.find(cell)
	if i >= 0 and i + 1 < _route.size():
		return _route.slice(i)
	return none


## Look ahead along `path` (from path[i0]) past our own and free blocks, up to train.block_lookahead
## tiles. If the first block another train h holds or reserved belongs to a train we can never get
## past (_doomed: it comes toward us and needs the block we would stop in), force the pair on now
## (Traffic.force_pair), while still far apart, so neither brakes for the other: we drive on into the
## collision. Not if a detour into free blocks gets us round h. Run on every tile we enter.
func _force_ahead(path: Array[Vector2i], i0 := 0) -> void:
	var tr := _traffic()
	if tr == null or _passthrough() or i0 + 1 >= path.size():
		return
	var lim := mini(path.size(), i0 + 1 + maxi(1, Config.integer("train.block_lookahead")))
	var cur := tr.block_id(path[i0])
	var stop_block := cur if tr.block_kind(cur) != "junction" else -1
	for i in range(i0 + 1, lim):
		var id := tr.block_id(path[i])
		if id < 0:
			return
		if id == cur:
			continue
		var h := tr.block_holder(self, id)
		if h != null:
			if tr.forced_partner(self) != null or tr.forced_partner(h) != null:
				return
			if _doomed(h, stop_block, path, true) and not _has_detour(path, h):
				tr.force_pair(self, h)
			return
		cur = id
		if _safe_stop_at(path, i):
			stop_block = id  # we would wait at the end of this block (never on a junction)


## Whether the block of path[i] is somewhere a block chain lets us wait (see _block_chain): a station
## or one-way block, or a plain block followed along `path` by a junction (or the path's end).
func _safe_stop_at(path: Array[Vector2i], i: int) -> bool:
	var tr := _traffic()
	var id := tr.block_id(path[i])
	var kind := tr.block_kind(id)
	if kind == "junction":
		return false
	if kind == "station" or kind == "oneway":
		return true
	var j := i
	while j < path.size() and tr.block_id(path[j]) == id:
		j += 1
	return j >= path.size() or tr.block_kind(tr.block_id(path[j])) == "junction"


## Whether a detour into free blocks gets us round train b (_detour), without taking it.
func _has_detour(path: Array[Vector2i], b: Train) -> bool:
	var keep := _route
	var det := _detour(path, b)
	_route = keep
	return not det.is_empty()


## Turn round in the middle of a segment: head back to the tile we came from (cell and next_cell
## swap), with the carriages laid out straight behind the new heading.
func _reverse_in_segment() -> void:
	var c := cell
	cell = next_cell
	next_cell = c
	progress = 1.0 - progress
	_prev_cell = NO_CELL
	var plan: Array[Vector2i] = [cell, next_cell]
	_plan = plan
	_tiles_left = 1
	position = _segment_point(cell, next_cell, progress)
	if _heading.length() < 0.5:
		return
	var dir := _heading.normalized()
	var count := int(_car_distance(_cars.size()) / TRAIL_STEP) + 4
	_trail = PackedVector2Array()
	for k in count:
		_trail.append(position - dir * TRAIL_STEP * k)


## Whether train b drives toward us along our path: at least 2 of its upcoming tiles (its tile,
## the tile it enters and its plan ahead, Train.upcoming_tiles) lie on `path`, and b reaches them
## in the opposite order to ours. Not used by _should_pass any more (trains no longer pass early
## head-on; they wait until the deadlock check sees the cycle); kept for debugging and checks.
func _head_on(path: Array[Vector2i], b: Train) -> bool:
	var idx: Array[int] = []
	for c in b.upcoming_tiles(PASS_LOOKAHEAD_TILES + 4):
		var i := path.find(c)
		if i >= 0:
			idx.append(i)
	return idx.size() >= 2 and idx[0] > idx[idx.size() - 1]


## The rest of the planned route to the current stop, starting at `cell`. The route is planned once
## per leg (find_path from where the leg started) and kept while the track is unchanged, the train
## is on it and its end tile is still the one we want; otherwise it is planned again from `cell`.
## Empty if there is no route.
func _leg_path() -> Array[Vector2i]:
	var net: TrackNetwork = world.network
	var idx := -1
	if _route_stop == stop_index and _route_version == net.version and _route_line == line \
			and _route_wp == line.waypoints[stop_index] and not _route.is_empty():
		idx = _route.find(cell)
		var st: Station = stops[stop_index]["station"]
		if idx >= 0 and idx < _route.size() - 1 and (_tile_busy(_route.back()) \
				or (st != null and not st.has_tile(_route.back()))):
			# The tile we were heading for got taken, or we head for the split cell while every
			# tile is held: look for a free tile of the station.
			if _target_cell(stop_index, cell) != _route.back():
				idx = -1
	if idx >= 0 and idx < _route.size() - 1:
		return _route.slice(idx)
	var target := _target_cell(stop_index, cell)
	_route = _find(cell, target) if target != NO_CELL else ([] as Array[Vector2i])
	_route_stop = stop_index
	_route_version = net.version
	_route_line = line
	_route_wp = line.waypoints[stop_index]
	return _route.duplicate()


## Fraction of top speed on tile c (config train.terrain_speed; 1.0 if not listed).
func _terrain_speed(c: Vector2i) -> float:
	return _terrain_factor.get(world.network.map.terrain_at(c), 1.0)


## Speed limit now so that every corner in the next `_lookahead` tiles of the plan can be taken
## at its own speed (speed factor from the turn angle of the drawn path: anchor -> edge midpoint
## -> anchor), braking at `_brake`. seg is the length of the current segment cell -> next_cell.
func _corner_limit(seg: float) -> float:
	if _corner_curve.is_empty() or _plan.size() < 3 or _plan[0] != cell or _plan[1] != next_cell:
		return INF
	var net: TrackNetwork = world.network
	var last := mini(_plan.size() - 1, 2 + _lookahead - 1)
	var pts := PackedVector2Array()
	for i in range(last + 1):
		if i > 0:
			pts.append(TrackNetwork.edge_mid(_plan[i - 1], _plan[i]))
		pts.append(net.anchor(_plan[i]))
	var along := progress * seg   # distance of the train along the polyline
	var d := 0.0                  # distance of pts[k] along the polyline
	var limit := INF
	for k in range(1, pts.size() - 1):
		d += pts[k - 1].distance_to(pts[k])
		if d < along - 0.5:
			continue
		var a := pts[k] - pts[k - 1]
		var b := pts[k + 1] - pts[k]
		if a.length_squared() < 0.01 or b.length_squared() < 0.01:
			continue
		var v := _max_speed * _corner_factor(rad_to_deg(absf(a.angle_to(b))))
		limit = minf(limit, sqrt(v * v + 2.0 * _brake * maxf(d - along, 0.0)))
	return limit


## Speed fraction for a turn of `deg` degrees: linear between the config points.
func _corner_factor(deg: float) -> float:
	var prev: Array = _corner_curve[0]
	if deg <= prev[0]:
		return prev[1]
	for pt in _corner_curve:
		if deg <= pt[0]:
			return lerpf(prev[1], pt[1], (deg - prev[0]) / maxf(pt[0] - prev[0], 0.001))
		prev = pt
	return prev[1]


func _build_speed_tables() -> void:
	_corner_curve = []
	var cf: Dictionary = Config.value("train.corner_speed_factor")
	for k in cf:
		_corner_curve.append([float(k), float(cf[k])])
	_corner_curve.sort_custom(func(a, b): return a[0] < b[0])
	_terrain_factor = {}
	var names := GameData.Terrain.keys()
	var ts: Dictionary = Config.value("train.terrain_speed")
	for k in ts:
		var idx := names.find(str(k).to_upper())
		if idx >= 0:
			_terrain_factor[GameData.Terrain[names[idx]]] = float(ts[k])


func _arrive() -> void:
	state = State.UNLOADING  # then LOADING: see _process
	speed = 0.0
	if _adapting and Config.value("train.adapt_until_stop") == true:
		_adapting = false  # reached a stop of the new route: settled, normal rules again
	_wait = _unload_time
	_turned = false
	_turning = false
	_waiting_on = null
	_block_wait = false
	_collided_with = null
	_back_from = null
	_blocked_for = 0.0
	_stuck_for = 0.0
	if _traffic():
		_traffic().end_force(self)
		_traffic().claim(self, cell)  # e.g. a train placed straight onto its station
		_traffic().clear_waiting(self)
	# Unload carriage by carriage (one good per carriage, in carriage order); carriages with
	# nothing to unload cost no time.
	_steps = []
	for lot in cargo:
		if not _steps.has(lot["res"]):
			_steps.append(lot["res"])
	_wait = 0.0
	_next_unload_step()
	bounce()


## Unload the next carriage that has something to drop off here; true if one did (and the wait
## for it, train.unload_seconds, is set), false when no carriage is left to unload.
func _next_unload_step() -> bool:
	while not _steps.is_empty():
		var r: int = _steps.pop_front()
		if line and stop_index < stops.size() and world.logistics.unload_cargo(self, stop_index, r):
			_wait = _unload_time * _stop_time_factor()
			update_cars()
			return true
	return false


## The goods this stop picks up, in the order Logistics loads them (best price first).
func _load_steps() -> Array:
	if not line or stop_index >= stops.size():
		return []
	var order: Array = stop_resources(stop_index, PICKUP)
	order.sort_custom(func(a, b): return GameData.price(a) > GameData.price(b))
	return order


## Load the next carriage (good) that gets anything here; true if one did (wait
## train.load_seconds), false when nothing more can be loaded.
func _next_load_step() -> bool:
	while not _steps.is_empty():
		var r: int = _steps.pop_front()
		if world.logistics.load_cargo(self, stop_index, r):
			_wait = _load_time * _stop_time_factor()
			update_cars()
			return true
	return false


## Factor on load and unload times at the current stop: its town's Town.load_multiplier() (the
## "all tracks lead to here" upgrade), 1 at a townless station or a plain waypoint.
func _stop_time_factor() -> float:
	var st := current_station()
	return st.town.load_multiplier() if st != null and st.town != null else 1.0


## Total units on board (all lots).
func _units_aboard() -> int:
	var n := 0
	for lot in cargo:
		n += int(lot["n"])
	return n


# ---------------------------------------------------------------- animation

## Give a locomotive or carriage sprite its art (a path from SPRITES / CAR_*): the 3D model
## frame for its current direction once TrainViews has baked it, else the 2D sprite.
static func set_art(spr: Sprite2D, path: String) -> void:
	spr.set_meta("art", path)
	var dir: Vector2 = spr.get_meta("dir", Vector2(-1, 0))
	if TrainViews.has_views(path):
		spr.texture = TrainViews.frame(path, dir)
	else:
		spr.texture = load(path)


## With TrainViews (a renderer and the 3D models): the frame nearest dir, front first.
## Without (headless, or a model missing), the fallback below.
## All 2D train art is drawn from one isometric angle: the body lies along a "/" diagonal
## with the front at the bottom-left (heading SW). Mirrored, it lies along "\" (heading SE).
## There is no art from behind, so pick by the diagonal the train moves along, which keeps
## the body lined up with the track:
##   NE or SW ("/")  -> as drawn       NW or SE ("\") -> mirrored
##   (going NE or NW the front points backwards, as if pushing: the best this art allows)
##   mostly horizontal -> mirrored when heading right (front points the way it goes)
##   near vertical     -> keep the previous look
## Never flip vertically: that draws it upside down. Carriages look the same from both
## ends, so for them this is exact.
static func face(spr: Sprite2D, dir: Vector2) -> void:
	if dir.length_squared() < 0.0001:
		return
	spr.set_meta("dir", dir)
	var art: String = spr.get_meta("art", "")
	if TrainViews.has_views(art):
		# 3D model frames: one for every direction, front first (see TrainViews).
		spr.texture = TrainViews.frame(art, dir)
		spr.offset.x = TrainViews.OFFSET.x
		if not spr.get_meta("viewed", false):
			spr.offset.y = TrainViews.OFFSET.y
		spr.set_meta("viewed", true)
		spr.flip_h = false
		spr.flip_v = false
		return
	var ax := absf(dir.x)
	var ay := absf(dir.y)
	if ay < 0.3 * ax:
		spr.flip_h = dir.x > 0.0
	elif ax > 0.15 * ay:
		spr.flip_h = (dir.x > 0.0) == (dir.y > 0.0)
	spr.flip_v = false


## Little squash-and-stretch hop, used when stopping at a station.
func bounce() -> void:
	if is_bobbing():
		return  # the load/unload bob is already playing
	var tw := create_tween()
	tw.tween_property(_body, "scale", Vector2(1.12, 0.88), 0.08)
	tw.tween_property(_body, "scale", Vector2(0.94, 1.08), 0.1)
	tw.tween_property(_body, "scale", Vector2.ONE, 0.12)
	for i in _cars.size():
		var ct := create_tween()
		ct.tween_interval(0.08 * (i + 1))
		ct.tween_property(_cars[i], "scale", Vector2(1.1, 0.9), 0.08)
		ct.tween_property(_cars[i], "scale", Vector2.ONE, 0.14)


## Hop and squash of the locomotive, then each carriage in turn, while goods are loaded or
## unloaded (Logistics.handle_stop). Lasts about train.load_bob_seconds.
func bob() -> void:
	var total := Config.num("train.load_bob_seconds")
	if _bob_tween and _bob_tween.is_valid():
		_bob_tween.kill()
	for ct in _car_tweens:
		if ct.is_valid():
			ct.kill()
	_car_tweens.clear()
	var q := total * 0.25
	_body.position.y = 0.0
	_body.scale = Vector2.ONE
	_bob_tween = create_tween()
	_bob_tween.set_parallel(true)
	_bob_tween.tween_property(_body, "position:y", -6.0, q).set_ease(Tween.EASE_OUT)
	_bob_tween.tween_property(_body, "scale", Vector2(0.92, 1.1), q)
	_bob_tween.chain().tween_property(_body, "position:y", 0.0, q * 1.5).set_ease(Tween.EASE_IN)
	_bob_tween.parallel().tween_property(_body, "scale", Vector2(1.1, 0.9), q * 1.5)
	_bob_tween.chain().tween_property(_body, "scale", Vector2.ONE, q * 1.25)
	for i in _cars.size():
		var ct := create_tween()
		ct.tween_interval(q * 0.5 * (i + 1))
		ct.tween_property(_cars[i], "scale", Vector2(1.08, 0.88), q)
		ct.tween_property(_cars[i], "scale", Vector2.ONE, q * 1.5)
		_car_tweens.append(ct)


func is_bobbing() -> bool:
	return _bob_tween != null and _bob_tween.is_valid() and _bob_tween.is_running()


## When the train is about to leave in the opposite direction to how it last moved (or has
## never moved), the trail would fold back over itself and stack the carriages on the
## locomotive. Rebuild it as a straight line behind the train along the new heading.
func _straighten_trail_for(nxt: Vector2i) -> void:
	var net: TrackNetwork = world.network
	var dir: Vector2 = TrackNetwork.edge_mid(cell, nxt) - position
	if dir.length() < 0.5:
		dir = net.anchor(nxt) - position
	if dir.length() < 0.5:
		return
	dir = dir.normalized()
	var never_moved := _trail.size() <= 1 or (_prev_cell == NO_CELL and _heading == Vector2.ZERO)
	if not never_moved and nxt != _prev_cell:
		return
	var count := int(_car_distance(_cars.size()) / TRAIL_STEP) + 4
	_trail = PackedVector2Array()
	for k in count:
		_trail.append(position - dir * TRAIL_STEP * k)


func update_cars() -> void:
	_refresh_badge()
	# Carriage i carries the i-th kind of cargo aboard (a container coloured by the resource);
	# carriages beyond the kinds aboard are not drawn (an empty train is just the locomotive).
	var kinds := cargo_types()
	_loaded_cars = mini(kinds.size(), _cars.size())
	for i in _cars.size():
		set_art(_cars[i], CAR_FULL[kinds[i] % CAR_FULL.size()] if i < kinds.size() else CAR_EMPTY)


func _animate(delta: float) -> void:
	var moving := speed > 1.0
	_anim_t += delta * (0.5 + speed / _max_speed)
	# Rock gently while moving; settle when stopped.
	_sprite.position.y = sin(_anim_t * 16.0) * 1.3 if moving else 0.0
	_sprite.rotation = sin(_anim_t * 8.0) * 0.025 if moving else 0.0
	face(_sprite, _heading)
	_smoke.emitting = moving
	if _sprite.get_meta("viewed", false):
		_smoke.position = TrainViews.chimney_offset(_sprite.get_meta("dir")) * SPRITE_SCALE
	else:
		# Chimney sits front-top of the 2D art at (-14, -44); mirror it with the sprite.
		_smoke.position = Vector2(14 if _sprite.flip_h else -14, -44)
	# Carriages follow the locomotive's recent path.
	if _trail.is_empty() or position.distance_to(_trail[0]) >= TRAIL_STEP:
		_trail.insert(0, position)
		var keep := int(_car_distance(_cars.size()) / TRAIL_STEP) + 4
		if _trail.size() > keep:
			_trail.resize(keep)
	var drawn := PackedVector2Array()
	for i in _cars.size():
		var car := _cars[i]
		var d := _car_distance(i + 1)
		car.global_position = _trail_point(d)
		face(car, _trail_point(d - 6.0) - _trail_point(d + 6.0))
		var half := _between_gap() * 0.5
		var vis: bool = i < _loaded_cars and _gdist(car.global_position, position) > half
		if vis and not drawn.is_empty() and _gdist(car.global_position, drawn[drawn.size() - 1]) < half:
			vis = false
		car.visible = vis
		if vis:
			drawn.append(car.global_position)
		car.offset.y = -12 + (sin(_anim_t * 16.0 + 1.3 * (i + 1)) * 1.0 if moving else 0.0)
	_sort_depth()


## Pseudo-3D depth sort: the part lower on screen (bigger global y) draws on top. The
## locomotive and visible carriages get z 1..n; the badge sits above them all.
func _sort_depth() -> void:
	var parts: Array = [[position.y, _body]]
	for car in _cars:
		if car.visible:
			parts.append([car.global_position.y, car])
	parts.sort_custom(func(a, b): return a[0] < b[0])
	for k in parts.size():
		parts[k][1].z_index = 1 + k
	_badge.z_index = _cars.size() + 3


## How far ahead (px) the closest pass partner is, else INF. Only trains in a pass pair with us
## count (Traffic.passing: head-on on single track, a deadlock or a timeout; every other train is
## kept a tile apart by Traffic instead), and only while one of its tiles (Traffic.tiles_of: its
## tile, the tile it enters, its carriages' tiles) is our tile, our next tile or the tile after
## that on our plan. Distance along our path to that tile, or the real distance once we share a
## tile with it. A train behind us (by our heading) never counts.
## `_plan` starts at `cell` (the rest of the leg's route, see _leg_path); it is empty while waiting.
func conflict_distance(others: Array) -> float:
	var traffic := _traffic()
	_conflict_with = null
	var mine: Array[Vector2i] = [cell]
	var seg := Hex.TILE_W
	if next_cell != NO_CELL:
		mine.append(next_cell)
		seg = _segment_length(cell, next_cell)
		if _plan.size() > 2 and _plan[0] == cell and _plan[1] == next_cell:
			mine.append(_plan[2])
	var own: Dictionary = traffic.tiles_of(self) if traffic != null else {cell: true, next_cell: true}
	var best := INF
	for other in others:
		if other == self or not is_instance_valid(other):
			continue
		if traffic != null and not traffic.passing(self, other):
			continue
		var theirs: Dictionary = traffic.tiles_of(other) if traffic != null \
				else {other.cell: true, other.next_cell: true}
		# Any part of us (locomotive or carriage) on a tile with any part of them: we are
		# passing right now, so stay at passing speed until the last carriages have cleared,
		# even once the locomotives are past each other.
		var shared := false
		for c in theirs:
			if own.has(c):
				shared = true
				break
		var d := 0.0
		if not shared:
			# Approach: our locomotive's next tiles against their whole footprint.
			var k := -1
			for i in mine.size():
				if theirs.has(mine[i]):
					k = i
					break
			if k < 0:
				continue
			# A train behind us (a follower on our tile or the one before it) never makes us slow.
			if _heading != Vector2.ZERO and (other.position - position).dot(_heading) <= 0.0:
				continue
			d = maxf(0.0, (k - progress) * seg)
		if d < best:
			best = d
			_conflict_with = other
	return best


## World positions where this train weighs on the rails: the locomotive and each
## visible carriage.
func car_points() -> PackedVector2Array:
	var out := PackedVector2Array([position])
	for car in _cars:
		if car.visible:
			out.append(car.global_position)
	return out


## True while the sprites are the baked 3D views (foreshortened by the camera pitch).
func _is_viewed() -> bool:
	return _sprite != null and _sprite.get_meta("viewed", false)


## Distance between two screen points. With 3D views it is measured on the ground: the
## screen y is stretched by 1/sin(pitch), undoing the camera's foreshortening.
func _gdist(a: Vector2, b: Vector2) -> float:
	var v := a - b
	if _is_viewed():
		v.y /= sin(deg_to_rad(TrainViews.PITCH_DEG))
	return v.length()


## Ground distance between the ends of consecutive carriages.
func _between_gap() -> float:
	if not _is_viewed():
		return CARRIAGE_GAP
	return CAR_MODEL_LEN * TrainViews.PX_PER_UNIT + MODEL_GAP_MARGIN


## Trail distance of carriage n (1 = first) behind the locomotive.
func _car_distance(n: int) -> float:
	if n <= 0:
		return 0.0
	if not _is_viewed():
		return n * CARRIAGE_GAP
	var first := (LOCO_MODEL_LEN * SPRITE_SCALE + CAR_MODEL_LEN) * 0.5 * TrainViews.PX_PER_UNIT + MODEL_GAP_MARGIN
	return first + (n - 1) * _between_gap()


func _trail_point(dist: float) -> Vector2:
	var prev := position
	for p in _trail:
		var d := _gdist(prev, p)
		if d >= dist:
			return prev.lerp(p, dist / d)
		dist -= d
		prev = p
	return prev


# ---------------------------------------------------------------- cargo badge

## Up to three [resource, units] pairs of what's on board (largest loads first), shown
## above the train as icons with counts.
func badge_entries() -> Array:
	var by_res := Cargo.summary(cargo)
	var order := by_res.keys()
	order.sort_custom(func(a, b): return by_res[a] > by_res[b])
	var out := []
	for r in order.slice(0, 3):
		out.append([r, by_res[r]])
	return out


## The resources in badge_entries(), in order.
func badge_resources() -> Array:
	return badge_entries().map(func(e): return e[0])


func _refresh_badge() -> void:
	var entries := badge_entries()
	var key := str(entries)
	if key != _badge_key:
		_badge_key = key
		_badge_glows = entries.any(func(e): return GameData.tier(e[0]) >= 2)
		_badge.queue_redraw()
	elif _badge_glows and _badge.visible:
		_badge.queue_redraw()  # the tier halo pulses (TierGlow.draw_halo reads the clock)


func _draw_badge() -> void:
	var entries := badge_entries()
	if entries.is_empty():
		return
	const SIZE := 20.0
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(12)
	var widths := []
	var w := 6.0
	for e in entries:
		var tw := font.get_string_size(str(e[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		widths.append(tw)
		w += SIZE + 3.0 + tw + 6.0
	var h := maxf(SIZE, fs) + 8.0
	_badge.draw_rect(Rect2(-w * 0.5, -h * 0.5, w, h), Color(0.05, 0.07, 0.1, 0.8))
	var x := -w * 0.5 + 4.0
	for k in entries.size():
		var r: int = entries[k][0]
		var tex := _badge_texture(r)
		var sc := SIZE / maxf(tex.get_width(), tex.get_height())
		var sz := tex.get_size() * sc
		# Tier 2 / 3 goods get a soft blue / purple halo behind the icon (none for tier 1).
		TierGlow.draw_halo(_badge, Vector2(x + SIZE * 0.5, 0.0), SIZE * 0.5, r)
		_badge.draw_texture_rect(tex, Rect2(Vector2(x + (SIZE - sz.x) * 0.5, -sz.y * 0.5), sz), false, GameData.res(r)["tint"])
		x += SIZE + 3.0
		var base := Vector2(x, fs * 0.36)
		_badge.draw_string_outline(font, base, str(entries[k][1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color.BLACK)
		_badge.draw_string(font, base, str(entries[k][1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
		x += widths[k] + 6.0


## Icon textures are kept in a member: a draw call holds no reference, so a texture
## loaded inside _draw_badge and kept only in a local would be freed (white box).
func _badge_texture(r: int) -> Texture2D:
	if not _badge_tex.has(r):
		_badge_tex[r] = load(GameData.res(r)["icon"])
	return _badge_tex[r]
