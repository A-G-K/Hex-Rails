class_name Train
extends Node2D
## A train running a looped list of route stops. Each stop either STOPs (brakes, moves
## cargo, waits) or PASSes through (moves the same cargo instantly as it rolls through,
## without braking or waiting). Every stop has two resource lists:
##   pickup  - what to load here (only if a later stop will take it)
##   dropoff - what to unload here (sold to the town as far as it wants it; the rest is
##             stored at the station up to its cap)
## The player fills both lists by hand in the train panel; new stops start empty, so a
## train carries nothing until told what to pick up.
## Cargo handling happens in Logistics; this script moves and animates the train.

## WAITING: holding on a tile because the next station is occupied by another train.
enum State { IDLE, MOVING, LOADING, NO_ROUTE, WAITING }
enum StopMode { STOP, PASS }
const MODE_NAMES := ["Stop", "Pass through"]
const PICKUP := "pickup"
const DROPOFF := "dropoff"
const NO_CELL := Vector2i(-1, -1)

const CARRIAGE_GAP := 42.0   # distance along the track between cars (2D fallback, screen px)
# Model lengths along their forward axis (model units), from the .glb position-accessor
# bounds in assets/trains/models/: carriages 2.7, locomotives 2.4-2.8 (largest used).
const CAR_MODEL_LEN := 2.7
const LOCO_MODEL_LEN := 2.8
const MODEL_GAP_MARGIN := 4.0   # ground px between model ends
const TRAIL_STEP := 4.0
const PASS_LOOKAHEAD_TILES := 4   # tiles of the plan checked for other trains (slow to pass)

var world  # Main: provides network, logistics, train_conflict_distance()
var number := 0
var cell: Vector2i            # last tile reached
var next_cell := NO_CELL
var progress := 0.0
var speed := 0.0
## {station, mode, pickup: {res: true}, dropoff: {res: true}}
var stops: Array[Dictionary] = []
var stop_index := 0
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
var _load_time := 0.5
var _wait := 0.0
var _tiles_left := 0
var _plan: Array[Vector2i] = []        # path from `cell` to the current stop, set by _pick_next
var _prev_cell := NO_CELL              # the tile we were on before `cell`
var _corner_curve: Array = []          # [[angle degrees, speed factor], ...] sorted by angle
var _lookahead := 2                    # tiles of the plan checked for corners
var _terrain_factor := {}              # GameData.Terrain value -> speed factor
var _holds := {}                       # Station -> true once the train has reached its tile
var _blocked: Station                  # the occupied station a WAITING train is held for
var _yield_station: Station            # a station we gave up waiting for: enter it regardless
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
var _badge_key := ""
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
	_lookahead = Config.integer("train.corner_lookahead_tiles")
	_build_speed_tables()
	position = world.network.anchor(cell)
	_trail.append(position)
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


func default_mode(st: Station) -> StopMode:
	return StopMode.STOP if st.town else StopMode.PASS


## Append a stop. Refuses a station that would sit next to itself in the loop.
func add_stop(st: Station) -> bool:
	if not stops.is_empty() and (stops[-1]["station"] == st or (stops.size() > 1 and stops[0]["station"] == st)):
		return false
	if stops.size() == 1 and stops[0]["station"] == st:
		return false
	stops.append({"station": st, "mode": default_mode(st),
		"pickup": {}, "dropoff": {}})
	if state == State.IDLE:
		stop_index = stops.size() - 1 if stops.size() == 1 else stop_index
		state = State.MOVING
	return true


func remove_stop(i: int) -> void:
	if i < 0 or i >= stops.size():
		return
	stops.remove_at(i)
	if i < stop_index:
		stop_index -= 1
	if stop_index >= stops.size():
		stop_index = 0
	if stops.is_empty():
		state = State.IDLE
	elif state == State.NO_ROUTE:
		state = State.MOVING


## Move stop i one place earlier (dir -1) or later (dir +1) in the loop, keeping stop_index on
## the same stop. Returns false (changing nothing) if i or dir is invalid or the move would put
## the same station next to itself in the loop (cyclically).
func move_stop(i: int, dir: int) -> bool:
	var j := i + dir
	if absi(dir) != 1 or i < 0 or i >= stops.size() or j < 0 or j >= stops.size():
		return false
	var tmp := stops[i]
	stops[i] = stops[j]
	stops[j] = tmp
	var n := stops.size()
	if n > 1:
		for k in n:
			if stops[k]["station"] == stops[(k + 1) % n]["station"]:
				stops[j] = stops[i]  # undo
				stops[i] = tmp
				return false
	if stop_index == i:
		stop_index = j
	elif stop_index == j:
		stop_index = i
	return true


## Drop every stop at this station (used when the station is bulldozed).
func forget_station(st: Station) -> void:
	_holds.erase(st)
	if _blocked == st:
		_blocked = null
	if _yield_station == st:
		_yield_station = null
	for i in range(stops.size() - 1, -1, -1):
		if stops[i]["station"] == st:
			remove_stop(i)


func cycle_stop_mode(i: int) -> void:
	stops[i]["mode"] = (int(stops[i]["mode"]) + 1) % MODE_NAMES.size()


## Resources a stop picks up / drops off right now (kind is PICKUP or DROPOFF).
func stop_resources(i: int, kind: String) -> Array:
	return stops[i][kind].keys()


## True when no stop picks anything up (the train will run empty).
func picks_up_nothing() -> bool:
	for i in stops.size():
		if not stop_resources(i, PICKUP).is_empty():
			return false
	return true


## Add or remove one resource on a stop's pick-up or drop-off list.
func toggle_stop_resource(i: int, kind: String, r: int) -> void:
	var stop: Dictionary = stops[i]
	if stop[kind].has(r):
		stop[kind].erase(r)
	else:
		stop[kind][r] = true


## Goods stop i can load: its town's products, goods stored at its station, goods any
## other stop (of any train) drops off at that station, plus whatever is already on
## its pick-up list. Sorted by resource index. Pass-through stops have the same options.
func pickup_options(i: int) -> Array:
	var stop: Dictionary = stops[i]
	var out := {}
	var st: Station = stop["station"]
	if st.town:
		for r in st.town.production:
			out[r] = true
	for lot in st.storage:
		out[lot["res"]] = true
	var all_trains: Array = world.trains if world else [self]
	for other in all_trains:
		for j in other.stops.size():
			if other.stops[j]["station"] == st and not (other == self and j == i):
				for r in other.stop_resources(j, DROPOFF):
					out[r] = true
	for r in stop[PICKUP]:
		out[r] = true
	return _sorted_keys(out)


## Goods this train can unload at stop i: what it picks up at its other stops, what is
## on board now, plus whatever is already on the stop's drop-off list.
func dropoff_options(i: int) -> Array:
	var stop: Dictionary = stops[i]
	var out := {}
	for j in stops.size():
		if j != i:
			for r in stop_resources(j, PICKUP):
				out[r] = true
	for lot in cargo:
		out[lot["res"]] = true
	for r in stop[DROPOFF]:
		out[r] = true
	return _sorted_keys(out)


## Goods a station "has": what its town makes or wants, and what is stored there.
static func station_goods(st: Station) -> Dictionary:
	var out := {}
	if st.town:
		for r in st.town.production:
			out[r] = true
		for r in st.town.demand:
			out[r] = true
	for lot in st.storage:
		out[lot["res"]] = true
	return out


## The goods the cargo lists show for stop i: those this station has (made, wanted or
## stored) that another station on the route also has, plus anything already ticked
## here or on board, so it can be unticked. Pass-through stops are treated the same.
func shared_goods(i: int) -> Array:
	var here: Station = stops[i]["station"]
	var mine := station_goods(here)
	var others := {}
	for j in stops.size():
		if stops[j]["station"] != here:
			others.merge(station_goods(stops[j]["station"]))
	var out := {}
	for r in mine:
		if others.has(r):
			out[r] = true
	for kind in [PICKUP, DROPOFF]:
		for r in stops[i][kind]:
			out[r] = true
	for lot in cargo:
		out[lot["res"]] = true
	return _sorted_keys(out)


## Every good the cargo list shows for stop i (pick-up options + drop-off options).
func cargo_options(i: int) -> Array:
	var out := {}
	for r in pickup_options(i) + dropoff_options(i):
		out[r] = true
	return _sorted_keys(out)


static func _sorted_keys(d: Dictionary) -> Array:
	var k := d.keys()
	k.sort()
	return k


func current_station() -> Station:
	return stops[stop_index]["station"] if stop_index < stops.size() else null


func status_text() -> String:
	var st := current_station()
	if stops.is_empty() or st == null:
		return "Idle - add route stops"
	match state:
		State.LOADING:
			return "Turning around" if _turning else "Loading at %s" % st.display_name
		State.WAITING:
			return "Waiting for station"
		State.NO_ROUTE:
			return "No route to %s!" % st.display_name
		State.IDLE:
			return "Idle"
		_:
			return "Heading to %s" % st.display_name


# ---------------------------------------------------------------- movement

func _process(real_delta: float) -> void:
	# Game time (scaled by the speed bar, 0 while paused); see Main.sim_delta.
	var delta: float = world.sim_delta(real_delta)
	_smoke.speed_scale = maxf(world.speed, 0.001)
	match state:
		State.LOADING:
			speed = 0.0
			_wait -= delta
			if _wait <= 0.0:
				if not _turned and _needs_turnaround():
					# Leaving back the way we came: spend extra time reversing (station stays held).
					_turned = true
					_turning = true
					_wait = Config.num("train.turnaround_seconds")
				else:
					_turning = false
					_advance_stop()
					state = State.MOVING
		State.WAITING:
			speed = 0.0
			_wait -= delta
			if _blocked == null or not _station_busy(_blocked):
				state = State.MOVING
			elif _wait <= 0.0:
				# Gave up waiting: go in anyway (the claim in _pick_next takes the station over).
				_yield_station = _blocked
				state = State.MOVING
		State.NO_ROUTE:
			speed = 0.0
			_wait -= delta
			if _wait <= 0.0:
				state = State.MOVING
		State.MOVING:
			_move(delta)
		State.IDLE:
			speed = 0.0
			_release_all()
	_animate(delta)
	_refresh_badge()


func _advance_stop() -> void:
	if not stops.is_empty():
		stop_index = (stop_index + 1) % stops.size()


func _exit_tree() -> void:
	_release_all()


# ---------------------------------------------------------------- station occupancy

## A station other than this train holds right now.
func _station_busy(st: Station) -> bool:
	return is_instance_valid(st) and is_instance_valid(st.occupant) and st.occupant != self


## The occupied station standing on tile c, if we must wait for it (null if free or yielded).
func _blocker(c: Vector2i) -> Station:
	var st: Station = world.stations.get(c)
	if st == null or st == _yield_station or not _station_busy(st):
		return null
	return st


## Take the station on tile c (if any) as we head in, replacing any train we gave up waiting for.
func _claim(c: Vector2i) -> void:
	var st: Station = world.stations.get(c)
	if st == null:
		return
	st.occupant = self
	if not _holds.has(st):
		_holds[st] = false
	if st == _yield_station:
		_yield_station = null


## Let go of stations we have left (or never reached because the plan changed).
func _update_holds() -> void:
	for st in _holds.keys():
		if not is_instance_valid(st):
			_holds.erase(st)
		elif cell == st.cell:
			_holds[st] = true
		elif _holds[st] or next_cell != st.cell:
			_release(st)


func _release(st: Station) -> void:
	_holds.erase(st)
	if is_instance_valid(st) and st.occupant == self:
		st.occupant = null


func _release_all() -> void:
	for st in _holds.keys():
		_release(st)


## Whether leaving the current STOP station for the next stop means going back the way we came.
func _needs_turnaround() -> bool:
	if stops.size() < 2 or _prev_cell == NO_CELL:
		return false
	var nxt: Station = stops[(stop_index + 1) % stops.size()]["station"]
	if nxt.cell == cell:
		return false
	var path: Array[Vector2i] = world.network.find_path(cell, nxt.cell)
	return path.size() >= 2 and path[1] == _prev_cell


func _move(delta: float) -> void:
	if stops.is_empty():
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
	if stops[stop_index]["mode"] == StopMode.STOP:
		# Brake so we come to rest exactly at the stop.
		var dist_left := (_tiles_left - progress) * seg
		target_speed = minf(target_speed, sqrt(2.0 * _brake * maxf(dist_left, 0.0)) + 25.0)
	if _plan.size() > 2 and _blocker(_plan[2]) != null:
		# The station after next tile is occupied: be ready to stop at the end of this segment.
		target_speed = minf(target_speed, sqrt(2.0 * _brake * (1.0 - progress) * seg) + 25.0)
	# Slow down to pass other trains; start braking early enough to be at passing
	# speed by the time they are within passing distance. Two trains heading at each
	# other close the gap twice as fast, hence the factor of 2.
	var pass_speed := _max_speed * Config.num("train.passing_speed_factor")
	var slow_zone := Config.num("train.passing_distance") + 2.0 * (speed * speed - pass_speed * pass_speed) / (2.0 * _brake) + 8.0
	if world.train_conflict_distance(self) < maxf(slow_zone, Config.num("train.passing_distance")):
		target_speed = minf(target_speed, pass_speed)
	if speed < target_speed:
		speed = minf(target_speed, speed + _accel * delta)
	else:
		speed = maxf(target_speed, speed - _brake * delta)
	var step := speed * delta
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
		_update_holds()
		world.network.bob_tile(cell)  # the tile dips under the train and springs back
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


## Choose the next tile toward the current stop. Returns false if we arrived or have no route.
func _pick_next() -> bool:
	for guard in stops.size() + 1:
		var stop: Dictionary = stops[stop_index]
		var st: Station = stop["station"]
		if cell == st.cell:
			if stop["mode"] == StopMode.PASS and guard < stops.size():
				# Rolling through: move cargo instantly, no braking, no wait.
				world.logistics.handle_stop(self, stop_index)
				update_cars()
				_advance_stop()
				continue
			_arrive()
			return false
		var path: Array[Vector2i] = world.network.find_path(cell, st.cell)
		if path.size() < 2:
			state = State.NO_ROUTE
			_wait = 1.0
			return false
		var busy := _blocker(path[1])
		if busy != null:
			# One train per station: hold on this tile until it is free (or we run out of patience).
			state = State.WAITING
			speed = 0.0
			_wait = Config.num("train.station_wait_timeout")
			_blocked = busy
			_plan = []
			return false
		_plan = path
		next_cell = path[1]
		_tiles_left = path.size() - 1
		_blocked = null
		_claim(next_cell)
		_update_holds()
		_straighten_trail_for(next_cell)
		return true
	return false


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
	state = State.LOADING
	speed = 0.0
	_wait = _load_time
	_turned = false
	_turning = false
	var here: Station = stops[stop_index]["station"]
	if not _holds.has(here) and not _station_busy(here):
		here.occupant = self  # e.g. a train placed straight onto its station
		_holds[here] = true
	_update_holds()
	world.logistics.handle_stop(self, stop_index)
	update_cars()
	bounce()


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


## Distance to the closest train in `others` that is in our way, else INF. A train is in
## our way when its current or next tile lies on our planned path (the first
## PASS_LOOKAHEAD_TILES tiles after our own tile, plus our tile itself), so trains on
## separate track never slow each other, while oncoming trains on shared track do. Only
## trains in front of us (by our heading) count, so a follower doesn't slow its leader.
## `_plan` starts at `cell` and is re-planned at every tile; it is empty while waiting.
func conflict_distance(others: Array) -> float:
	var ahead: Array[Vector2i] = [cell]
	if next_cell != NO_CELL:
		ahead.append(next_cell)
	for i in range(1, mini(_plan.size(), PASS_LOOKAHEAD_TILES + 1)):
		if not ahead.has(_plan[i]):
			ahead.append(_plan[i])
	var best := INF
	for other in others:
		if other == self or not is_instance_valid(other):
			continue
		if not (ahead.has(other.cell) or (other.next_cell != NO_CELL and ahead.has(other.next_cell))):
			continue
		# A train behind us (a follower on our tile or the one before it) never makes us slow.
		if _heading != Vector2.ZERO and (other.position - position).dot(_heading) <= 0.0:
			continue
		best = minf(best, other.position.distance_to(position))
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
	var key := str(badge_entries())
	if key != _badge_key:
		_badge_key = key
		_badge.queue_redraw()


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
