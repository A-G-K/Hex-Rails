class_name Town
extends RefCounted
## A town: produces some resources, demands others, and grows as it is supplied.
## Growing unlocks tier 2 then tier 3 goods (see "town.growth" in config.json).

signal changed
signal grew(step: Dictionary)

enum Role { CONSUMER, PRODUCER }

var name: String
var center: Vector2i
var tiles: Array[Vector2i] = []
var level := 1
var role: int = Role.CONSUMER  # CONSUMER wants more than it makes, PRODUCER makes more than it wants
var delivered := 0     # units of demanded goods received, drives growth
var production := {}   # res -> whole units made per year (one batch)
var stock := {}        # res -> int units waiting for pickup (the batch, refilled at year end)
var demand := {}       # res -> int units still wanted this year
var demand_year := {}  # res -> int units wanted per year (the yearly quota)
var demand_cap := {}   # res -> int yearly quota (what refill_demand() refills the demand to)
var permanent := {}    # res -> true for demands gained by growing
## Shared inventory of every station of this town: cargo lots (see Cargo) that the town can't
## buy yet, capped per resource at trade.inventory_cap_per_resource. Town sells from it while
## it still wants the goods (Logistics.town_consume).
var storage: Array = []
## Money earned by selling the inventory to the town (Logistics.town_consume adds to it).
var inventory_earned := 0
## Yearly stats, reset at year end (Main._finish_year): units trains dropped into this town's
## stations, units they picked up from them, and income from selling goods to the town.
var year_imported := 0
var year_exported := 0
var year_profit := 0
## Flag look (pattern + colours), rolled in world generation. See TownFlag.
var flag := {}
## The map this town is on (set by WorldMap.add_town); used for the first-tier-2 rule.
var map: WorldMap
## res -> units the town bought this year (Town.accept adds; reset by refill_demand). Decides
## want_satisfied (must-have quotas) and how much each want grows at year end.
var bought := {}
## Must-have quota: how many of its wants must be satisfied this year (0 = none). Mirrors
## Main.quotas (set by Quotas) so the town label can show it.
var quota_need := 0


## Pass 1 of the town's economy: clears production, stock and demand (so it can be re-rolled),
## sets the role (`new_role` < 0 rolls it with town.producer_chance) and rolls the tier 1
## products (weighted by the product gradient maps at the town, see pick_product). Wants come later, from roll_wants, once every town's products are known.
func roll_makes(new_role := -1) -> void:
	for d in [production, stock, demand, demand_year, demand_cap, permanent, bought]:
		d.clear()
	if new_role < 0:
		role = Role.PRODUCER if randf() < Config.num("town.producer_chance") else Role.CONSUMER
	else:
		role = new_role
	var counts: Dictionary = Config.value("town.roles")[role_key()]
	for i in int(counts["products"]):
		if not can_add_make():
			break
		var r := pick_product(1, production.keys())
		if r >= 0:
			_add_production(r)


## A product of the given tier for this town, skipping `exclude`: weighted by rarity × the
## product gradient field at the town (GradientMaps.pick_product), or by rarity alone when the
## map has no gradients. -1 when nothing is left.
func pick_product(of_tier: int, exclude: Array) -> int:
	if map != null and map.gradients != null:
		return map.gradients.pick_product(self, GameData.resources_of_tier(of_tier), exclude)
	return GameData.pick_weighted_resource(exclude, of_tier)


## Pass 2: rolls the role's number of wants, rarity-weighted, from `available` (the goods the
## world can supply; see WorldMap.wantable_goods) minus the town's own products. `forced_want`
## >= 0 is taken first if it is in `available` and not an own product. Stops early, with fewer
## wants, when the pool runs out or the town is full (can_add_want). Call roll_makes first. `new_town` marks a town spawned after
## the start: a producer then wants nothing with chance town.new_producer_no_wants_chance
## (never when it has a forced want).
func roll_wants(available: Array, forced_want := -1, new_town := false) -> void:
	if new_town and role == Role.PRODUCER and forced_want < 0 \
			and randf() < Config.num("town.new_producer_no_wants_chance"):
		return
	var wants := int(Config.value("town.roles")[role_key()]["demands"])
	if forced_want >= 0 and wants > 0 and forced_want in available and not production.has(forced_want) \
			and not demand.has(forced_want) and can_add_want():
		_add_demand(forced_want, true)
		wants -= 1
	for i in wants:
		if not can_add_want():
			break
		var r := GameData.pick_weighted_from(available, production.keys() + demand.keys())
		if r < 0:
			break
		_add_demand(r)


## "consumer" or "producer" (the key in config town.roles).
func role_key() -> String:
	return "producer" if role == Role.PRODUCER else "consumer"


func role_name() -> String:
	return role_key().capitalize()


func _add_production(r: int) -> void:
	production[r] = _roll_production(r)
	stock[r] = production[r]


## `v` rounded to a multiple of town.amount_step, at least `min_steps` steps.
static func _to_step(v: float, min_steps := 1) -> int:
	var step := maxi(1, Config.integer("town.amount_step"))
	return maxi(min_steps, roundi(v / step)) * step


## Rolls a yearly production batch for r (a multiple of town.amount_step, at least one step).
func _roll_production(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y))


## Rolls a yearly demand quota for r (a multiple of town.amount_step, at least one step).
func _roll_demand(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y) * randf_range(0.6, 1.1))


func _add_demand(r: int, is_permanent := false) -> void:
	demand_year[r] = _roll_demand(r)
	demand_cap[r] = _quota(r)
	demand[r] = demand_cap[r]
	if is_permanent:
		permanent[r] = true


## Makes the town want r (permanently if `is_permanent`). Used by WorldMap.ensure_makes_wanted
## and add_far_want. Returns false (and changes nothing) when the town is full (can_add_want).
func add_demand(r: int, is_permanent := false) -> bool:
	if not can_add_want():
		return false
	_add_demand(r, is_permanent)
	changed.emit()
	return true


## Whether the town has room for another product: fewer than town.max_makes products and fewer
## than town.max_goods goods (products + wants) in all.
func can_add_make() -> bool:
	return production.size() < Config.integer("town.max_makes") \
			and production.size() + demand.size() < Config.integer("town.max_goods")


## Whether the town has room for another want: fewer than town.max_wants wants and fewer than
## town.max_goods goods (products + wants) in all.
func can_add_want() -> bool:
	return demand.size() < Config.integer("town.max_wants") \
			and production.size() + demand.size() < Config.integer("town.max_goods")


## How many more wants the town's role has room for: the role's demand count minus its
## non-permanent demands (never below 0).
func want_slots_free() -> int:
	var counts: Dictionary = Config.value("town.roles")[role_key()]
	return maxi(0, int(counts["demands"]) - (demand.size() - permanent.size()))


## Whole units of r the town wants per year.
func _quota(r: int) -> int:
	return _to_step(int(demand_year[r]))


## "12/yr": a whole yearly count as text (never a float).
static func per_year_text(n: int) -> String:
	return "%d/yr" % n


## Per-frame hook. Nothing accrues continuously any more: produced stock is a yearly batch
## (refill_demand), demand is refilled once a year too, and growth waits for the year end.
func tick(_delta: float) -> void:
	pass


## Year end (called by Main._finish_year, before check_growth): wants and makes grow with how
## well they were served. Each product's batch becomes old × (1 + town.make_growth_factor × share
## of last year's batch picked up), and each want's yearly amount old × (1 + town.want_growth_factor
## × share of last year's amount bought), both rounded to town.amount_step (at least one step).
## The stock is replaced by the new batch (leftover dropped), demand refilled, `bought` cleared.
## The inventory (`storage`) is NOT touched and carries into the new year.
func refill_demand() -> void:
	var make_f := Config.num("town.make_growth_factor")
	var want_f := Config.num("town.want_growth_factor")
	for r in production:
		var old := int(production[r])
		var picked := clampf(float(old - int(stock[r])) / maxf(1.0, old), 0.0, 1.0)
		production[r] = _to_step(old * (1.0 + make_f * picked))
		stock[r] = production[r]
	for r in demand:
		var cap := int(demand_cap[r])
		var got := clampf(float(bought.get(r, 0)) / maxf(1.0, cap), 0.0, 1.0)
		demand_year[r] = _to_step(int(demand_year[r]) * (1.0 + want_f * got))
		demand_cap[r] = _quota(r)
		demand[r] = demand_cap[r]
	bought.clear()
	changed.emit()


## Whether the town has bought at least quota.want_fill_share of its yearly amount of r this
## year (rounded up): what a must-have quota counts as a satisfied want.
func want_satisfied(r: int) -> bool:
	if not demand_cap.has(r):
		return false
	var needed := ceili(Config.num("quota.want_fill_share") * int(demand_cap[r]))
	return int(bought.get(r, 0)) >= needed


## How many of the town's wants are satisfied this year (see want_satisfied).
func wants_satisfied() -> int:
	var n := 0
	for r in demand:
		if want_satisfied(r):
			n += 1
	return n


## Units of r in the shared inventory.
func storage_count(r: int) -> int:
	return Cargo.total(storage, r)


## Free room for r in the shared inventory (trade.inventory_cap_per_resource per resource, a hard cap).
func storage_space(r: int) -> int:
	return maxi(0, Config.integer("trade.inventory_cap_per_resource") - storage_count(r))


## Take up to `amount` whole units of a produced resource.
func take(r: int, amount: int) -> int:
	if not stock.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(stock[r]))
	stock[r] -= n
	return n


## Deliver up to `amount` units; returns how many the town accepted. Only counts them: growth
## happens at year end (check_growth).
func accept(r: int, amount: int) -> int:
	if not demand.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(demand[r]))
	demand[r] -= n
	delivered += n
	bought[r] = int(bought.get(r, 0)) + n
	return n


func wanted(r: int) -> int:
	return int(demand.get(r, 0))


## The next growth step from config, or {} at max level.
func next_growth() -> Dictionary:
	for step: Dictionary in Config.value("town.growth"):
		if int(step["level"]) == level + 1:
			return step
	return {}


## Year end (Main._finish_year, after refill_demand): level up for every growth step whose
## deliveries_needed has been reached. Returns true if the town grew.
func check_growth() -> bool:
	var grew_any := false
	var step := next_growth()
	while not step.is_empty() and delivered >= int(step["deliveries_needed"]):
		_grow(step)
		grew_any = true
		step = next_growth()
	return grew_any


## Levels up to `step`. The new good is a product (always for the map's first tier 2 product,
## else with the step's produce_chance) or a want (only of a good some town already makes). If
## that kind doesn't fit (can_add_make / can_add_want) or has nothing to pick, the other kind is
## tried; if neither works the town levels up with no new good.
func _grow(step: Dictionary) -> void:
	level = int(step["level"])
	var t := int(step["unlocks_tier"])
	var first := t == 2 and map != null and can_add_make() and map.claim_first_tier2()
	var own := production.keys() + demand.keys()
	var make_first := first or randf() < float(step.get("produce_chance", 0.5))
	if make_first:
		if not _grow_make(t, own, first):
			_grow_want(t, own)
	elif not _grow_want(t, own):
		_grow_make(t, own, false)
	grew.emit(step)
	changed.emit()


## Growth's new product of tier t (see _grow). `first` = the map's first tier 2 product, which
## the next new town must want. False when the town is full or nothing is left to pick.
func _grow_make(t: int, own: Array, first: bool) -> bool:
	if not can_add_make():
		return false
	var r := pick_product(t, own)
	if r < 0:
		return false
	_add_production(r)
	if first:
		map.pending_want = r  # the next new town must want this new product
	elif map != null and randf() < Config.num("town.growth_far_want_chance"):
		map.add_far_want(r, self)  # else ensure_makes_wanted picks the nearest town
	return true


## Growth's new permanent want of tier t (see _grow): only a good some town already makes. False
## when the town is full or nothing is left to pick.
func _grow_want(t: int, own: Array) -> bool:
	if not can_add_want():
		return false
	var pool: Array = map.wantable_goods(t) if map != null else []
	var w := GameData.pick_weighted_from(pool, own)
	if w < 0:
		return false
	_add_demand(w, true)
	return true
