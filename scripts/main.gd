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
## Towns added since the start (at year ends, or by tests); feeds GameData.towns_due.
var towns_added := 0
## Towns added at the last year end, announced when the player presses Continue.
var new_towns: Array[Town] = []
## Train being set up (stop picking, then the cargo dialog), after placing it or Add
## route. It stays selected but its panel is hidden until end_setup().
var setup_train: Train
## Simulation speed: 0 = paused, else one of config speed.steps. See sim_delta().
var speed := 1.0
## True once the player chose to keep playing after the win year (win dialog's Continue).
var endless := false
var _pending_report := {}  # year report held back while the win dialog is open

var _station_layer: Node2D
var _label_layer: Node2D
var _train_layer: Node2D
var _next_train_number := 1
var _label_timer := 0.0
var _info_timer := 0.0
var _speed_before_pause := 1.0
## True from the paused start (speed.start_paused) until the player first resumes: Tab and
## Space both resume at the first speed step.
var _fresh_start := false
## Speed to restore when train setup ends, if setup (not the player) paused the game; 0 = none.
var _setup_resume_speed := 0.0
## What the year-end report charged (previewed in _end_year, paid in _finish_year).
var _year_tax := 0
var _year_upkeep := 0
## Open ModalDialogs: the first one pauses the speed (restored when the last closes).
var _modal_count := 0
var _modal_resume_speed := 0.0
## True from the start of a new year (after its dialogs) until the player first unpauses; the
## HUD shows "Unpause to Start the Year" meanwhile.
var awaiting_year_start := false
## Set before the scene is added (tests): don't show the difficulty dialog, play on normal.
var skip_difficulty := false
var _resource_snapshot := {}  # Town -> {production, demand}: what towns made and wanted at the year's start
var restarting := false  # set by restart(): the old scene must not simulate before it is freed


func _ready() -> void:
	randomize()
	Config.ensure_loaded()
	Settings.ensure_loaded()
	if skip_difficulty:
		Config.set_difficulty("normal")
	UiKit.apply_default_font_size()
	# Bakes the trains' 3D views once (skipped headless); trains use 2D sprites until then.
	var views := TrainViews.new()
	views.name = "TrainViews"
	add_child(views)
	RenderingServer.set_default_clear_color(Color(0.16, 0.3, 0.52))
	speed = float(Config.value("speed.steps")[0])
	_speed_before_pause = speed
	if Config.value("speed.start_paused"):
		speed = 0.0
		_fresh_start = true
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
	logistics.town_storage_changed.connect(func(town: Town):
		var l := label_for(town)
		if l:
			l.refresh())
	logistics.fx = fx
	logistics.sfx = sfx

	world.is_tile_free = func(c: Vector2i) -> bool: return not network.has(c) and not stations.has(c)
	WorldGen.generate(world)
	camera.zoom_changed.connect(_on_zoom)
	for town in world.towns:
		_add_town_label(town)

	hud = Hud.new()
	hud.main = self
	add_child(hud)
	_focus_start_towns()
	_resource_snapshot = _take_resource_snapshot()
	if not skip_difficulty:
		hud.show_difficulty()
	elif speed == 0.0:
		_show_start_hint()


## Difficulty dialog button: apply preset `preset` of data/difficulty.json (Config.set_difficulty),
## reset the starting money to its value and close the dialog.
func set_difficulty(preset: String) -> bool:
	if not Config.set_difficulty(preset):
		sfx.play("error")
		return false
	economy.money = Config.integer("start_money")
	sfx.play("select")
	hud.close_difficulty_dialog()
	hud.update_top()
	if speed == 0.0 and _fresh_start:
		_show_start_hint()
	return true


## "Press Space to start" once the HUD has been laid out, if the game is still paused.
func _show_start_hint() -> void:
	await get_tree().process_frame
	if not restarting and is_instance_valid(hud) and speed == 0.0 and _fresh_start:
		hud.toast("Press Space to start", 6.0)


func _layer() -> Node2D:
	var n := Node2D.new()
	add_child(n)
	return n


func _add_town_label(town: Town) -> TownLabel:
	var label := TownLabel.new(town)
	_label_layer.add_child(label)
	label.set_zoom_scale(clampf(0.8 / camera.zoom.x, 1.0, 4.0))
	town_labels.append(label)
	town.grew.connect(_on_town_grew.bind(town))
	return label


func label_for(town: Town) -> TownLabel:
	for label in town_labels:
		if label.town == town:
			return label
	return null


## Screen bands kept for the HUD when framing the starting towns (top bars, toolbar).
const FOCUS_TOP := 200.0
const FOCUS_BOTTOM := 260.0
const FOCUS_SIDE := 60.0


## Centres the camera on the starting towns and zooms out until all of them, with the
## labels above them, fit between the top bars and the toolbar.
func _focus_start_towns() -> void:
	if world.towns.is_empty():
		camera.position = Hex.center(Vector2i(Hex.W / 2, Hex.H / 2))
		camera.set_zoom_level(0.6)
		return
	var box := Rect2(Hex.center(world.towns[0].center), Vector2.ZERO)
	for t in world.towns:
		box = box.expand(Hex.center(t.center))
	box = box.grow_individual(Hex.TILE_W * 1.5, Hex.ROW_H * 2.5, Hex.TILE_W * 1.5, Hex.ROW_H)  # label above each town
	var vp := get_viewport().get_visible_rect().size
	var k := UiKit.ui_scale()  # the HUD bands shrink with the scaled UI
	var band := Vector2(vp.x - 2.0 * FOCUS_SIDE * k, vp.y - (FOCUS_TOP + FOCUS_BOTTOM) * k)
	var z := clampf(minf(band.x / box.size.x, band.y / box.size.y), CameraRig.MIN_ZOOM + 0.02, 0.8)
	camera.set_zoom_level(z)
	# Put the towns in the middle of the band, which sits a little above the screen centre.
	camera.position = box.get_center() + Vector2(0.0, vp.y * 0.5 - (FOCUS_TOP * k + band.y * 0.5)) / z
	camera.clamp_to_map()


## Adds up to n towns (see WorldGen.add_towns), with labels, away from stations.
## Returns the towns made.
func spawn_towns(n: int) -> Array[Town]:
	var made := WorldGen.add_towns(world, n, stations.keys())
	for t in made:
		_add_town_label(t)
	towns_added += made.size()
	return made


## "Oakford: 11 tiles NE of Millton" for the year report.
func town_description(t: Town) -> String:
	var near := world.nearest_town(t.center, t)
	if near == null:
		return t.name
	return "%s: %d tiles %s of %s" % [t.name, Hex.distance(near.center, t.center), Hex.compass(near.center, t.center), near.name]


## The heading of the new-towns dialog shown after the year-end report ("" for none).
static func new_towns_message(towns: Array) -> String:
	if towns.is_empty():
		return ""
	var names := PackedStringArray(towns.map(func(t: Town) -> String: return t.name))
	var list := names[0] if names.size() == 1 else ", ".join(names.slice(0, -1)) + " and " + names[-1]
	if names.size() == 1:
		return "Due to your success, a new town has appeared: %s." % list
	return "Due to your success, %d new towns have appeared: %s." % [names.size(), list]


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
	return 0.0 if restarting else delta * speed


func _process(real_delta: float) -> void:
	if restarting:
		return  # restart() unpaused the tree; the reload happens at the end of this frame
	var delta := sim_delta(real_delta)
	Town.year_fraction_left = economy.year_time_left() / economy.year_seconds()  # part batch for products gained by growth
	for town in world.towns:
		town.tick(delta)
		if delta > 0.0:
			logistics.town_consume(town, delta)
	_label_timer -= real_delta
	if _label_timer <= 0.0:
		_label_timer = 0.5
		for label in town_labels:
			label.refresh()
	if economy.clock_started and economy.advance(delta):
		_end_year()
	hud.update_top()
	_info_timer -= real_delta
	if _info_timer <= 0.0:
		_info_timer = 0.25
		hud.refresh_info()


func upkeep_now() -> int:
	return GameData.upkeep_for(economy.year, trains.size(), stations.size(), network.tile_count(), network.signs.size())


## The year clock ran out: preview the bill and show the report. The tax and upkeep are NOT
## paid yet: _finish_year() pays them once the year dialog (and the new-towns dialog, if
## towns appeared) have been closed. A bill the player can't cover loses the game.
func _end_year() -> void:
	var tax := economy.tax()
	var upkeep := upkeep_now()
	_year_tax = tax
	_year_upkeep = upkeep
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
	var paid := economy.money >= tax + upkeep
	if not paid:
		economy.game_over = true
	rep["money_after"] = economy.money - (tax + upkeep)
	for label in town_labels:
		label.set_new(false)
	new_towns = []
	if not paid:
		hud.close_new_towns_dialog()  # a lost year never shows (or keeps) the new-towns dialog
	if paid:
		new_towns = spawn_towns(GameData.towns_due(int(economy.totals["deliveries"]), towns_added, world.towns.size()))
		for t in new_towns:
			label_for(t).set_new(true)
	rep["new_towns"] = new_towns.map(town_description)
	rep["totals"] = economy.totals.duplicate()
	if paid and not endless and economy.year >= Config.integer("goal.win_year"):
		_pending_report = rep
		hud.show_win_dialog(economy.year)  # the report follows after Keep playing
		return
	hud.show_year_dialog(rep, not paid)


## Close the report (Continue). Opens the new-towns dialog if towns appeared (the game stays
## paused until its OK), else finishes the year.
func continue_after_year() -> void:
	if economy.game_over:
		# A lost game has no next year: never resume or show new towns, start over instead.
		new_towns = []
		restart()
		return
	sfx.play("close")
	hud.close_year_dialog()
	if new_towns.is_empty():
		_finish_year()
		return
	hud.show_new_towns(new_towns)  # stays paused until OK (close_new_towns)


## Everything that closes a year, after the dialogs: pay the tax and upkeep previewed in
## _end_year, start the next year, refill every town's yearly demand and resume.
func _finish_year() -> void:
	if not economy.pay_year_end(_year_tax, _year_upkeep):
		restart()  # can't happen (money can't change while the tree is paused), but never resume unpaid
		return
	economy.start_next_year()
	for town in world.towns:
		town.refill_demand()
	var changes := resource_changes()
	_resource_snapshot = _take_resource_snapshot()
	get_tree().paused = false
	# Every year starts paused: the player unpauses when ready (HUD: "Unpause to Start the Year").
	set_speed(0.0)
	awaiting_year_start = true
	if not changes.is_empty():
		hud.show_resource_changes(changes)


## OK on the resource-changes dialog: close it; the year stays paused until the player unpauses.
func close_resource_changes() -> void:
	sfx.play("close")
	hud.close_resource_changes_dialog()


## What each town makes and wants per year right now, to diff against at the next year's start.
func _take_resource_snapshot() -> Dictionary:
	var out := {}
	for t in world.towns:
		out[t] = {"production": t.production.duplicate(), "demand": t.demand_cap.duplicate()}
	return out


## Per town, what changed since the last snapshot (the year's start): [{town, lines: [{res, text,
## color}]}], towns with no change left out. Towns that appeared since aren't listed (the
## new-towns dialog covers them).
func resource_changes() -> Array:
	var out := []
	for t in world.towns:
		if not _resource_snapshot.has(t):
			continue
		var was: Dictionary = _resource_snapshot[t]
		var lines := []
		_diff_lines(lines, was["production"], t.production, "Now makes", "Makes", "No longer makes", UiKit.PICKUP_COLOR)
		_diff_lines(lines, was["demand"], t.demand_cap, "Now wants", "Wants", "No longer wants", UiKit.DROPOFF_COLOR)
		if not lines.is_empty():
			out.append({"town": t, "lines": lines})
	return out


func _diff_lines(lines: Array, old: Dictionary, now: Dictionary, new_text: String, change_text: String, lost_text: String, col: Color) -> void:
	var keys := {}
	for r in old:
		keys[r] = true
	for r in now:
		keys[r] = true
	var order := keys.keys()
	order.sort()
	for r in order:
		if not old.has(r):
			lines.append({"res": r, "color": col, "text": "%s %s" % [new_text, Town.per_year_text(int(now[r]))]})
		elif not now.has(r):
			lines.append({"res": r, "color": col, "text": lost_text})
		elif int(old[r]) != int(now[r]):
			lines.append({"res": r, "color": col, "text": "%s %d → %s" % [change_text, int(old[r]), Town.per_year_text(int(now[r]))]})


## Win dialog's Continue: keep playing past the goal year with no end, then show that year's
## report (the tree stays paused until its Continue).
func continue_endless() -> void:
	endless = true
	sfx.play("close")
	hud.close_win_dialog()
	hud.update_top()
	if not _pending_report.is_empty():
		var rep := _pending_report
		_pending_report = {}
		hud.show_year_dialog(rep, false)
	else:
		get_tree().paused = false


## OK on the new-towns dialog: close it, resume play and mark each new town on the map.
func close_new_towns() -> void:
	if hud.new_towns_dialog == null:
		return
	if economy.game_over:
		hud.close_new_towns_dialog()
		new_towns = []
		return
	sfx.play("close")
	hud.close_new_towns_dialog()
	_finish_year()
	for t in new_towns:
		fx.bubble(Hex.center(t.center), "New town!", TownLabel.NEW_COLOR, 22)
	new_towns = []


## A ModalDialog opened: pause the game speed (nested dialogs are counted).
func push_modal_pause() -> void:
	if _modal_count == 0 and speed > 0.0:
		_modal_resume_speed = speed
		_apply_speed(0.0)
	_modal_count += 1


## A ModalDialog closed: when the last one is gone, restore the speed unless the player or
## something else changed it meanwhile (it is still 0).
func pop_modal_pause() -> void:
	if restarting:
		return
	_modal_count = maxi(0, _modal_count - 1)
	if _modal_count == 0:
		var prev := _modal_resume_speed
		_modal_resume_speed = 0.0
		if prev > 0.0 and speed == 0.0:
			_apply_speed(prev)


func restart() -> void:
	restarting = true
	_modal_count = 0
	_modal_resume_speed = 0.0
	new_towns = []
	_pending_report = {}
	hud.close_year_dialog()
	hud.close_new_towns_dialog()
	hud.close_win_dialog()
	hud.close_confirm()
	hud.close_settings()
	hud.close_resource_changes_dialog()
	hud.close_difficulty_dialog()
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
		_fresh_start = false
		awaiting_year_start = false
	speed = s
	_modal_resume_speed = 0.0
	_setup_resume_speed = 0.0  # the player took over: setup no longer owns the pause
	hud.set_speed(s)
	sfx.play("select")
	return true


## Space: pause, or resume at the speed used before pausing.
func toggle_pause() -> void:
	set_speed(_speed_before_pause if speed == 0.0 else 0.0)  # the first resume goes to the first step


## Tab: the next speed in speed.steps after the current one, wrapping (1 → 2 → 4 → 1). When
## paused it resumes at the step after the speed used before pausing.
func cycle_speed() -> void:
	var steps: Array = Config.value("speed.steps")
	if speed == 0.0 and _fresh_start:
		set_speed(float(steps[0]))  # leaving the paused start: 1x, not the step after it
		return
	var cur := speed if speed > 0.0 else _speed_before_pause
	var i := 0
	for k in steps.size():
		if is_equal_approx(float(steps[k]), cur):
			i = k
	set_speed(float(steps[(i + 1) % steps.size()]))


func is_sim_paused() -> bool:
	return speed == 0.0


## Settings dialog: set the relative UI size (1.0 = 100% = config ui.scale; saved via
## Settings.set_ui_size) and re-lay the HUD out.
func set_ui_size(v: float) -> void:
	Settings.set_ui_size(v)
	hud.apply_ui_scale()
	sfx.play("select")


## Settings dialog: set the master volume 0..1 (saved).
func set_volume(v: float) -> void:
	Settings.set_volume(v)


## The top-left Settings button: open or close the settings dialog.
func toggle_settings() -> void:
	hud.toggle_settings()
	sfx.play("open")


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


## What bulldozing something that cost `cost_key` pays back: refund_rate of its base cost,
## or all of it while the simulation is paused (speed 0). The build controller's bulldoze
## hover text reads this too, so the number shown is the number paid.
func _refund_of(cost_key: String, allow_full := true) -> int:
	var cost := Config.integer(cost_key)
	if allow_full and is_sim_paused():
		return cost
	return int(cost * Config.num("refund_rate"))


# ---------------------------------------------------------------- building

## Lay track on one tile. It links only to `from` (the tile the player dragged from, if
## it is a neighbouring track tile), so track laid side by side stays apart. If c already
## has track and `from` is an unlinked neighbour, the two are joined for free.
func place_track(c: Vector2i, from := TrackNetwork.NO_CELL) -> bool:
	if network.has(c):
		if network.link(from, c):
			screen_bob.pulse(Hex.center(c))
			sfx.play("build")
		return true
	if not world.can_hold_track(c):
		hud.toast("Track can't be built on mountains or towns.")
		sfx.play("error")
		return false
	var cost := world.track_cost(c)
	if not try_spend(cost, Hex.center(c)):  # a "-$X" bubble per tile as it is laid
		return false
	network.add_tile(c, from)
	screen_bob.pulse(Hex.center(c))
	sfx.play("build")
	return true


## Build two adjacent tiles and link them (as a drag from a to b would).
func build_edge(a: Vector2i, b: Vector2i) -> bool:
	return Hex.dir_between(a, b) >= 0 and place_track(a) and place_track(b, a)


## Cost of a station on c: the station, plus the track under it if there is none yet.
func station_cost(c: Vector2i) -> int:
	return Config.integer("costs.station") + (0 if network.has(c) else world.track_cost(c))


## The town a station on c would serve: the nearest one with a tile within
## trade.station_build_radius of c (1 = adjacent), or null if c is too far from every town
## (the station is then a townless "Depot": storage for interchanges, or a waypoint).
func station_town_at(c: Vector2i) -> Town:
	var radius := Config.integer("trade.station_build_radius")
	var best: Town = null
	var best_d := 1 << 30
	for t in world.towns:
		for tc in t.tiles:
			var d := Hex.distance(c, tc)
			if d <= radius and d < best_d:
				best = t
				best_d = d
	return best


## Build a station on c, anywhere track can go (it serves the town next to it, if any; else
## it is a "Depot", "Depot 2", ...). On a tile without
## track it lays the track first (both paid together, so it never builds just the track);
## that tile starts unlinked, like a clicked track tile, until track is dragged into it.
func place_station(c: Vector2i) -> Station:
	if stations.has(c):
		hud.toast("There is already a station here.")
		sfx.play("error")
		return null
	var needs_track := not network.has(c)
	if needs_track and not world.can_hold_track(c):
		hud.toast("Stations can't be built on mountains or towns.")
		sfx.play("error")
		return null
	var town := station_town_at(c)  # null away from towns: a depot (interchange / waypoint)
	if not try_spend(station_cost(c), Hex.center(c)):
		return null
	if needs_track:
		network.add_tile(c)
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
	economy.clock_started = true  # the year (and tax) clock starts with the first train
	screen_bob.pulse(Hex.center(c))
	sfx.play("place")
	controller.set_tool(BuildController.Tool.SELECT)
	deselect()
	sfx.play("select")
	controller.begin_stop_pick(t, 2)  # begin_setup; the Hud's PickBanner asks for stops A and B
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


## Remove what is on c (station, then sign, then track). A station that is on any train's
## route asks first (ConfirmDialog) unless `confirmed`: its Yes calls bulldoze(c, true).
func bulldoze(c: Vector2i, confirmed := false) -> void:
	if stations.has(c):
		var st: Station = stations[c]
		if not confirmed and _station_on_route(st):
			controller.dragging = false
			hud.show_confirm("Station %s is on a train's route. Bulldoze it anyway? The stop is removed from every route." % st.display_name,
				func(): bulldoze(c, true), "Bulldoze")
			return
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


## Whether any train has station st as a stop.
func _station_on_route(st: Station) -> bool:
	for t in trains:
		for s in t.stops:
			if s["station"] == st:
				return true
	return false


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


## Move stop i of train t one place earlier (dir -1) or later (dir +1) in its loop; the train
## keeps heading for the same stop. Refused (toast + error sound) if it would put the same
## station twice in a row.
func move_stop(t: Train, i: int, dir: int) -> bool:
	if not t.move_stop(i, dir):
		hud.toast("That would put the same station twice in a row.")
		sfx.play("error")
		return false
	sfx.play("select")
	_after_route_change()
	return true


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
	if setup_train == t:
		setup_train = null
		_resume_after_setup()
	give_refund(_refund_of("costs.train", false), t.position)
	if selected_train == t:
		deselect()
	if controller.pick_train == t:
		controller.cancel_pick()
	t.queue_free()


## Distance to the closest other train that is in t's way (see Train.conflict_distance).
func train_conflict_distance(t: Train) -> float:
	return t.conflict_distance(trains)


func _after_route_change() -> void:
	hud.refresh_info()
	controller.queue_redraw()


# ---------------------------------------------------------------- selection

## Start setting up train t (BuildController.begin_stop_pick): select it (its stops are
## outlined) and hide its panel, so the centred banner and cargo dialog have the screen.
func begin_setup(t: Train) -> void:
	if selected_train and selected_train != t and is_instance_valid(selected_train):
		selected_train.selected = false
	selected_train = t
	t.selected = true
	if setup_train == null and speed > 0.0:
		# Setting up a train's cargo pauses the game; end_setup resumes it if the player
		# hasn't touched the speed since (set_speed clears _setup_resume_speed).
		_setup_resume_speed = speed
		_apply_speed(0.0)
	setup_train = t
	# Deferred: Add stop's own button lives in the panel being hidden.
	(func():
		if setup_train == t:
			hud.hide_info()).call_deferred()


## Setup of a train is over (cargo dialog closed, or picking cancelled or
## ended with nothing to ask): the train stays selected (outlined on the map).
func end_setup() -> void:
	var t := setup_train
	setup_train = null
	_resume_after_setup()


## Set the speed without the click sound or touching the speed memory (used by setup).
func _apply_speed(s: float) -> void:
	speed = s
	if s > 0.0:
		awaiting_year_start = false
	hud.set_speed(s)


## Setup paused the game: restore the speed from before, but only if it is still 0.
func _resume_after_setup() -> void:
	var prev := _setup_resume_speed
	_setup_resume_speed = 0.0
	if prev > 0.0 and speed == 0.0:
		_apply_speed(prev)


## Select train t: its stops are outlined on the map and its list row is lit.
func select_train(t: Train) -> void:
	deselect()
	selected_train = t
	t.selected = true
	sfx.play("select")


## Open the train setup screen (RouteCargoDialog) for train t: clicking a train on the map or
## the list's Setup button. Selects it and pauses the game until Done. A train with no stops
## asks for them first. Refused while another train is being set up.
func open_train_setup(t: Train) -> bool:
	if t == null or not is_instance_valid(t) or not trains.has(t):
		return false
	if (setup_train and setup_train != t) or controller.pick_train:
		hud.toast("Finish setting up the train first.")
		sfx.play("error")
		return false
	if setup_train == t:
		return true
	select_train(t)
	if t.stops.is_empty():
		controller.begin_stop_pick(t, 2)
		return true
	begin_setup(t)
	hud.show_cargo_setup(t)
	if hud.cargo_setup == null:
		end_setup()
	return true


## The train list's click: glide the camera to train t and select it. Refused while a
## train is being set up (stop picking or the setup screen).
func focus_train(t: Train) -> bool:
	if t == null or not is_instance_valid(t) or not trains.has(t):
		return false
	if setup_train or controller.pick_train:
		hud.toast("Finish setting up the train first.")
		sfx.play("error")
		return false
	camera.focus_on(t.position)
	select_train(t)
	return true


## Sell train t after asking (the train list's Sell button).
func confirm_sell_train(t: Train) -> void:
	if t == null or not is_instance_valid(t):
		return
	hud.show_confirm("Sell train #%d for %s?" % [t.number, GameData.format_money(_refund_of("costs.train", false))],
		func(): if is_instance_valid(t) and trains.has(t): sell_train(t), "Sell")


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
	if setup_train:
		return  # the setup screen is open: it owns the screen
	if best:
		open_train_setup(best)
	elif stations.has(c):
		var st: Station = stations[c]
		select_station_or_town(st.town, st)
	elif world.town_at.has(c):
		select_station_or_town(world.town_at[c], null)
	else:
		deselect()
