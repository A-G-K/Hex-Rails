extends SceneTree
## Everything together: the bot plays three years while the test adds an interchange
## (drop-off + collect trains), a one-way sign, a stopover and ocean track.
## Invariants are checked every frame; screenshots at the end when SHOT is set.
## Headless:   godot --headless --fixed-fps 60 --path . -s tests/test_all.gd
## With shots: SHOT=<dir> xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/test_all.gd

const U := preload("res://tests/test_util.gd")
const Bot := preload("res://tests/bot.gd")
const YEARS := 3

var main
var bot
var shot_dir := OS.get_environment("SHOT")

var sign_violations := 0
var pass_stops := 0
var accounting_errors := 0
var years_seen := 0
var collected := 0      # units the collector picked up at the depot
var delivered := 0      # units the collector sold at its town
var _last_cell := {}    # Train -> Vector2i
var _pass_station: Station
var _depot: Station
var _collector: Train
var _collector_prev := 0


func _initialize() -> void:
	main = U.start_game(self)
	await process_frame
	bot = Bot.new()
	bot.setup(main)
	main.economy.money = 40000
	var start_money: int = main.economy.money
	for i in 3:
		bot.build_best_route()
	U.check(bot.routes.size() >= 2, "bot built %d routes" % bot.routes.size())
	_add_interchange()
	_add_sign_and_stopover()
	_add_ocean_track()
	Engine.time_scale = 8.0
	var think := 0.0
	while years_seen < YEARS:
		await process_frame
		_check_invariants(start_money)
		if paused:
			if main.hud.dialog != null:
				years_seen += 1
				if not bot.handle_year_end():
					break
			continue
		think -= Engine.time_scale / 60.0
		if think <= 0.0:
			think = 20.0
			bot.build_best_route()
	Engine.time_scale = 1.0
	U.check(not main.economy.game_over, "survived %d years with everything running" % years_seen)
	U.check(sign_violations == 0, "no train ever left a signed tile against its arrow")
	U.check(pass_stops == 0, "no train stopped at a pass-through stop")
	U.check(accounting_errors == 0, "money always equals start + income - spending, and the graph totals match")
	var grown: Array = main.world.towns.filter(func(t): return t.level > 1)
	var higher := 0
	for t: Town in main.world.towns:
		higher += (t.production.keys() + t.demand.keys()).filter(func(r): return GameData.tier(r) >= 2).size()
	U.check(grown.size() > 0 and higher > 0, "towns grew (%d) and tier 2+ goods appeared (%d)" % [grown.size(), higher])
	var stuck: Array = main.trains.filter(func(t): return t.state == Train.State.NO_ROUTE)
	U.check(stuck.size() <= 1, "trains aren't stuck without a route (%d stuck)" % stuck.size())
	U.check(collected > 0 and delivered > 0, "interchange worked: collector picked up %d at the depot and delivered %d" % [collected, delivered])
	await _screenshots()
	U.finish(self)


func _add_interchange() -> void:
	var r0: Dictionary = bot.routes[0]
	var a: Town = r0["a"]
	var b: Town = r0["b"]
	var sa: Station = bot.town_station[a]
	# Search outward over free land for the nearest tile outside any town's catchment,
	# then lay a spur to it from town A's station.
	var prev := {sa.cell: sa.cell}
	var queue: Array[Vector2i] = [sa.cell]
	var head := 0
	var c := Vector2i(-1, -1)
	while head < queue.size():
		var cur := queue[head]
		head += 1
		if cur != sa.cell and main.world.town_near(cur) == null:
			c = cur
			break
		for n in Hex.neighbors(cur):
			if not prev.has(n) and main.world.is_land(n) and not main.network.has(n) and not main.world.town_at.has(n):
				prev[n] = cur
				queue.append(n)
	var spur: Array[Vector2i] = []
	var walk := c
	while walk != sa.cell:
		spur.push_front(walk)
		walk = prev[walk]
	var from: Vector2i = sa.cell
	for tile in spur:
		main.place_track(tile, from)
		from = tile
	_depot = main.place_station(c)
	U.check(_depot != null and _depot.town == null, "depot built away from towns")
	var r: int = a.production.keys()[0]
	if not b.demand.has(r):
		b._add_demand(r, true)
	var feeder: Train = main.place_train(sa.cell)
	main.controller.cancel_pick()
	main.add_stop(feeder, sa)
	main.add_stop(feeder, _depot)
	main.cycle_stop_mode(feeder, 1)
	main.toggle_stop_resource(feeder, 0, Train.PICKUP, r)
	main.toggle_stop_resource(feeder, 1, Train.DROPOFF, r)
	U.check(feeder.stops[1]["mode"] == Train.StopMode.STOP and feeder.stop_resources(1, Train.DROPOFF) == [r],
		"feeder: pick up %s at town A -> drop off at depot" % GameData.res_name(r))
	_collector = main.place_train(_depot.cell)
	main.controller.cancel_pick()
	main.add_stop(_collector, _depot)
	main.add_stop(_collector, bot.town_station[b])
	main.cycle_stop_mode(_collector, 0)
	main.toggle_stop_resource(_collector, 0, Train.PICKUP, r)
	main.toggle_stop_resource(_collector, 1, Train.DROPOFF, r)
	U.check(_collector.stops[0]["mode"] == Train.StopMode.STOP, "collector: pick up at depot -> drop off at town B")


func _add_sign_and_stopover() -> void:
	var r1: Dictionary = bot.routes[1]
	var tr: Train = r1["train"]
	var path: Array[Vector2i] = main.network.find_path(tr.stops[0]["station"].cell, tr.stops[1]["station"].cell)
	var mid := path[path.size() / 2]
	_pass_station = main.stations.get(mid)
	if _pass_station == null:
		_pass_station = main.place_station(mid)
	var b_station: Station = tr.stops[1]["station"]
	main.remove_stop(tr, 1)
	main.add_stop(tr, _pass_station)
	main.add_stop(tr, b_station)
	while tr.stops[1]["mode"] != Train.StopMode.PASS:
		main.cycle_stop_mode(tr, 1)
	U.check(tr.stops.size() == 3 and tr.stops[1]["mode"] == Train.StopMode.PASS, "route 1 now has a stopover")
	# A sign on route 0's line; route 0's trains only run the line one way afterwards,
	# so give them a loop back: the bot's later routes and the stuck-train check cover this.
	var t0: Train = bot.routes[0]["train"]
	var p0: Array[Vector2i] = main.network.find_path(t0.stops[0]["station"].cell, t0.stops[1]["station"].cell)
	var s_cell := p0[p0.size() / 2]
	var toward_b := Hex.dir_between(s_cell, p0[p0.size() / 2 + 1])
	main.place_sign(s_cell)
	while main.network.signs[s_cell] != toward_b:
		main.place_sign(s_cell)
	# Remove it again after a while so route 0 isn't blocked forever (checked below).
	_sign_cell = s_cell


var _sign_cell := Vector2i(-1, -1)


func _add_ocean_track() -> void:
	for c in main.network.masks.keys():
		for n in Hex.neighbors(c):
			if main.world.terrain_at(n) == GameData.Terrain.WATER and not main.network.has(n):
				U.check(main.place_track(n, c), "ocean track added next to the network")
				return


func _check_invariants(start_money: int) -> void:
	var eco: Economy = main.economy
	if not eco.game_over and eco.money != start_money + eco.totals["income"] - eco.totals["spent"]:
		accounting_errors += 1
		if accounting_errors < 3:
			print("  accounting: money %d vs expected %d" % [eco.money, start_money + eco.totals["income"] - eco.totals["spent"]])
	if Engine.get_process_frames() % 30 == 0:
		var inc := 0
		var ex := 0
		for b in eco.history_with_current():
			inc += b["income"]
			ex += b["expense"]
		if inc != eco.totals["income"] or ex != eco.totals["spent"]:
			accounting_errors += 1
			if accounting_errors < 3:
				print("  graph: income %d/%d expense %d/%d" % [inc, eco.totals["income"], ex, eco.totals["spent"]])
	# Lift the one-way sign after the first year so both directions work again.
	if years_seen >= 1 and main.network.signs.has(_sign_cell):
		main.bulldoze(_sign_cell)
	for t: Train in main.trains:
		var last: Vector2i = _last_cell.get(t, t.cell)
		if last != t.cell and main.network.signs.has(last) and Hex.dir_between(last, t.cell) != main.network.signs[last]:
			sign_violations += 1
		_last_cell[t] = t.cell
		if t.state == Train.State.LOADING and t.stops.size() > t.stop_index and t.stops[t.stop_index]["mode"] == Train.StopMode.PASS:
			pass_stops += 1
	var now := Cargo.total(_collector.cargo)
	if _collector.state == Train.State.LOADING:
		if _collector.current_station() == _depot and now > _collector_prev:
			collected += now - _collector_prev
		elif _collector.current_station() != _depot and now < _collector_prev:
			delivered += _collector_prev - now
	_collector_prev = now


func _screenshots() -> void:
	if shot_dir == "":
		return
	main.hud.close_year_dialog()
	paused = false
	main.camera.position = Vector2(Hex.W * Hex.TILE_W, Hex.H * Hex.ROW_H) * 0.5
	main.camera.set_zoom_level(0.14)
	for i in 5:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(shot_dir + "/all_overview.png")
	main.camera.position = _depot.position
	main.camera.set_zoom_level(0.7)
	for i in 30:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(shot_dir + "/all_depot.png")
	main.toggle_finances()
	for i in 5:
		await process_frame
	var chart: FinanceChart = main.hud.finance_panel.chart
	var cr := chart.get_global_rect()
	var p := cr.position + Vector2(cr.size.x * 0.55, cr.size.y * 0.4)
	Input.warp_mouse(p)
	var ev := InputEventMouseMotion.new()
	ev.position = p
	ev.global_position = p
	Input.parse_input_event(ev)
	for i in 5:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(shot_dir + "/all_finances.png")
