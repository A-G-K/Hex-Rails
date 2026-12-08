extends Node2D
## Composition root. Builds the world, rail network, economy and UI, runs the game
## loop and the yearly tax, and exposes the player actions that tools and panels call
## (place_track, place_station, place_train, route editing, bulldoze, signs...).

var economy: Economy
var logistics: Logistics
var world: WorldMap
var network: TrackNetwork
var controller: BuildController
var camera: CameraRig
var fx: FxLayer
var sfx: Sfx
var screen_bob: ScreenBob
var hud: Hud

var stations := {}  # Vector2i -> Station
var trains: Array[Train] = []
var town_labels: Array[TownLabel] = []
var selected_train: Train
## Simulation speed: 0 = paused, else one of config speed.steps. See sim_delta().
var speed := 1.0

var _station_layer: Node2D
var _label_layer: Node2D
var _train_layer: Node2D
var _next_train_number := 1
var _label_timer := 0.0
var _info_timer := 0.0
var _speed_before_pause := 1.0


func _ready() -> void:
	randomize()
	Config.ensure_loaded()
	UiKit.apply_default_font_size()
	# Bakes the trains' 3D views once (skipped headless); trains use 2D sprites until then.
	var views := TrainViews.new()
	views.name = "TrainViews"
	add_child(views)
	RenderingServer.set_default_clear_color(Color(0.16, 0.3, 0.52))
	speed = float(Config.value("speed.steps")[0])
	_speed_before_pause = speed
	economy = Economy.new()
	world = WorldMap.new()
	add_child(world)
	world.setup()
	network = TrackNetwork.new()
	network.map = world
	add_child(network)
	_station_layer = _layer()
	_label_layer = _layer()
	_train_layer = _layer()
	controller = BuildController.new()
	controller.main = self
	add_child(controller)
	fx = FxLayer.new()
	add_child(fx)
	camera = CameraRig.new()
	add_child(camera)
	camera.make_current()
	sfx = Sfx.new()
	add_child(sfx)
	screen_bob = ScreenBob.new()
	add_child(screen_bob)
	logistics = Logistics.new()
	logistics.economy = economy
	logistics.fx = fx
	logistics.sfx = sfx

	world.is_tile_free = func(c: Vector2i) -> bool: return not network.has(c) and not stations.has(c)
	network.train_points = func() -> PackedVector2Array:
		var pts := PackedVector2Array()
		for t in trains:
			pts.append_array(t.car_points())
		return pts
	WorldGen.generate(world)
	for town in world.towns:
		var label := TownLabel.new(town)
		_label_layer.add_child(label)
		town_labels.append(label)
		town.grew.connect(_on_town_grew.bind(town))
	camera.zoom_changed.connect(_on_zoom)

	hud = Hud.new()
	hud.main = self
	add_child(hud)
	_focus_start_town()
	hud.toast("Welcome! Lay track [1] between towns, add stations [2] and a train [3].", 6.0)


func _layer() -> Node2D:
	var n := Node2D.new()
	add_child(n)
	return n


func _focus_start_town() -> void:
	var mid := Vector2i(Hex.W / 2, Hex.H / 2)
	var best: Town = null
	for t in world.towns:
		if best == null or Hex.distance(t.center, mid) < Hex.distance(best.center, mid):
			best = t
	camera.position = Hex.center(best.center) if best else Hex.center(mid)
	camera.set_zoom_level(0.6)


func _on_zoom(z: float) -> void:
	var s := clampf(0.8 / z, 1.0, 4.0)
	for label in town_labels:
		label.set_zoom_scale(s)


func _on_town_grew(step: Dictionary, town: Town) -> void:
	fx.bubble(Hex.center(town.center), "%s grew to level %d!" % [town.name, int(step["level"])], Color(1.0, 0.9, 0.4), 22)
	hud.toast("%s grew! It now trades tier %d goods." % [town.name, int(step["unlocks_tier"])], 4.0)
	sfx.play("year")


# ---------------------------------------------------------------- loop

## Game time that passes this frame: real delta times the speed (0 while paused).
## Everything that simulates (towns, economy and year clock, trains) must use this;
## camera, input, UI and effects keep real time so they work while paused.
func sim_delta(delta: float) -> float:
	return delta * speed


func _process(real_delta: float) -> void:
	var delta := sim_delta(real_delta)
	for town in world.towns:
		town.tick(delta)
	_label_timer -= real_delta
	if _label_timer <= 0.0:
		_label_timer = 0.5
		for label in town_labels:
			label.refresh()
	if economy.advance(delta):
		_end_year()
	hud.update_top()
	_info_timer -= real_delta
	if _info_timer <= 0.0:
		_info_timer = 0.25
		hud.refresh_info()


func upkeep_now() -> int:
	return GameData.upkeep_for(economy.year, trains.size(), stations.size(), network.tile_count(), network.signs.size())


func _end_year() -> void:
	var tax := economy.tax()
	var upkeep := upkeep_now()
	var rep := {
		"year": economy.year, "income": economy.year_stats["income"], "construction": economy.year_stats["construction"],
		"refunds": economy.year_stats["refunds"], "deliveries": economy.year_stats["deliveries"],
		"tax": tax, "upkeep": upkeep, "due": tax + upkeep, "money_before": economy.money,
		"trains": trains.size(), "stations": stations.size(), "track": network.tile_count(), "signs": network.signs.size(),
	}
	controller.dragging = false
	controller.flush_drag_cost()
	get_tree().paused = true
	sfx.play("year")
	var paid := economy.pay_year_end(tax, upkeep)
	rep["money_after"] = economy.money if paid else economy.money - rep["due"]
	rep["totals"] = economy.totals.duplicate()
	hud.show_year_dialog(rep, not paid)


func continue_after_year() -> void:
	sfx.play("close")
	hud.close_year_dialog()
	economy.start_next_year()
	get_tree().paused = false


func restart() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()


## Speed bar and Space: 0 pauses the simulation, or one of config speed.steps.
func set_speed(s: float) -> bool:
	if s != 0.0 and not Config.value("speed.steps").has(s) and not Config.value("speed.steps").has(int(s)):
		hud.toast("That speed isn't available.")
		sfx.play("error")
		return false
	if s > 0.0:
		_speed_before_pause = s
	speed = s
	hud.set_speed(s)
	sfx.play("select")
	return true


## Space: pause, or resume at the speed used before pausing.
func toggle_pause() -> void:
	set_speed(_speed_before_pause if speed == 0.0 else 0.0)


func is_sim_paused() -> bool:
	return speed == 0.0


func toggle_finances() -> void:
	hud.toggle_finances()
	sfx.play("open")


# ---------------------------------------------------------------- money

func try_spend(cost: int, where: Vector2, bubble := true) -> bool:
	if not economy.spend(cost):
		hud.toast("Not enough money! Need %s." % GameData.format_money(cost))
		sfx.play("error")
		return false
	if bubble:
		fx.bubble(where, "-" + GameData.format_money(cost), Color(1.0, 0.45, 0.4), 18)
	return true


func give_refund(amount: int, where: Vector2) -> void:
	economy.refund(amount)
	fx.bubble(where, "+" + GameData.format_money(amount), Color(0.7, 0.9, 1.0), 18)


func _refund_of(cost_key: String) -> int:
	return int(Config.integer(cost_key) * Config.num("refund_rate"))


# ---------------------------------------------------------------- building

## Lay track on one tile; it links up with neighbouring track automatically.
func place_track(c: Vector2i) -> bool:
	if network.has(c):
		return true
	if not world.can_hold_track(c):
		hud.toast("Track can't be built on mountains or towns.")
		sfx.play("error")
		return false
	var cost := world.track_cost(c)
	if not try_spend(cost, Hex.center(c), false):
		return false
	controller.add_drag_cost(cost, Hex.center(c))
	network.add_tile(c)
	screen_bob.pulse(Hex.center(c))
	sfx.play("build")
	return true


## Build two adjacent tiles (they auto-connect). Used by scripted play and tests.
func build_edge(a: Vector2i, b: Vector2i) -> bool:
	return Hex.dir_between(a, b) >= 0 and place_track(a) and place_track(b)


func place_station(c: Vector2i) -> Station:
	if not network.has(c):
		hud.toast("Stations must be placed on a track tile.")
		sfx.play("error")
		return null
	if stations.has(c):
		hud.toast("There is already a station here.")
		sfx.play("error")
		return null
	if not try_spend(Config.integer("costs.station"), Hex.center(c)):
		return null
	var town := world.town_near(c)
	var base := town.name if town else "Depot"
	var station_name := base
	var n := 2
	while stations.values().any(func(s): return s.display_name == station_name):
		station_name = "%s %d" % [base, n]
		n += 1
	var st := Station.new()
	_station_layer.add_child(st)
	st.setup(c, town, station_name)
	stations[c] = st
	screen_bob.pulse(Hex.center(c))
	sfx.play("place")
	if town:
		hud.toast("%s now serves %s." % [st.display_name, town.name], 2.5)
	else:
		hud.toast("%s isn't near a town: use it as an interchange (Drop off) or a waypoint." % st.display_name, 4.0)
	return st


func place_train(c: Vector2i) -> Train:
	if not network.has(c):
		hud.toast("Trains must be placed on a track tile.")
		sfx.play("error")
		return null
	if not try_spend(Config.integer("costs.train"), Hex.center(c)):
		return null
	var t := Train.new()
	t.world = self
	t.number = _next_train_number
	_next_train_number += 1
	t.cell = c
	_train_layer.add_child(t)
	trains.append(t)
	screen_bob.pulse(Hex.center(c))
	sfx.play("place")
	controller.set_tool(BuildController.Tool.SELECT)
	select_train(t)
	controller.begin_stop_pick(t, 2)
	hud.toast("Train placed! Click a station for stop A, then one for stop B.", 5.0)
	return t


func place_sign(c: Vector2i) -> bool:
	if network.connected_dirs(c).is_empty():
		hud.toast("Signs go on track tiles that connect to other track.")
		sfx.play("error")
		return false
	if not network.signs.has(c) and not try_spend(Config.integer("costs.sign"), Hex.center(c)):
		return false
	network.cycle_sign(c)
	screen_bob.pulse(Hex.center(c))
	sfx.play("build")
	return true


func bulldoze(c: Vector2i) -> void:
	if stations.has(c):
		var st: Station = stations[c]
		for t in trains:
			t.forget_station(st)
		stations.erase(c)
		st.queue_free()
		give_refund(_refund_of("costs.station"), Hex.center(c))
		screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
		sfx.play("build")
		_after_route_change()
		return
	if network.signs.has(c):
		network.remove_sign(c)
		give_refund(_refund_of("costs.sign"), Hex.center(c))
		screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
		sfx.play("build")
		return
	if not network.has(c):
		return
	for t in trains:
		if t.cell == c or t.next_cell == c:
			hud.toast("A train is on this track. Move or sell it first.")
			sfx.play("error")
			return
	network.remove_tile(c)
	give_refund(_refund_of("costs.track"), Hex.center(c))
	screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
	sfx.play("build")


# ---------------------------------------------------------------- trains & routes

func add_stop(t: Train, st: Station) -> bool:
	if not t.add_stop(st):
		hud.toast("That station is already the stop before or after this one.")
		sfx.play("error")
		return false
	sfx.play("select")
	_after_route_change()
	return true


func remove_stop(t: Train, i: int) -> void:
	t.remove_stop(i)
	sfx.play("close")
	_after_route_change()


func cycle_stop_mode(t: Train, i: int) -> void:
	t.cycle_stop_mode(i)
	sfx.play("select")
	_after_route_change()


## Add/remove a resource on a stop's pick-up or drop-off list (kind: Train.PICKUP / DROPOFF).
func toggle_stop_resource(t: Train, i: int, kind: String, r: int) -> void:
	t.toggle_stop_resource(i, kind, r)
	sfx.play("select")
	_after_route_change()



func sell_train(t: Train) -> void:
	trains.erase(t)
	give_refund(_refund_of("costs.train"), t.position)
	if selected_train == t:
		deselect()
	if controller.pick_train == t:
		controller.cancel_pick()
	t.queue_free()


## Distance to the closest other train (trains slow down to pass each other).
func nearest_train_distance(t: Train) -> float:
	var best := INF
	for other in trains:
		if other != t:
			best = minf(best, other.position.distance_to(t.position))
	return best


func _after_route_change() -> void:
	if hud.info_content is TrainPanel:
		hud.info_content.rebuild_stops()
	hud.refresh_info()
	controller.queue_redraw()


# ---------------------------------------------------------------- selection

func select_train(t: Train) -> void:
	deselect()
	selected_train = t
	t.selected = true
	hud.show_info(TrainPanel.new(self, t))
	sfx.play("select")


func select_station_or_town(town: Town, st: Station) -> void:
	deselect()
	hud.show_info(StationPanel.new(self, town, st))
	sfx.play("select")


func deselect() -> void:
	if selected_train and is_instance_valid(selected_train):
		selected_train.selected = false
	selected_train = null
	controller.cancel_pick()
	hud.hide_info()
	controller.queue_redraw()


func select_at(pos: Vector2, c: Vector2i) -> void:
	var best: Train = null
	var best_d := 45.0
	for t in trains:
		var d := t.position.distance_to(pos + Vector2(0, 14))
		if d < best_d:
			best = t
			best_d = d
	if best:
		select_train(best)
	elif stations.has(c):
		var st: Station = stations[c]
		select_station_or_town(st.town, st)
	elif world.town_at.has(c):
		select_station_or_town(world.town_at[c], null)
	else:
		deselect()
