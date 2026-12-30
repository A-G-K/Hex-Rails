extends Node2D
## Composition root. Builds the world, rail network, economy and UI, runs the game
## loop and the yearly tax, and exposes the player actions that tools and panels call
## (place_track, place_station, train lines and their trains, bulldoze...).

var economy: Economy
var logistics: Logistics
var world: WorldMap
var network: TrackNetwork
var traffic: Traffic  # which train holds each tile, junction reservations (see Traffic)
var controller: BuildController
var camera: CameraRig
var fx: FxLayer
var sfx: Sfx
var screen_bob: ScreenBob
var hud: Hud

var stations := {}  # Vector2i (every tile of a station) -> Station
var trains: Array[Train] = []
## Every train line, oldest first. Trains are bought per line (buy_line_train).
var lines: Array[TrainLine] = []
var town_labels: Array[TownLabel] = []
## The selected line: drawn thick by the LineOverlay, its info is what the UI shows.
var selected_line: TrainLine:
	set(v):
		if v != selected_line:
			lines_stamp += 1
		selected_line = v
## Bumped whenever something the LineOverlay draws about lines changes (selection, colour, trains,
## waypoints: _after_route_change), so the overlay redraws only then (cheap per-frame check).
var lines_stamp := 0
## Draws the lines on the map; the UI sets overlay.preview_waypoints while creating or editing one.
var overlay: LineOverlay
## Towns added since the start (at year ends, or by tests); feeds GameData.towns_due.
var towns_added := 0
## Towns added at the last year end, announced when the player presses Continue.
var new_towns: Array[Town] = []
## New towns still to show in the year-start showcase (NewTownBanner), in order; see _show_next_new_town.
var _showcase: Array[Town] = []
## True while the new-town showcase runs (after Continue, before the year's dialogs).
var showcasing := false
## Town changes ({town, level, lines}, from resource_changes()) still to show in the year-start
## changes showcase, and whether it runs (the first year-start step, before the contracts).
var _changes_showcase: Array = []
var changes_showcasing := false
## Contracts auto-assigned at this year start (quota.choose false, Quotas.auto_pick: {town, need})
## still to show in the contract showcase (a red-orange NewTownBanner per town), and whether it runs.
var _contract_showcase: Array = []
var contract_showcasing := false
## The choice that is open (a ChoicePanel): "contract" (a must-have quota to accept at a year start,
## quota.choose true), "level" (a town's level-up upgrade, open_level_up) or "" (none). The game
## can't be unpaused while one is open (set_speed refuses); "level" also closes with Later.
var choice_kind := ""
## The open choice's offers: Quotas.roll_offers ({town, need}) or Upgrades.roll_level_offers
## ({id, town, title, text, ...}).
var choice_offers: Array = []
## The town whose level-up choice is open (choice_kind "level"), else null.
var level_town: Town
## The speed to restore when the level-up choice closes (it pauses the game); 0 = none.
var _level_resume_speed := 0.0
## Stock exchange: game seconds banked per Town toward its next payout (_update_stock_exchange).
var _stock_time := {}
## True while the player has hidden the open choice to look at the map (set_choices_hidden): map
## input works again until it is shown.
var choices_hidden := false
## Contracts still to accept this year start (quota.picks_per_year, counted down by choose_contract).
var _contract_picks_left := 0
## True once this year's quota warning paused the game (item: quota warning pauses once per year).
var _quota_warned := false
## Clock tick while the quota warning shows: game seconds since the last tick, and whether the
## next sound is "tock" (_update_quota_tick).
var _tick_time := 0.0
var _tick_tock := false
## Debug-only gradient heatmap over the map (show_debug_map), made on first use.
var debug_map_view: GradientDebugView
## Line whose setup screen (cargo lists) is open (open_line_setup); the game is paused meanwhile.
var setup_line: TrainLine
## Simulation speed: 0 = paused, else one of config speed.steps. See sim_delta().
var speed := 1.0
## True once the player chose to keep playing after the win year (win dialog's Continue).
var endless := false
var _pending_report := {}  # year report held back while the win dialog is open

var _station_layer: Node2D
var _label_layer: Node2D
var _train_layer: Node2D
var _next_train_number := 1
var _next_line_number := 1
var _line_click_cell := Vector2i(-1, -1)  # the tile of the last select_line_at click (clicking it again cycles)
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
var _resource_snapshot := {}  # Town -> {production, demand, level}: what towns made and wanted at the year's start
## Must-have quotas (contracts, from year quota.start_year): towns whose wants must be satisfied each
## year. Assigned at each year start (Quotas.auto_pick), or picked by the player when quota.choose
## is true (choose_contract).
var quotas := Quotas.new()
## Town level-up upgrades (open_level_up / choose_level_upgrade): rolls the offers and applies a pick.
var upgrades := Upgrades.new()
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
	traffic = Traffic.new()  # before the train layer: Traffic updates before trains move each frame
	traffic.name = "Traffic"
	traffic.main = self
	add_child(traffic)
	overlay = LineOverlay.new()
	overlay.main = self
	overlay.network = network
	add_child(overlay)
	_station_layer = _layer()
	_label_layer = _layer()
	_label_layer.z_index = 50  # town labels above trains, badges, station names and the line overlay
	_train_layer = _layer()
	controller = BuildController.new()
	controller.main = self
	add_child(controller)
	fx = FxLayer.new()
	fx.z_index = 60  # bubbles above town labels
	add_child(fx)
	camera = CameraRig.new()
	camera.input_locked = input_locked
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
	logistics.label_top = func(town: Town) -> Vector2:
		var l := label_for(town)
		return l.top_point() if l != null else Hex.center(town.center) + Vector2(0, -30)

	world.is_tile_free = func(c: Vector2i) -> bool: return not network.has(c) and not stations.has(c)
	WorldGen.generate(world)
	_refresh_paved()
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
	# Only when a preset starts contracts in year 1: the same year-start steps.
	if not choice_pending() and quotas.is_empty() and economy.year >= Config.integer("quota.start_year"):
		_begin_year_choices()
	if speed == 0.0 and _fresh_start and not choice_pending():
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
	town.level_ready.connect(func(): sfx.play("levelup"))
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


## "Due to your success, a new town has appeared: X." ("" for none).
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


## A town levelled up (its level-up choice, Upgrades.apply_level): a bubble over it.
func _on_town_grew(step: Dictionary, town: Town) -> void:
	fx.bubble(Hex.center(town.center), "%s grew to level %d!" % [town.name, int(step["level"])], Color(1.0, 0.9, 0.4), 22)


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
	_update_stock_exchange(delta)
	if not _quota_warned and quota_warning_active():
		_quota_warned = true
		set_speed(0.0)
		sfx.play("error")
		hud.toast("Must-have quotas unmet: " + QuotaFailedDialog._names(quotas.unmet_towns()), 5.0)
	_update_quota_tick(delta)
	hud.update_top()
	_info_timer -= real_delta
	if _info_timer <= 0.0:
		_info_timer = 0.25
		hud.refresh_info()


## While the quota warning shows, a clock ticks: "tick" and "tock" alternately every
## quota.tick_seconds of game time (`delta` is sim time, so faster at 2×/4× and silent while
## paused). Starts over with "tick" once the warning ends.
func _update_quota_tick(delta: float) -> void:
	if not quota_warning_active():
		_reset_quota_tick()
		return
	if delta <= 0.0:
		return
	_tick_time += delta
	var every := maxf(0.05, Config.num("quota.tick_seconds"))
	if _tick_time >= every:
		_tick_time = fmod(_tick_time, every)
		sfx.play("tock" if _tick_tock else "tick")
		_tick_tock = not _tick_tock


func _reset_quota_tick() -> void:
	_tick_time = 0.0
	_tick_tock = false


## Stock exchange upgrades: while the year clock runs, each town with any banks sim time and earns
## town_upgrades.stock_exchange.value × its stock_exchange_count() every .seconds of game time
## (Economy.earn, no units), with a "+$X" bubble over it.
func _update_stock_exchange(delta: float) -> void:
	if delta <= 0.0 or not economy.clock_started or economy.game_over:
		return
	var every := maxf(1.0, Config.num("town_upgrades.stock_exchange.seconds"))
	for town in world.towns:
		var n := town.stock_exchange_count()
		if n <= 0:
			continue
		var t: float = _stock_time.get(town, 0.0) + delta
		while t >= every:
			t -= every
			var amount := int(round(Config.num("town_upgrades.stock_exchange.value") * n))
			economy.earn(amount, 0)
			var l := label_for(town)
			var at := l.top_point() if l != null else Hex.center(town.center)
			fx.bubble(at, "+%s" % GameData.format_money(amount), Color(0.55, 1.0, 0.55), 20)
			sfx.play("coin")
		_stock_time[town] = t


func upkeep_now() -> int:
	return GameData.upkeep_for(economy.year, trains.size(), stations.size(), network.tile_count())


## This year's expected train upkeep for one line (its trains' share of the year-end bill).
func line_expenses(line: TrainLine) -> int:
	return int(round(line.trains.size() * Config.num("upkeep.train") * GameData.upkeep_multiplier(economy.year)))


## The year clock ran out: preview the bill and show the report. The tax and upkeep are NOT
## paid yet: _finish_year() pays them once the year dialog has been closed (Continue).
## A bill the player can't cover loses the game.
func _end_year() -> void:
	var failed := quotas.unmet_towns()
	if not failed.is_empty():
		# A must-have quota was missed: the game is lost before any tax is charged.
		controller.dragging = false
		controller.flush_drag_cost()
		economy.game_over = true
		get_tree().paused = true
		sfx.play("error")
		hud.show_quota_failed(failed)
		return
	var tax := economy.tax()
	var upkeep := upkeep_now()
	_year_tax = tax
	_year_upkeep = upkeep
	var rep := {
		"year": economy.year, "income": economy.year_stats["income"], "construction": economy.year_stats["construction"],
		"refunds": economy.year_stats["refunds"], "deliveries": economy.year_stats["deliveries"],
		"tax": tax, "upkeep": upkeep, "due": tax + upkeep, "money_before": economy.money,
		"profit": economy.year_profit,
		"trains": trains.size(), "stations": stations.size(), "track": network.tile_count(), "lines": lines.size(),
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
		_end_showcase()  # a lost year never shows (or keeps) the new-town showcase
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


## Close the report (Continue): finish the year (it starts paused), then show each new town in
## turn (the showcase, NewTownBanner) if towns appeared, then the year-start choices
## (_begin_year_choices).
func continue_after_year() -> void:
	if economy.game_over:
		# A lost game has no next year: never resume or show new towns, start over instead.
		new_towns = []
		restart()
		return
	sfx.play("close")
	hud.close_year_dialog()
	_finish_year()
	if economy.game_over or restarting:
		return
	if new_towns.is_empty():
		_after_showcase()
		return
	_showcase = new_towns.duplicate()
	new_towns = []
	showcasing = true
	_show_next_new_town()


## Showcase step: glide the camera to the next new town and show its banner (it calls this again
## when its time is up or it is clicked). After the last town, the year's dialogs follow.
func _show_next_new_town() -> void:
	if not showcasing or restarting:
		return
	if _showcase.is_empty():
		_end_showcase()
		_after_showcase()
		return
	var t: Town = _showcase.pop_front()
	camera.focus_on(Hex.center(t.center))
	fx.bubble(Hex.center(t.center), "New town!", TownLabel.NEW_COLOR, 22)
	sfx.play("year")
	hud.show_new_town_banner(t, _show_next_new_town)


## Stop the showcase (if running) without showing the dialogs that follow it.
func _end_showcase() -> void:
	showcasing = false
	_showcase = []
	hud.close_new_town_banner()


## After the new-town showcase: the year-start choices.
func _after_showcase() -> void:
	_begin_year_choices()


# ---------------------------------------------------------------- year-start choices

## The year start, after the new-town showcase (also year 1, from set_difficulty, when a preset starts
## contracts then). In order, each step skipped silently when it has nothing to show:
## (a) the town-changes showcase (resource_changes; the snapshot is retaken);
## (b) from quota.start_year, quota.picks_per_year contracts: assigned at random (Quotas.auto_pick)
## and shown in a red-orange banner per town (quota.choose false), or picked in a ChoicePanel
## (quota.choose true; choose_contract). The year then waits paused ("Unpause to Start the Year").
## (Towns level up during the year from their own panel: open_level_up.)
func _begin_year_choices() -> void:
	var changes := resource_changes()
	_resource_snapshot = _take_resource_snapshot()
	if changes.is_empty():
		_begin_contract_choice()
		return
	_changes_showcase = changes.duplicate()
	changes_showcasing = true
	_show_next_town_change()


## Open a ChoicePanel of `kind` ("contract" / "level") for `offers`; input is locked until it is
## hidden, a card is accepted (or, for "level", Later is pressed).
func _show_choice(kind: String, offers: Array) -> void:
	choice_kind = kind
	choice_offers = offers
	choices_hidden = false
	controller.highlight_town = null
	controller.highlight_buyer = null
	var p: ChoicePanel
	if kind == "level":
		var cards: Array = []
		for o: Dictionary in offers:
			cards.append(ChoicePanel.level_card(o))
		var t: Town = offers[0]["town"]
		p = ChoicePanel.new("LEVEL UP %s" % t.name.to_upper(), ChoicePanel.UPGRADE_COLOR, cards,
			"Level %d → %d: pick one upgrade for this town." % [t.level, t.level + 1],
			choose_level_upgrade, focus_choice, set_choices_hidden, close_level_up)
	else:
		var cards: Array = []
		for o: Dictionary in offers:
			cards.append(ChoicePanel.contract_card(o, quotas, world))
		var n := _contract_picks_left
		p = ChoicePanel.new("CHOOSE A CONTRACT", ChoicePanel.CONTRACT_COLOR, cards,
			"Pick %s. Miss a contract by the year's end and the game is lost." % ("one" if n <= 1 else "%d more" % n),
			choose_contract, focus_choice, set_choices_hidden)
	hud.show_choice_panel(p)
	hud.update_top()
	sfx.play("open")


## A choice card was clicked: glide the camera to its town (centred in the map area between the year
## panel and the choice strip), ring it (BuildController.highlight_town) and light the card.
func focus_choice(i: int) -> void:
	if not choice_pending() or i < 0 or i >= choice_offers.size():
		return
	var offer: Dictionary = choice_offers[i]
	var t: Town = offer["town"]
	controller.highlight_town = t
	if hud.choice_panel:
		hud.choice_panel.set_selected(i)
	var k := UiKit.ui_scale()
	var vp := get_viewport().get_visible_rect().size
	var top := hud.below_year() * k
	var bottom := hud.choice_panel_top() * k if not choices_hidden else vp.y
	var target_y := (top + bottom) * 0.5
	var at := Hex.center(t.center)
	camera.focus_on(at + Vector2(0.0, (vp.y * 0.5 - target_y) / camera.zoom.x))
	sfx.play("select")


# ---------------------------------------------------------------- town level-up

## The town panel's LEVEL UP! (TownLevelUp): open the gold "LEVEL UP <TOWN>" ChoicePanel with
## town_upgrades.choices upgrades (Upgrades.roll_level_offers: the same ones until one is picked).
## The game pauses while it is open; Later (close_level_up) or a pick brings the speed back. False
## (error sound) when the town can't level up, another choice or a showcase is open, or the game is over.
func open_level_up(town: Town) -> bool:
	if town == null or not is_instance_valid(town) or not town.can_level_up() or economy.game_over \
			or choice_pending() or input_locked() or get_tree().paused:
		sfx.play("error")
		return false
	var offers: Array = upgrades.roll_level_offers(town, world, Config.integer("town_upgrades.choices"))
	if offers.is_empty():
		hud.toast("No upgrade is available for %s." % town.name)
		sfx.play("error")
		return false
	level_town = town
	if speed > 0.0:
		_level_resume_speed = speed
		_apply_speed(0.0)
	_show_choice("level", offers)
	controller.highlight_town = town
	return true


## Pick level-up offer i (ChoiceAccept<i>; a Streamline card's ChoiceKeep<i>_<res> passes the good to
## keep as keep_res): Upgrades.apply_level raises the level, builds the houses and applies the effect.
## False (error sound) when no level-up choice is open, i is out of range or the pick is refused.
func choose_level_upgrade(i: int, keep_res := -1) -> bool:
	if choice_kind != "level" or i < 0 or i >= choice_offers.size():
		sfx.play("error")
		return false
	var offer: Dictionary = choice_offers[i]
	var t: Town = offer["town"]
	if not upgrades.apply_level(offer, keep_res):
		hud.toast("Pick which good to keep." if str(offer.get("id", "")) == "streamline" else "That upgrade can't be applied.")
		sfx.play("error")
		return false
	# The player saw this town's change on the card: leave it out of next year's changes showcase.
	if _resource_snapshot.has(t):
		_resource_snapshot[t] = {"production": t.production.duplicate(), "demand": t.demand_cap.duplicate(), "level": t.level}
	sfx.play("year")
	hud.toast("%s reached level %d: %s." % [t.name, t.level, str(offer.get("title", Upgrades.title(str(offer.get("id", "")))))], 4.0)
	_end_level_up()
	if label_for(t):
		label_for(t).rebuild()
	hud.refresh_info()
	return true


## The level-up choice's Later (ChoiceLater): close it with the level-up still ready (the same offers
## come back next time) and restore the speed. False when no level-up choice is open.
func close_level_up() -> bool:
	if choice_kind != "level":
		return false
	sfx.play("close")
	_end_level_up()
	return true


func _end_level_up() -> void:
	_close_choice()
	level_town = null
	var prev := _level_resume_speed
	_level_resume_speed = 0.0
	if prev > 0.0 and speed == 0.0 and not restarting:
		_apply_speed(prev)


# ---------------------------------------------------------------- contracts

## From year quota.start_year: quota.picks_per_year contracts. quota.choose false: Quotas.auto_pick
## accepts them at random and a banner per town shows each (the contract showcase); true: the
## player picks them in a ChoicePanel. Then the choices end.
func _begin_contract_choice() -> void:
	_contract_picks_left = 0
	if economy.year >= Config.integer("quota.start_year"):
		_contract_picks_left = maxi(0, Config.integer("quota.picks_per_year"))
	if _contract_picks_left > 0 and not bool(Config.value("quota.choose")):
		var picked: Array = quotas.auto_pick(world.towns, world, _contract_picks_left)
		_contract_picks_left = 0
		if picked.is_empty():
			_end_choices()
			return
		_contract_showcase = picked.duplicate()
		contract_showcasing = true
		_show_next_contract()
		return
	_offer_contracts()


## Contract showcase step: glide to the next contract town and show its red-orange banner (it calls
## this again when its time is up or it is clicked). After the last, the choices end.
func _show_next_contract() -> void:
	if not contract_showcasing or restarting:
		return
	if _contract_showcase.is_empty():
		_end_contract_showcase()
		_end_choices()
		return
	var entry: Dictionary = _contract_showcase.pop_front()
	var t: Town = entry["town"]
	camera.focus_on(Hex.center(t.center))
	sfx.play("year")
	hud.show_contract_banner(entry, _show_next_contract)


## Stop the contract showcase (if running) without showing what follows it.
func _end_contract_showcase() -> void:
	contract_showcasing = false
	_contract_showcase = []
	hud.close_new_town_banner()


func _offer_contracts() -> void:
	if _contract_picks_left <= 0:
		_end_choices()
		return
	var offers: Array = quotas.roll_offers(world.towns, world, Config.integer("quota.choices"))
	if offers.is_empty():
		_end_choices()
		return
	_show_choice("contract", offers)


## Accept contract offer i (CHOOSE A CONTRACT's ChoiceAccept<i>, quota.choose true): Quotas.accept_offer
## makes it a must-have quota for this year (and later ones while quota.additive). False (error
## sound) when no contract choice is open or i is out of range.
func choose_contract(i: int) -> bool:
	if choice_kind != "contract" or i < 0 or i >= choice_offers.size():
		sfx.play("error")
		return false
	var offer: Dictionary = choice_offers[i]
	var t: Town = offer["town"]
	quotas.accept_offer(offer)
	sfx.play("year")
	hud.toast("Contract: satisfy %d of %s's wants before the year ends." % [int(offer["need"]), t.name], 4.0)
	_contract_picks_left -= 1
	_close_choice()
	_offer_contracts()
	return true


## The choice strip's Hide (true) / Show (false): while hidden the map, camera and HUD take input
## again (input_locked), but the game still can't be unpaused until a card is accepted.
func set_choices_hidden(hidden: bool) -> void:
	if not choice_pending() or hidden == choices_hidden:
		return
	choices_hidden = hidden
	hud.set_choices_hidden(hidden)
	sfx.play("close" if hidden else "open")


## True while a choice (contract or level-up) waits for the player.
func choice_pending() -> bool:
	return choice_kind != ""


func _close_choice() -> void:
	choice_kind = ""
	choice_offers = []
	choices_hidden = false
	if controller:
		controller.highlight_town = null
		controller.highlight_buyer = null
	if hud:
		hud.close_choice_panel()


## The last year-start step is done: the year waits paused for the player ("Unpause to Start the
## Year"; in year 1 "Press Space to start").
func _end_choices() -> void:
	_close_choice()
	if not restarting and speed == 0.0 and _fresh_start:
		_show_start_hint()


## Changes showcase step: glide to the next changed town and show its TownChangeBanner (it calls
## this again when its time is up or it is clicked). After the last, the contracts follow.
func _show_next_town_change() -> void:
	if not changes_showcasing or restarting:
		return
	if _changes_showcase.is_empty():
		close_resource_changes()
		return
	var entry: Dictionary = _changes_showcase.pop_front()
	var t: Town = entry["town"]
	camera.focus_on(Hex.center(t.center))
	sfx.play("year")
	hud.show_town_change_banner(entry, _show_next_town_change)


## Stop the changes showcase (if running) without showing what follows it.
func _end_changes_showcase() -> void:
	changes_showcasing = false
	_changes_showcase = []
	hud.close_new_town_banner()


## Everything that closes a year, after the report: pay the tax and upkeep previewed in
## _end_year, start the next year (paused) and refill every town's yearly demand (towns grow only
## through their level-up, open_level_up). The year-start choices follow
## the new-town showcase (_begin_year_choices).
func _finish_year() -> void:
	if not economy.pay_year_end(_year_tax, _year_upkeep):
		restart()  # can't happen (money can't change while the tree is paused), but never resume unpaid
		return
	economy.start_next_year()
	_quota_warned = false
	_reset_quota_tick()
	for town in world.towns:
		town.refill_demand()  # the same yearly amounts again
		town.year_imported = 0
		town.year_exported = 0
		town.year_profit = 0
	for line in lines:
		line.last_year_units = line.year_units
		line.last_year_profit = line.year_profit
		line.year_units = 0
		line.year_profit = 0
		line.last_year_by_res = line.year_by_res.duplicate(true)
		line.year_by_res = {}
	get_tree().paused = false
	# Every year starts paused: the player unpauses when ready (HUD: "Unpause to Start the Year").
	set_speed(0.0)
	awaiting_year_start = true


## End the town-changes showcase now (skip the towns not shown yet), then the contracts; the
## year stays paused until the player unpauses. No-op when no changes showcase runs.
func close_resource_changes() -> void:
	if not changes_showcasing:
		return
	_end_changes_showcase()
	_begin_contract_choice()


## What each town makes and wants per year right now, to diff against at the next year's start.
func _take_resource_snapshot() -> Dictionary:
	var out := {}
	for t in world.towns:
		out[t] = {"production": t.production.duplicate(), "demand": t.demand_cap.duplicate(), "level": t.level}
	return out


## Max towns and lines per town in the year-start changes showcase.
const CHANGES_MAX_TOWNS := 3
const CHANGES_MAX_LINES := 2
## Ranking weights: a level-up beats any new good, a new good beats any amount change.
const _RANK_LEVEL := 1.0e9
const _RANK_NEW := 1.0e6


## The biggest changes since the last snapshot (the year's start), at most CHANGES_MAX_TOWNS towns
## ranked biggest first (level-up, then a new or lost good, then the largest yearly-amount
## change): [{town, level (new level if it levelled up this year end, else 0), lines: [{res,
## color, text}] (at most CHANGES_MAX_LINES, biggest first)}]. Towns with no change are left out,
## and so are towns that appeared since (the new-town showcase covers them) and `skip`.
func resource_changes(skip: Town = null) -> Array:
	var ranked := []
	for t in world.towns:
		if not _resource_snapshot.has(t) or t == skip:
			continue
		var was: Dictionary = _resource_snapshot[t]
		var cands := []  # [score, line]
		_diff_lines(cands, was["production"], t.production, "Makes", UiKit.PICKUP_COLOR)
		_diff_lines(cands, was["demand"], t.demand_cap, "Wants", UiKit.DROPOFF_COLOR)
		var level := t.level if t.level > int(was.get("level", t.level)) else 0
		if cands.is_empty() and level == 0:
			continue
		cands.sort_custom(func(a, b): return a[0] > b[0])
		var score: float = (_RANK_LEVEL * level) + (cands[0][0] if not cands.is_empty() else 0.0)
		var lines := cands.slice(0, CHANGES_MAX_LINES).map(func(c): return c[1])
		ranked.append([score, {"town": t, "level": level, "lines": lines}])
	ranked.sort_custom(func(a, b): return a[0] > b[0])
	return ranked.slice(0, CHANGES_MAX_TOWNS).map(func(e): return e[1])


## Adds [score, {res, color, text}] for each good whose yearly amount changed between `old` and
## `now`: "Makes Planks 60/yr", "No longer wants Grain", "Wants Grain 80 → 120/yr".
func _diff_lines(cands: Array, old: Dictionary, now: Dictionary, verb: String, col: Color) -> void:
	var keys := {}
	for r in old:
		keys[r] = true
	for r in now:
		keys[r] = true
	for r in keys:
		var res_name: String = GameData.res(r)["name"]
		if not old.has(r):
			cands.append([_RANK_NEW + int(now[r]), {"res": r, "color": col,
				"text": "%s %s %s" % [verb, res_name, Town.per_year_text(int(now[r]))]}])
		elif not now.has(r):
			cands.append([_RANK_NEW + int(old[r]), {"res": r, "color": col,
				"text": "No longer %s %s" % [verb.to_lower(), res_name]}])
		elif int(old[r]) != int(now[r]):
			cands.append([absf(int(now[r]) - int(old[r])), {"res": r, "color": col,
				"text": "%s %s %d → %s" % [verb, res_name, int(old[r]), Town.per_year_text(int(now[r]))]}])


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


## End the new-town showcase now: skip the towns not shown yet, then show the year's dialogs.
## Does nothing when no showcase runs.
func close_new_towns() -> void:
	if not showcasing:
		return
	_end_showcase()
	new_towns = []
	if economy.game_over:
		return
	_after_showcase()


## True while a year-start showcase runs (new towns, town changes, contracts) or a choice is shown
## (not while the player hid it): the map, camera and HUD take no player input then
## (BuildController, CameraRig, Hud's InputBlocker / ChoiceBlocker); during a showcase a click
## anywhere skips to the next banner.
func input_locked() -> bool:
	return showcasing or changes_showcasing or contract_showcasing or (choice_pending() and not choices_hidden)


## The red quota warning's condition (Hud's QuotaBanner): the year clock runs, the game isn't
## over, under quota.warn_seconds are left and some must-have quota town is still unmet.
func quota_warning_active() -> bool:
	if quotas == null or quotas.is_empty() or not economy.clock_started or economy.game_over:
		return false
	if economy.year_time_left() >= Config.num("quota.warn_seconds"):
		return false
	return not quotas.unmet_towns().is_empty()


## Debug builds only (DebugMapsButton): show gradient map `key` (GradientMaps.keys()) as a heatmap
## over the map, or hide it with "". The view is added right after WorldMap on first use.
func show_debug_map(key: String) -> void:
	if debug_map_view == null:
		if key == "":
			return
		debug_map_view = GradientDebugView.new(world)
		debug_map_view.name = "GradientDebugView"
		add_child(debug_map_view)
		move_child(debug_map_view, world.get_index() + 1)
	debug_map_view.show_map(key)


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
	_end_showcase()
	_end_changes_showcase()
	_end_contract_showcase()
	_close_choice()
	level_town = null
	_level_resume_speed = 0.0
	_contract_picks_left = 0
	hud.close_year_dialog()
	hud.close_win_dialog()
	hud.close_confirm()
	hud.close_settings()
	hud.close_quota_failed_dialog()
	hud.close_difficulty_dialog()
	get_tree().paused = false
	get_tree().reload_current_scene()


## Speed bar and Space: 0 pauses the simulation, or one of config speed.steps. Unpausing is refused
## (toast + error sound) while a year-start choice waits (choice_pending).
func set_speed(s: float) -> bool:
	if s > 0.0 and choice_pending():
		hud.toast("Pick a contract first." if choice_kind == "contract" else "Pick an upgrade or press Later first.")
		sfx.play("error")
		return false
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
	_level_resume_speed = 0.0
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


## What bulldozing something that cost `cost_key` pays back: refund_rate of its base cost (set per
## difficulty), or all of it while the simulation is paused (speed 0) when refund_full_when_paused
## is on (not on challenging). The build controller's bulldoze hover text reads this too, so the
## number shown is the number paid.
func _refund_of(cost_key: String, allow_full := true) -> int:
	return _refund_amount(Config.integer(cost_key), allow_full)


## What bulldozing something that cost `cost` pays back (the rule of _refund_of, for any amount).
func _refund_amount(cost: int, allow_full := true) -> int:
	if allow_full and is_sim_paused() and bool(Config.value("refund_full_when_paused")):
		return cost
	return int(cost * Config.num("refund_rate"))


## What bulldozing the track on c pays back: the refund of world.track_cost(c) for the tile as it
## is now, so a bridge, ocean pier or marsh build is refunded with its extra (forest and jungle
## were cleared to grass when the track was laid, so no clearing is included).
func track_refund(c: Vector2i) -> int:
	return _refund_amount(world.track_cost(c))


## What selling a train pays back: train_refund_rate of costs.train, in every difficulty and
## paused or not.
func train_refund() -> int:
	return int(Config.integer("costs.train") * Config.num("train_refund_rate"))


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
## it is a "Depot", "Depot 2", ...). A tile serving a town that already has a station joins that
## station (a town has one station; its tiles need not touch); a townless tile next to a station
## joins it. On a tile without track it lays the track first (both paid together, so it never
## builds just the track); that tile starts unlinked, like a clicked track tile, until track is
## dragged into it.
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
	var extend := station_extend_target(c)
	var town := extend.town if extend else station_town_at(c)  # null away from towns: a depot
	if not try_spend(station_cost(c), Hex.center(c)):
		return null
	if needs_track:
		network.add_tile(c)
	if extend:
		extend.add_tile(c)
		stations[c] = extend
		_sync_lines()
		_refresh_paved()
		screen_bob.pulse(Hex.center(c))
		sfx.play("place")
		return extend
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
	_sync_lines()
	_refresh_paved()
	screen_bob.pulse(Hex.center(c))
	sfx.play("place")
	return st


## The station a new station tile on c would join instead of standing alone (no tile cap):
## when c serves a town (station_town_at), that town's station if it has one; when c serves no
## town, a station next to c (town stations before depots, then the biggest). Null if c is a
## station already or there is none; the new tile is then a separate station. The UI previews with this.
func station_extend_target(c: Vector2i) -> Station:
	if stations.has(c):
		return null
	var town := station_town_at(c)
	if town != null:
		for st in station_list():
			if st.town == town:
				return st
		return null
	var best: Station = null
	for d in 6:
		var st: Station = stations.get(Hex.neighbor(c, d))
		if st == null or st == best or not st.can_extend_with(c, null):
			continue
		if best == null or (st.town != null and best.town == null) \
				or ((st.town != null) == (best.town != null) and st.tiles.size() > best.tiles.size()):
			best = st
	return best


## Concrete ground under every tile of every town station (WorldMap.set_paved); call after any
## station tile is added or removed.
func _refresh_paved() -> void:
	world.set_paved(Station.paved_cells(stations))


## The distinct stations, each once (`stations` has an entry per tile).
func station_list() -> Array[Station]:
	var out: Array[Station] = []
	for st in stations.values():
		if not out.has(st):
			out.append(st)
	return out


## What clearing the forest or jungle on c costs when bulldozing it (what laying track there
## would clear; the same WorldMap.clear_cost): 0 when there is nothing to clear, or c has track or a
## station (bulldozing those removes them instead). The bulldoze hover text reads this.
func clear_cost(c: Vector2i) -> int:
	if network.has(c) or stations.has(c) or not Hex.in_bounds(c):
		return 0
	return world.clear_cost(c)


## Remove what is on c: a station tile (asks first when it is on a line, unless `confirmed`), else
## track, else clear forest or jungle (for clear_cost). Refunds follow _refund_of. A depot may
## not be split in two; a town station's tiles need not touch, so removing one never splits it.
func bulldoze(c: Vector2i, confirmed := false) -> void:
	if stations.has(c):
		var st: Station = stations[c]
		var rest := st.tiles.filter(func(t): return t != c)
		if st.town == null and not rest.is_empty() and not Station._connected(rest):
			hud.toast("That would split the station.")
			sfx.play("error")
			return
		if not confirmed and not lines_for_station(st).is_empty():
			controller.dragging = false
			hud.show_confirm("Station %s is on a line. Bulldoze this tile anyway? %s" % [st.display_name,
				"The stop is removed from every line." if rest.is_empty() else "The stop stays while the station has other tiles."],
				func(): bulldoze(c, true), "Bulldoze")
			return
		for t in trains:
			t.forget_cell(c)
		stations.erase(c)
		st.remove_tile(c)
		if st.tiles.is_empty():
			st.queue_free()
		_sync_lines()
		_refresh_paved()
		give_refund(_refund_of("costs.station"), Hex.center(c))
		screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
		sfx.play("build")
		_after_route_change()
		return
	if not network.has(c):
		var cost := clear_cost(c)
		if cost > 0 and try_spend(cost, Hex.center(c)):
			world.clear_forest(c)
			screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
			sfx.play("build")
		return
	for line in lines:
		if line.waypoints.has(c):
			hud.toast("This track is a waypoint of %s. Remove the waypoint first." % line.title())
			sfx.play("error")
			return
	for t in trains:
		if t.cell == c or t.next_cell == c:
			hud.toast("A train is on this track. Move or sell it first.")
			sfx.play("error")
			return
	var refund := track_refund(c)  # before removal, like the hover text
	network.remove_tile(c)
	give_refund(refund, Hex.center(c))
	screen_bob.pulse(Hex.center(c), ScreenBob.REMOVE)
	sfx.play("build")


# ---------------------------------------------------------------- trains & routes

## Create a train line through `cells` (track cells in loop order; at least 2 different stops,
## every one with track, consecutive ones not on the same station, and connected by track). The line
## itself costs nothing; with config line.start_with_train it buys its first train at once (refused
## when the player can't afford costs.train). Returns the new line (selected), or null (toast + error sound).
func create_line(cells: Array) -> TrainLine:
	cells = _loop_cells(cells)
	var why := _waypoints_problem(cells)
	if why != "":
		hud.toast(why)
		sfx.play("error")
		return null
	var with_train: bool = Config.value("line.start_with_train") == true
	if with_train and economy.money < Config.integer("costs.train"):
		hud.toast("You need %s for the line's first train." % GameData.format_money(Config.integer("costs.train")))
		sfx.play("error")
		return null
	var line := TrainLine.new(_next_line_number, TrainLine.pick_color(lines))
	_next_line_number += 1
	for c in cells:
		line.waypoints.append(c)
		line.stops.append(TrainLine.make_stop(c, stations))
	lines.append(line)
	select_line(line)
	if with_train:
		buy_line_train(line)
	_after_route_change()
	return line


## Replace the line's waypoints with `cells` (loop order, same rules as create_line) and keep its
## trains: each keeps heading for its current stop if that station (or plain waypoint) is still on
## the line, else for the line's first station, and re-plans. A station that is still on the
## line keeps its pick-up / drop-off lists. Refused with a toast + error sound. True on success.
func redraw_line(line: TrainLine, cells: Array) -> bool:
	if not lines.has(line):
		return false
	cells = _loop_cells(cells)
	var why := _waypoints_problem(cells)
	if why != "":
		hud.toast(why)
		sfx.play("error")
		return false
	var old_stops: Array[Dictionary] = line.stops.duplicate()
	# Each train's current target (its station, or its plain waypoint cell), kept if still on the line.
	var old_target := {}
	for t in line.trains:
		if t.stop_index < old_stops.size():
			var os = old_stops[t.stop_index]["station"]
			old_target[t] = os if os != null else line.waypoints[t.stop_index]
	var used := {}
	line.waypoints.clear()
	line.stops.clear()
	for c in cells:
		var stop := TrainLine.make_stop(c, stations)
		var st = stop["station"]
		if st != null and not used.has(st):
			for o in old_stops:
				if o["station"] == st:
					stop = o
					break
			used[st] = true
		line.waypoints.append(c)
		line.stops.append(stop)
	line.sync_stations(stations)
	line.invalidate_routes()
	var first := line.first_station_index()
	for t in line.trains:
		t.stop_index = first
		var want = old_target.get(t)
		for i in line.size():
			if (want is Vector2i and line.waypoints[i] == want and line.stops[i]["station"] == null) \
					or (want is Station and line.stops[i]["station"] == want):
				t.stop_index = i  # still on the line: keep heading for it
				break
	_line_changed(line)
	sfx.play("select")
	_after_route_change()
	return true


## The loop list without a trailing repeat of its first cell (lines loop back to stop 1 by themselves).
func _loop_cells(cells: Array) -> Array:
	var out := cells.duplicate()
	if out.size() > 2 and out[-1] == out[0]:
		out.pop_back()
	return out


func set_line_color(line: TrainLine, c: Color) -> void:
	if line == null:
		return
	line.color = c
	lines_stamp += 1
	overlay.queue_redraw()
	_after_route_change()


## Glide the camera to the middle of the line's waypoints (zoom unchanged).
func focus_line(line: TrainLine) -> void:
	if line == null or line.waypoints.is_empty():
		return
	var sum := Vector2.ZERO
	for c in line.waypoints:
		sum += Hex.center(c)
	camera.focus_on(sum / line.waypoints.size())


func focus_cell(c: Vector2i) -> void:
	camera.focus_on(Hex.center(c))


## "" if `cells` can be a line's waypoints, else why not (a toast text). Two neighbouring
## waypoints (last → first too) may not be tiles of one station, and the line needs 2+ different
## stops (a station counts once), so no leg has zero length.
func _waypoints_problem(cells: Array) -> String:
	if cells.size() < 2:
		return "A line needs at least 2 waypoints."
	for i in cells.size():
		var c: Vector2i = cells[i]
		if not network.has(c):
			return "Waypoints must be on track."
		if c == cells[(i + 1) % cells.size()]:
			return "Neighbouring waypoints must differ."
	var distinct := {}  # a station counts once, a plain waypoint by its cell
	for i in cells.size():
		var a = stations.get(cells[i])
		var b = stations.get(cells[(i + 1) % cells.size()])
		if a != null and a == b:
			return "Stops must be different stations."
		distinct[a if a != null else cells[i]] = true
	if distinct.size() < 2:
		return "Stops must be different stations."
	for i in cells.size():
		if network.find_path(cells[i], cells[(i + 1) % cells.size()]).is_empty():
			return "The waypoints aren't all connected by track."
	return ""


## Insert a waypoint on `cell` so it becomes waypoint i of the line (0..size). The cell needs track
## and a track path to its new neighbours. Refused with a toast + error sound otherwise.
func add_waypoint(line: TrainLine, i: int, cell: Vector2i) -> bool:
	if not lines.has(line) or i < 0 or i > line.size():
		return false
	var cells: Array = line.waypoints.duplicate()
	cells.insert(i, cell)
	return _apply_waypoints(line, cells, func(): line.insert_waypoint(i, cell, stations))


## Put waypoint i of the line on another track cell (its cargo lists are kept only if it is the
## same station). Refused like add_waypoint.
func move_waypoint(line: TrainLine, i: int, cell: Vector2i) -> bool:
	if not lines.has(line) or i < 0 or i >= line.size():
		return false
	var cells: Array = line.waypoints.duplicate()
	cells[i] = cell
	return _apply_waypoints(line, cells, func(): line.set_waypoint(i, cell, stations))


## Swap waypoint i with the one before (dir -1) or after (dir +1) it in the loop.
func reorder_waypoint(line: TrainLine, i: int, dir: int) -> bool:
	if not lines.has(line):
		return false
	var cells: Array = line.waypoints.duplicate()
	var j := i + dir
	if absi(dir) != 1 or i < 0 or j < 0 or i >= cells.size() or j >= cells.size():
		return false
	cells[i] = line.waypoints[j]
	cells[j] = line.waypoints[i]
	return _apply_waypoints(line, cells, func(): line.swap_waypoint(i, dir))


## Remove waypoint i. Refused (toast + error sound) if the line would have fewer than 2.
func remove_waypoint(line: TrainLine, i: int) -> bool:
	if not lines.has(line) or i < 0 or i >= line.size():
		return false
	if line.size() <= 2:
		hud.toast("A line needs at least 2 waypoints.")
		sfx.play("error")
		return false
	line.remove_waypoint(i)  # keeps each train's stop_index valid (TrainLine.remove_waypoint)
	_line_changed(line)
	sfx.play("close")
	_after_route_change()
	return true


func _apply_waypoints(line: TrainLine, cells: Array, apply: Callable) -> bool:
	var why := _waypoints_problem(cells)
	if why != "":
		hud.toast(why)
		sfx.play("error")
		return false
	apply.call()
	_line_changed(line)
	sfx.play("select")
	_after_route_change()
	return true


## After any edit of the line's waypoints: every train of the line drops its collision, back-off
## and reservations along the old route and follows the new one at once (Train.line_changed).
func _line_changed(line: TrainLine) -> void:
	for t in line.trains:
		if is_instance_valid(t):
			t.line_changed()


## Buy a train for the line (costs.train): it starts on the line's first station tile (the first
## waypoint if the line has no station), and the first one starts the year clock. Null if refused.
func buy_line_train(line: TrainLine) -> Train:
	if not lines.has(line):
		return null
	var idx := line.first_station_index()
	# Always exactly on the first stop's tile (the waypoint cell); trains bought together queue
	# there and each unloads/loads carriage by carriage in turn (Train._pick_next waits).
	var c: Vector2i = line.waypoints[idx]
	if not try_spend(Config.integer("costs.train"), Hex.center(c)):
		return null
	var t := Train.new()
	t.world = self
	t.number = _next_train_number
	_next_train_number += 1
	t.cell = c
	t.line = line
	t.stop_index = idx
	t.state = Train.State.MOVING
	_train_layer.add_child(t)
	trains.append(t)
	line.trains.append(t)
	economy.clock_started = true  # the year (and tax) clock starts with the first train
	screen_bob.pulse(Hex.center(c))
	sfx.play("place")
	_after_route_change()
	return t


## Sell the line's newest train (pays train_refund_rate of costs.train). False if it has none.
func sell_line_train(line: TrainLine) -> bool:
	if not lines.has(line) or line.trains.is_empty():
		sfx.play("error")
		return false
	_remove_train(line.trains[-1], true)
	sfx.play("close")
	_after_route_change()
	return true


func _remove_train(t: Train, refund: bool) -> void:
	lines_stamp += 1  # the line may now have no trains (overlay tag)
	trains.erase(t)
	if t.line:
		t.line.trains.erase(t)
	if refund:
		give_refund(train_refund(), t.position)
	t.queue_free()


## Delete a line and sell its trains (each refunded like sell_line_train).
func delete_line(line: TrainLine) -> void:
	if not lines.has(line):
		return
	for t in line.trains.duplicate():
		_remove_train(t, true)
	lines.erase(line)
	if selected_line == line:
		selected_line = null
	if setup_line == line:
		setup_line = null
		_resume_after_setup()
	sfx.play("close")
	_after_route_change()


## Add/remove a resource on stop i's pick-up or drop-off list of the line (kind: TrainLine.PICKUP /
## DROPOFF). Only station stops carry cargo; a plain waypoint is refused.
func toggle_stop_resource(line: TrainLine, i: int, kind: String, r: int) -> void:
	if not lines.has(line) or i < 0 or i >= line.size() or line.station_at(i) == null:
		sfx.play("error")
		return
	line.toggle_stop_resource(i, kind, r)
	sfx.play("select")
	_after_route_change()


## Lines whose stops include station st.
func lines_for_station(st: Station) -> Array[TrainLine]:
	var out: Array[TrainLine] = []
	for line in lines:
		if line.has_station(st):
			out.append(line)
	out.sort_custom(func(a, b): return a.created_order > b.created_order)
	return out


## Lines that stop at any station of `town`.
func lines_for_town(town: Town) -> Array[TrainLine]:
	var out: Array[TrainLine] = []
	for line in lines:
		for s in line.stops:
			if s["station"] != null and s["station"].town == town:
				out.append(line)
				break
	out.sort_custom(func(a, b): return a.created_order > b.created_order)
	return out


## Lines that run over track cell c (its path or waypoint), newest first.
func lines_at(c: Vector2i) -> Array[TrainLine]:
	var out: Array[TrainLine] = []
	for line in lines:
		if line.covers(network, c):
			out.append(line)
	out.sort_custom(func(a, b): return a.created_order > b.created_order)
	return out


## Re-read the station under every waypoint (after stations were built or bulldozed).
func _sync_lines() -> void:
	for line in lines:
		line.sync_stations(stations)


## Distance to the closest other train that is in t's way (see Train.conflict_distance).
func train_conflict_distance(t: Train) -> float:
	return t.conflict_distance(trains)


func _after_route_change() -> void:
	lines_stamp += 1
	hud.refresh_info()
	controller.queue_redraw()


# ---------------------------------------------------------------- selection

## Select a line (null deselects the line): the overlay draws it thick and opaque.
func select_line(line: TrainLine, keep_click_cell := false) -> void:
	selected_line = line if line != null and lines.has(line) else null
	if not keep_click_cell:
		_line_click_cell = Vector2i(-1, -1)
	if selected_line:
		sfx.play("select")
		var shown = hud.info_content
		if not (shown is LinePanel and shown.line == selected_line):
			hud.show_info(LinePanel.new(self, selected_line))  # the Line panel on the right
	controller.queue_redraw()
	hud.refresh_info()


## The tile of the last select_line_at click, or (-1, -1) (the Line panel's "Line k of n here").
func line_click_cell() -> Vector2i:
	return _line_click_cell


## A click on track cell c: the first click picks the newest line running over it; clicking the
## same tile again cycles to the next-newest, wrapping. Returns the line, or null (nothing selected
## or changed) if no line runs there.
func select_line_at(c: Vector2i) -> TrainLine:
	var here := lines_at(c)
	if here.is_empty():
		_line_click_cell = Vector2i(-1, -1)
		return null
	var pick := here[0]
	if c == _line_click_cell and selected_line != null and here.has(selected_line):
		pick = here[(here.find(selected_line) + 1) % here.size()]
	_line_click_cell = c
	select_line(pick, true)
	return pick


## Open the setup screen (cargo lists of every stop) for the line: selects it and pauses the game
## until the screen closes (end_line_setup). Refused while another line's setup is open.
func open_line_setup(line: TrainLine) -> bool:
	if line == null or not lines.has(line):
		return false
	if setup_line == line:
		return true
	if setup_line != null:
		hud.toast("Finish setting up the line first.")
		sfx.play("error")
		return false
	select_line(line)
	if speed > 0.0:
		# Setting up pauses the game; end_line_setup resumes it if the player hasn't touched the
		# speed since (set_speed clears _setup_resume_speed).
		_setup_resume_speed = speed
		_apply_speed(0.0)
	setup_line = line
	hud.show_line_setup(line)
	return true


## The setup screen closed: resume the speed it paused (the Hud calls this).
func end_line_setup() -> void:
	setup_line = null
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


func select_station_or_town(town: Town, st: Station) -> void:
	deselect()
	hud.show_info(StationPanel.new(self, town, st))
	sfx.play("select")


## Clear every selection (the line, the info panel).
func deselect() -> void:
	selected_line = null
	_line_click_cell = Vector2i(-1, -1)
	hud.hide_info()
	controller.queue_redraw()


## A click with no tool on world position `pos` / cell c: a train or track selects a line (see
## select_line_at), a station or town opens its info panel, empty ground deselects.
func select_at(pos: Vector2, c: Vector2i) -> void:
	if setup_line:
		return  # the setup screen is open: it owns the screen
	var best: Train = null
	var best_d := 45.0
	for t in trains:
		var d := t.position.distance_to(pos + Vector2(0, 14))
		if d < best_d:
			best = t
			best_d = d
	if best and best.line:
		select_line(best.line)
	elif stations.has(c):
		var st: Station = stations[c]
		select_station_or_town(st.town, st)
	elif world.town_at.has(c):
		select_station_or_town(world.town_at[c], null)
	elif select_line_at(c) == null:
		deselect()
