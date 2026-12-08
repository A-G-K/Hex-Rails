extends SceneTree
## Core, world and economy checks: config/JSON, hex maths, generation, tax & upkeep,
## town growth and tiers. Run: godot --headless --fixed-fps 60 --path . -s tests/test_game.gd

const U := preload("res://tests/test_util.gd")
const T := GameData.Terrain


func _initialize() -> void:
	var main = U.start_game(self)
	await process_frame
	_config_checks()
	_hex_checks(main)
	_generation_checks(main)
	_economy_checks(main)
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
			"town.growth", "finance_graph.sample_seconds", "speed.steps"]:
		U.check(Config.value(key) != null, "config has %s" % key)
	var steps: Array = Config.value("speed.steps")
	var rising := steps.size() >= 1 and float(steps[0]) > 0.0
	for i in range(1, steps.size()):
		rising = rising and float(steps[i]) > float(steps[i - 1])
	U.check(rising, "speed.steps are positive and rising: %s" % str(steps))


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
	# Churn must never remove a growth demand or add a tier 2/3 one.
	var perm := town.permanent.keys()
	for i in 20:
		town._churn_timer = 0.0
		town.tick(0.01)
	var churn_ok := perm.all(func(r): return town.demand.has(r))
	for r in town.demand:
		churn_ok = churn_ok and (GameData.tier(r) == 1 or town.permanent.has(r))
	U.check(churn_ok, "demand changes keep growth demands and only add tier 1")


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
