extends SceneTree
## Core, world and economy checks: config/JSON, hex maths, generation, tax & upkeep,
## town growth and tiers, the 3-town start and towns appearing later. Run: godot --headless --fixed-fps 60 --path . -s tests/test_game.gd

const U := preload("res://tests/test_util.gd")
const T := GameData.Terrain


func _initialize() -> void:
	var main = U.start_game(self, 0)  # the real start: only the starting towns
	await process_frame
	_config_checks()
	_start_town_checks(main)
	_hex_checks(main)
	_economy_checks(main)
	await _clock_checks(main)
	_town_rule_checks()
	_spawn_checks(main)  # fills the map up to map.town_count for the checks below
	_generation_checks(main)
	await _growth_checks(main)
	_config_override_checks(main)
	U.finish(self)


func _config_checks() -> void:
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/config.json"))
	U.check(raw != null and raw.has("resources"), "config.json parses and has a resources list")
	var res_list: Array = raw["resources"]
	U.check(res_list.size() == GameData.res_count() and res_list.size() >= 10, "all %d resources loaded" % res_list.size())
	var fields_ok := true
	for r: Dictionary in res_list:
		for k in ["id", "name", "tier", "rarity", "price", "production_per_minute", "icon"]:
			fields_ok = fields_ok and r.has(k)
		fields_ok = fields_ok and ResourceLoader.exists(r["icon"])
	U.check(fields_ok, "every resource has name, tier, rarity, price, rate and an existing icon")
	for t in [1, 2, 3]:
		U.check(GameData.resources_of_tier(t).size() > 0, "tier %d resources exist: %s" % [t, str(GameData.resources_of_tier(t).map(GameData.res_name))])
	var avg := func(t: int) -> float:
		var ps := GameData.resources_of_tier(t).map(GameData.price)
		return ps.reduce(func(a, b): return a + b, 0.0) / ps.size()
	U.check(avg.call(1) < avg.call(2) and avg.call(2) < avg.call(3), "higher tiers are worth more on average")
	for key in ["start_money", "year_seconds", "costs.track", "costs.ocean_track", "costs.sign", "tax.base", "tax.growth_per_year",
			"upkeep.train", "upkeep.growth_per_year", "train.capacity", "train.passing_speed_factor", "trade.station_storage_cap",
			"town.growth", "finance_graph.sample_seconds", "speed.steps", "towns.start_count", "towns.start_radius",
			"towns.income_per_town", "towns.min_per_year", "towns.max_per_year", "towns.min_distance", "towns.max_distance",
			"towns.near_bias", "towns.station_clearance", "economy.clock_waits_for_train",
			"economy.estimate_window_seconds", "economy.estimate_min_seconds", "town.demand_changes"]:
		U.check(Config.value(key) != null, "config has %s" % key)
	var steps: Array = Config.value("speed.steps")
	var rising := steps.size() >= 1 and float(steps[0]) > 0.0
	for i in range(1, steps.size()):
		rising = rising and float(steps[i]) > float(steps[i - 1])
	U.check(rising, "speed.steps are positive and rising: %s" % str(steps))


func _start_town_checks(main) -> void:
	var towns: Array = main.world.towns
	var mid := Vector2i(Hex.W / 2, Hex.H / 2)
	U.check(towns.size() == Config.integer("towns.start_count"), "the game starts with %d towns (got %d)" % [Config.integer("towns.start_count"), towns.size()])
	U.check(towns.all(func(t: Town) -> bool: return Hex.distance(t.center, mid) <= Config.integer("towns.start_radius")),
		"starting towns are within %d hexes of the map centre: %s" % [Config.integer("towns.start_radius"), str(towns.map(func(t): return Hex.distance(t.center, mid)))])
	var spaced := true
	for a: Town in towns:
		for b: Town in towns:
			spaced = spaced and (a == b or Hex.distance(a.center, b.center) >= Config.integer("map.town_min_spacing"))
	U.check(spaced, "starting towns keep map.town_min_spacing apart")
	U.check(WorldGen.has_trade_pair(towns), "one starting town makes something another wants")
	U.check(main.town_labels.size() == towns.size(), "every starting town has a label")
	U.check(main.towns_added == 0, "no towns added at the start")
	var vp: Vector2 = main.get_viewport().get_visible_rect().size
	var cam: CameraRig = main.camera
	var on_screen := true
	for t: Town in towns:
		var sp := (Hex.center(t.center) - cam.position) * cam.zoom.x + vp * 0.5
		on_screen = on_screen and Rect2(Vector2.ZERO, vp).grow(-40).has_point(sp)
	U.check(on_screen, "the camera starts with every starting town on screen (zoom %.2f)" % cam.zoom.x)


func _town_rule_checks() -> void:
	var ipt := Config.integer("towns.income_per_town")
	var lo := Config.integer("towns.min_per_year")
	var hi := Config.integer("towns.max_per_year")
	var cap := Config.integer("map.town_count")
	U.check(lo >= 2 and hi >= lo, "every paid year adds at least 2 towns (towns.min_per_year %d, max %d)" % [lo, hi])
	U.check(Config.value("towns.notice_seconds") == null, "the old new-towns toast timing is gone (a dialog shows them now)")
	U.check(GameData.towns_due(0, 0, 3) == lo, "no income still adds towns.min_per_year town(s)")
	U.check(GameData.towns_due(ipt * 2, 0, 3) == clampi(2, lo, hi), "one town per income_per_town earned")
	U.check(GameData.towns_due(ipt * 5, 2, 5) == clampi(3, lo, hi), "towns already added are subtracted")
	U.check(GameData.towns_due(ipt * 100, 0, 3) == hi, "at most towns.max_per_year a year")
	U.check(GameData.towns_due(ipt * 100, 0, cap) == 0 and GameData.towns_due(ipt * 100, 0, cap - 1) == 1,
		"never more than map.town_count towns")
	var dlo := Config.integer("towns.min_distance")
	var dhi := Config.integer("towns.max_distance")
	U.check(GameData.town_distance(0.0) == dlo and GameData.town_distance(1.0) == dhi, "town distance spans min..max distance")
	var rolls: Array[int] = []
	for i in 1000:
		rolls.append(GameData.town_distance(randf()))
	rolls.sort()
	U.check(rolls[500] < (dlo + dhi) / 2.0, "new towns are usually close (median %d < midpoint %.1f)" % [rolls[500], (dlo + dhi) / 2.0])
	var c := Vector2i(40, 40)
	var dirs := []
	for d in 6:
		dirs.append(Hex.compass(c, Hex.neighbor(c, d)))
	U.check(dirs == ["E", "NE", "NW", "W", "SW", "SE"], "Hex.compass names the six hex directions: %s" % str(dirs))
	U.check(Hex.compass(c, c + Vector2i(0, -4)) == "N" and Hex.compass(c, c + Vector2i(0, 4)) == "S", "Hex.compass up is N, down is S")
	U.check(_message_ok(), "new-towns notice wording")


func _message_ok() -> bool:
	var a := Town.new()
	a.name = "Oakford"
	var b := Town.new()
	b.name = "Pinebrook"
	var c := Town.new()
	c.name = "Elmgate"
	var main_script: GDScript = load("res://scripts/main.gd")
	return main_script.new_towns_message([]) == "" \
		and main_script.new_towns_message([a]) == "Due to your success, a new town has appeared: Oakford." \
		and main_script.new_towns_message([a, b]) == "Due to your success, 2 new towns have appeared: Oakford and Pinebrook." \
		and main_script.new_towns_message([a, b, c]) == "Due to your success, 3 new towns have appeared: Oakford, Pinebrook and Elmgate."


func _spawn_checks(main) -> void:
	# A short line with a station, so new towns must keep clear of track and stations.
	var run: Array = U.straight_land(main, 4)
	U.build_path(main, run)
	var st: Station = main.place_station(run[-1])
	U.check(st != null, "station for the spawn checks")
	var before: int = main.world.towns.size()
	var want: int = Config.integer("map.town_count") - before
	var made: Array[Town] = main.spawn_towns(want)
	U.check(made.size() >= want * 0.8, "spawn_towns adds towns (%d of %d asked)" % [made.size(), want])
	U.check(main.world.towns.size() == before + made.size() and main.towns_added == made.size(), "spawned towns are on the map and counted")
	U.check(main.town_labels.size() == main.world.towns.size(), "every spawned town has a label")
	var on_track := false
	var spacing_ok := true
	var clear_ok := true
	var names := {}
	for t: Town in made:
		for tc in t.tiles:
			on_track = on_track or main.network.has(tc) or main.stations.has(tc)
		for o: Town in main.world.towns:
			spacing_ok = spacing_ok and (o == t or Hex.distance(o.center, t.center) >= Config.integer("map.town_min_spacing"))
		clear_ok = clear_ok and Hex.distance(t.center, st.cell) >= Config.integer("towns.station_clearance")
	for t: Town in main.world.towns:
		names[t.name] = true
	U.check(not on_track, "new towns never cover track or stations")
	U.check(spacing_ok, "new towns keep map.town_min_spacing from every town")
	U.check(clear_ok, "new towns keep towns.station_clearance from stations")
	U.check(names.size() == main.world.towns.size(), "town names are unique")
	U.check(GameData.towns_due(1 << 30, 0, main.world.towns.size()) == 0 or made.size() < want, "a full map asks for no more towns")
	var desc: String = main.town_description(made[0]) if not made.is_empty() else ""
	U.check(desc.begins_with(made[0].name + ": ") and desc.contains(" tiles "), "town description: %s" % desc)


func _hex_checks(main) -> void:
	var bad := 0
	for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(5, 7), Vector2i(Hex.W - 1, Hex.H - 1), Vector2i(40, 33)]:
		if main.world.layer.map_to_local(c).distance_to(Hex.center(c)) > 0.5:
			bad += 1
		if main.world.layer.local_to_map(Hex.center(c) + Vector2(20, 25)) != Hex.from_pixel(Hex.center(c) + Vector2(20, 25)):
			bad += 1
	U.check(bad == 0, "hex maths matches the TileMapLayer")


func _generation_checks(main) -> void:
	var counts := [0, 0, 0, 0, 0, 0, 0]
	for t in main.world.terrain:
		counts[t] += 1
	print("terrain grass/sand/forest/mountain/water/town/river: ", counts)
	U.check(Hex.W == Config.integer("map.width") and main.world.terrain.size() == Hex.W * Hex.H, "map size comes from config (%dx%d)" % [Hex.W, Hex.H])
	U.check(counts[T.RIVER] >= 40, "rivers generated")
	U.check(main.world.towns.size() >= 15, "towns generated: %d" % main.world.towns.size())
	var only_t1 := true
	for town: Town in main.world.towns:
		for r in town.production.keys() + town.demand.keys():
			only_t1 = only_t1 and GameData.tier(r) == 1
	U.check(only_t1, "new towns only make and want tier 1 goods")
	U.check(main.town_labels.size() == main.world.towns.size(), "every town has a label")


## The year clock waits for the first train (economy.clock_waits_for_train), then keeps running.
func _clock_checks(main) -> void:
	U.check(Economy.new().clock_started == not bool(Config.value("economy.clock_waits_for_train")),
		"a new Economy's clock follows economy.clock_waits_for_train")
	var eco: Economy = main.economy
	var keep_money: int = eco.money
	eco.money = 1000000
	eco.clock_started = false
	var yt: float = eco.year_time
	var gt: float = eco.game_time
	for i in 60:
		await process_frame
	U.check(eco.year_time == yt and eco.game_time == gt and eco.year == 1,
		"with no train placed, 60 frames leave the year clock still (%.3f -> %.3f)" % [yt, eco.year_time])
	main.hud.update_top()
	U.check(main.hud._tax_label.text == Hud.WAIT_TEXT and main.hud.tax_color() == Hud.WAIT_COLOR,
		"top bar says the year waits for the first train: " + main.hud._tax_label.text)
	var line: Array = U.straight_land(main, 3)
	U.build_path(main, line)
	var t: Train = main.place_train(line[1])
	U.check(t != null and eco.clock_started, "placing the first train starts the year clock")
	main.controller.cancel_pick()
	for i in 10:
		await process_frame
	U.check(eco.year_time > yt and eco.game_time > gt, "the clock runs once a train is placed")
	main.hud.update_top()
	U.check(main.hud._tax_label.text.begins_with("Tax due in "), "top bar shows the countdown again: " + main.hud._tax_label.text)
	main.sell_train(t)
	var yt2: float = eco.year_time
	for i in 10:
		await process_frame
	U.check(eco.clock_started and eco.year_time > yt2, "selling every train doesn't stop the clock")
	for c in line:
		main.bulldoze(c)
	eco.money = keep_money
	# With the switch off, the clock runs from the start.
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/config.json"))
	raw["economy"]["clock_waits_for_train"] = false
	var path := "user://test_config_clock.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(raw))
	f.close()
	Config.load_from(path)
	U.check(Economy.new().clock_started, "economy.clock_waits_for_train false: the clock runs from the start")
	raw["economy"]["clock_waits_for_train"] = true
	f = FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(raw))
	f.close()
	Config.load_from(path)
	U.check(not Economy.new().clock_started, "economy.clock_waits_for_train true: the clock waits")
	Config.load_from(Config.PATH)


func _economy_checks(main) -> void:
	var eco: Economy = main.economy
	U.check(eco.money == Config.integer("start_money"), "start money from config")
	U.check(GameData.tax_for_year(1) == Config.integer("tax.base"), "year 1 tax = base")
	var rise := GameData.tax_for_year(2) - GameData.tax_for_year(1)
	U.check(eco.tax_rise() == rise and rise > 0, "tax rise next year: +%d" % rise)
	var u1 := GameData.upkeep_for(1, 2, 2, 10, 1)
	var expect1 := 2 * Config.num("upkeep.train") + 2 * Config.num("upkeep.station") + 10 * Config.num("upkeep.track_tile") + Config.num("upkeep.sign")
	U.check(u1 == int(round(expect1)), "upkeep formula year 1 = %d" % u1)
	var u3 := GameData.upkeep_for(3, 2, 2, 10, 1)
	U.check(u3 == int(round(expect1 * pow(Config.num("upkeep.growth_per_year"), 2))) and u3 > u1, "upkeep grows each year (%d -> %d)" % [u1, u3])
	# History buckets
	var before: int = eco.history.size()
	eco.advance(Config.num("finance_graph.sample_seconds") * 2.0 + 0.1)
	U.check(eco.history.size() == before + 2, "finance history adds a bucket per sample period")
	eco.earn(100, 5)
	var cur: Dictionary = eco.history_with_current()[-1]
	U.check(cur["income"] == 100, "earnings land in the current bucket")
	eco.spend(40)
	U.check(eco.history_with_current()[-1]["expense"] == 40, "spending lands in the current bucket")
	eco.money -= 60  # undo test money changes
	eco.year_time = 0.0
	_estimate_checks()


## Year-end estimate helpers on a fresh Economy (game time starts at 0).
func _estimate_checks() -> void:
	var e := Economy.new()
	var ys := e.year_seconds()
	U.check(e.income_rate() == 0.0 and e.projected_income() == 0 and not e.estimate_ready(),
		"estimate: no income gives rate 0, projected 0, not ready yet")
	e.advance(10.0)
	e.earn(300, 1)
	U.check(is_equal_approx(e.income_rate(), 30.0), "estimate: $300 in 10 s is $30/s (got %.2f)" % e.income_rate())
	var expect := 300 + roundi(30.0 * (ys - 10.0))
	U.check(e.projected_income() == expect, "estimate: projected income %d (got %d)" % [expect, e.projected_income()])
	U.check(e.projected_profit(1000) == expect - 1000 and e.projected_profit(1000) > 0, "estimate: profit above a small charge")
	U.check(e.projected_profit(expect + 500) == -500, "estimate: a charge above the income gives a loss")
	U.check(e.projected_money(1000) == e.money + roundi(30.0 * (ys - 10.0)) - 1000, "estimate: money after the charge")
	var r := e.income_rate()
	var p := e.projected_income()
	U.check(e.income_rate() == r and e.projected_income() == p, "estimate: unchanged while the clock is stopped (paused)")
	e.advance(0.0)
	U.check(e.income_rate() == r, "estimate: unchanged by a zero-length (paused) tick")
	U.check(not e.estimate_ready(), "estimate: not ready at 10 s")
	e.advance(Config.num("economy.estimate_min_seconds"))
	U.check(e.estimate_ready(), "estimate: ready after economy.estimate_min_seconds")
	# Old income drops out of the window.
	e.advance(Config.num("economy.estimate_window_seconds") + 2.0 * Config.num("finance_graph.sample_seconds"))
	U.check(e.income_rate() == 0.0, "estimate: income older than the window drops out (rate %.2f)" % e.income_rate())
	e.earn(500, 1)
	U.check(e.income_rate() > 0.0 and e.projected_income() > 800, "estimate: new income counts again, year income kept")


func _growth_checks(main) -> void:
	var town: Town = main.world.towns[0]
	var tiles_before := town.tiles.size()
	var step := town.next_growth()
	U.check(not step.is_empty() and int(step["level"]) == 2, "town starts at level 1 with a growth step to level 2")
	var r1: int = town.demand.keys()[0]
	var need := int(step["deliveries_needed"])
	var given := 0
	while given < need:
		town.demand[r1] = 999.0
		given += town.accept(r1, need - given)
	await process_frame
	U.check(town.level == 2, "town grows to level 2 after %d deliveries" % need)
	var t2 := (town.production.keys() + town.demand.keys()).filter(func(r): return GameData.tier(r) == 2)
	U.check(t2.size() == 1, "level 2 town gained a tier 2 product or demand: %s" % str(t2.map(GameData.res_name)))
	U.check(town.tiles.size() > tiles_before, "town built new buildings (%d -> %d tiles)" % [tiles_before, town.tiles.size()])
	var all_town := town.tiles.all(func(c): return main.world.terrain_at(c) == T.TOWN and main.world.town_at.get(c) == town)
	U.check(all_town, "new building tiles are town tiles owned by the town")
	var adjacent := true
	for c in town.tiles.slice(tiles_before):
		adjacent = adjacent and town.tiles.slice(0, tiles_before).any(func(o): return Hex.distance(o, c) == 1)
	U.check(adjacent, "new buildings are next to the existing town")
	var step3 := town.next_growth()
	while town.level < 3:
		town.demand[r1] = 999.0
		town.accept(r1, int(step3["deliveries_needed"]))
	var t3 := (town.production.keys() + town.demand.keys()).filter(func(r): return GameData.tier(r) == 3)
	U.check(town.level == 3 and t3.size() == 1, "level 3 unlocks a tier 3 good: %s" % str(t3.map(GameData.res_name)))
	U.check(town.next_growth().is_empty(), "level 3 is the max level in the default config")
	# With town.demand_changes false (the default), wants never change over time.
	U.check(Config.value("town.demand_changes") == false, "towns keep their demands by default (town.demand_changes false)")
	var kept := town.demand.keys()
	kept.sort()
	var max_s: float = float(Config.value("town.demand_change_seconds")[1])
	for i in 5:
		town.tick(max_s + 1.0)
	var after := town.demand.keys()
	after.sort()
	U.check(after == kept, "with demand_changes false a town's wants stay the same over time")
	# Churn (switched on just here) must never remove a growth demand or add a tier 2/3 one.
	Config.data["town"]["demand_changes"] = true
	var perm := town.permanent.keys()
	for i in 20:
		town._churn_timer = 0.0
		town.tick(0.01)
	var churn_ok := perm.all(func(r): return town.demand.has(r))
	for r in town.demand:
		churn_ok = churn_ok and (GameData.tier(r) == 1 or town.permanent.has(r))
	U.check(churn_ok, "demand changes keep growth demands and only add tier 1")
	Config.data["town"]["demand_changes"] = false


func _config_override_checks(main) -> void:
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/config.json"))
	raw["costs"]["track"] = 99
	raw["resources"][0]["price"] = 1234
	var path := "user://test_config.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(raw))
	f.close()
	Config.load_from(path)
	var grass := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		if main.world.terrain[i] == T.GRASS:
			grass = Hex.cell(i)
			break
	U.check(main.world.track_cost(grass) == 99, "editing costs.track in the JSON changes the track price")
	U.check(GameData.price(0) == 1234.0, "editing a resource price in the JSON changes it in game")
	Config.load_from(Config.PATH)
	U.check(main.world.track_cost(grass) == Config.integer("costs.track"), "config restored")
