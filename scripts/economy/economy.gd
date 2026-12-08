class_name Economy
extends RefCounted
## Money, the yearly clock, tax/upkeep, and the income/expense history for the graph.

var money := 0
var year := 1
var year_time := 0.0
var game_time := 0.0
var game_over := false
var year_stats := {}
var totals := {"income": 0, "spent": 0, "tax": 0, "upkeep": 0, "deliveries": 0}
## Closed history buckets for the finance graph: {start, income, expense}
var history: Array[Dictionary] = []

var _bucket := {}


func _init() -> void:
	money = Config.integer("start_money")
	_reset_year_stats()
	_bucket = {"start": 0.0, "income": 0, "expense": 0}


func _reset_year_stats() -> void:
	year_stats = {"income": 0, "construction": 0, "refunds": 0, "deliveries": 0}


func year_seconds() -> float:
	return Config.num("year_seconds")


## Advance the clock. Returns true when the year has run out.
func advance(delta: float) -> bool:
	game_time += delta
	year_time += delta
	var step := Config.num("finance_graph.sample_seconds")
	while game_time >= _bucket["start"] + step:
		history.append(_bucket)
		_bucket = {"start": _bucket["start"] + step, "income": 0, "expense": 0}
	return year_time >= year_seconds()


## History including the bucket still being filled.
func history_with_current() -> Array[Dictionary]:
	var out := history.duplicate()
	out.append(_bucket)
	return out


func can_afford(cost: int) -> bool:
	return money >= cost


func spend(cost: int) -> bool:
	if money < cost:
		return false
	money -= cost
	year_stats["construction"] += cost
	totals["spent"] += cost
	_bucket["expense"] += cost
	return true


func refund(amount: int) -> void:
	money += amount
	year_stats["refunds"] += amount
	totals["spent"] -= amount
	_bucket["expense"] -= amount


func earn(amount: int, units: int) -> void:
	money += amount
	year_stats["income"] += amount
	year_stats["deliveries"] += units
	totals["income"] += amount
	totals["deliveries"] += units
	_bucket["income"] += amount


func tax() -> int:
	return GameData.tax_for_year(year)


func tax_rise() -> int:
	return GameData.tax_for_year(year + 1) - GameData.tax_for_year(year)


## Pay the year-end bill. Returns false (and ends the game) if there isn't enough money.
func pay_year_end(tax_due: int, upkeep_due: int) -> bool:
	var due := tax_due + upkeep_due
	if money < due:
		game_over = true
		return false
	money -= due
	totals["tax"] += tax_due
	totals["upkeep"] += upkeep_due
	totals["spent"] += due
	_bucket["expense"] += due
	return true


func start_next_year() -> void:
	year += 1
	year_time = maxf(0.0, year_time - year_seconds())
	_reset_year_stats()
