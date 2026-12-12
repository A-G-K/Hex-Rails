class_name Town
extends RefCounted
## A town: produces some resources, demands others, and grows as it is supplied.
## Growing unlocks tier 2 then tier 3 goods (see "town.growth" in config.json).

signal changed
signal grew(step: Dictionary)

var name: String
var center: Vector2i
var tiles: Array[Vector2i] = []
var level := 1
var delivered := 0     # units of demanded goods received, drives growth
var production := {}   # res -> units per minute
var stock := {}        # res -> float units waiting for pickup
var demand := {}       # res -> float units wanted right now
var demand_rate := {}  # res -> units per minute the demand grows
var demand_cap := {}   # res -> max outstanding demand
var permanent := {}    # res -> true for demands gained by growing (never replaced)

var _churn_timer := 0.0


## Rolls the town's tier 1 products and demands (again, if called twice).
func setup_economy() -> void:
	for d in [production, stock, demand, demand_rate, demand_cap, permanent]:
		d.clear()
	var p: Array = Config.value("town.initial_products")
	for i in randi_range(int(p[0]), int(p[1])):
		var r := GameData.pick_weighted_resource(production.keys(), 1)
		if r >= 0:
			_add_production(r)
	var d: Array = Config.value("town.initial_demands")
	for i in randi_range(int(d[0]), int(d[1])):
		var r := GameData.pick_weighted_resource(production.keys() + demand.keys(), 1)
		if r >= 0:
			_add_demand(r)
	_churn_timer = _churn_delay()


func _churn_delay() -> float:
	var range_s: Array = Config.value("town.demand_change_seconds")
	return randf_range(float(range_s[0]), float(range_s[1]))


func _add_production(r: int) -> void:
	var rate: Vector2 = GameData.res(r)["rate"]
	production[r] = randf_range(rate.x, rate.y)
	stock[r] = randf_range(0.0, 20.0)


func _add_demand(r: int, is_permanent := false) -> void:
	var rate: Vector2 = GameData.res(r)["rate"]
	demand_rate[r] = randf_range(rate.x, rate.y) * randf_range(0.6, 1.1)
	demand_cap[r] = demand_rate[r] * randf_range(2.5, 4.0)
	demand[r] = demand_cap[r] * randf_range(0.3, 1.0)
	if is_permanent:
		permanent[r] = true


func tick(delta: float) -> void:
	var cap := Config.num("town.stock_cap")
	for r in production:
		stock[r] = minf(cap, stock[r] + production[r] * delta / 60.0)
	for r in demand:
		demand[r] = minf(demand_cap[r], demand[r] + demand_rate[r] * delta / 60.0)
	if not Config.value("town.demand_changes"):
		return  # towns keep their wants (config town.demand_changes false)
	_churn_timer -= delta
	if _churn_timer <= 0.0:
		_churn_timer = _churn_delay()
		# Everyday (tier 1) demands shift over time; demands gained by growing stay.
		var churnable := demand.keys().filter(func(r): return not permanent.has(r))
		if churnable.size() > 1:
			var old: int = churnable.pick_random()
			demand.erase(old)
			demand_rate.erase(old)
			demand_cap.erase(old)
		var r := GameData.pick_weighted_resource(production.keys() + demand.keys(), 1)
		if r >= 0:
			_add_demand(r)
		changed.emit()


## Take up to `amount` whole units of a produced resource.
func take(r: int, amount: int) -> int:
	if not stock.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(stock[r]))
	stock[r] -= n
	return n


## Deliver up to `amount` units; returns how many the town accepted.
func accept(r: int, amount: int) -> int:
	if not demand.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(demand[r]))
	demand[r] -= n
	delivered += n
	_check_growth()
	return n


func wanted(r: int) -> int:
	return int(demand.get(r, 0.0))


## The next growth step from config, or {} at max level.
func next_growth() -> Dictionary:
	for step: Dictionary in Config.value("town.growth"):
		if int(step["level"]) == level + 1:
			return step
	return {}


func _check_growth() -> void:
	var step := next_growth()
	while not step.is_empty() and delivered >= int(step["deliveries_needed"]):
		_grow(step)
		step = next_growth()


func _grow(step: Dictionary) -> void:
	level = int(step["level"])
	var t := int(step["unlocks_tier"])
	var r := GameData.pick_weighted_resource(production.keys() + demand.keys(), t)
	if r >= 0:
		if randf() < float(step.get("produce_chance", 0.5)):
			_add_production(r)
		else:
			_add_demand(r, true)
	grew.emit(step)
	changed.emit()
