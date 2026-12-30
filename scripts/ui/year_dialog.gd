class_name YearDialog
extends ModalDialog
## End-of-year report shown while the game is paused (v0.2.9: short and animated). Three big stats:
## Goods transported (YearGoods, units sold this year), Profit (YearProfit, the year's operating
## profit, green or red) and Balance (YearMoney). Everything comes in one by one (real time, runs
## while the tree is paused): the title fades in, each stat row slides in from the left
## (ui.year_row_delay apart, ui.year_row_slide_seconds each) while its number counts up, then the
## Balance row counts down from the money before payment to the money after (ui.year_money_count_seconds)
## with a red "− $X tax + upkeep" line flying off; a coin sounds at the end (red below $0 when the
## bill can't be paid; the title then reads "Bankrupt!"). Then the Details ▾ toggle (YearDetails,
## opens the old full table YearDetailsTable), the new towns, the message and the button come in.
## A click anywhere skips to the end state. Offers Continue (DialogButton), or a new game when bankrupt.

const GOOD := Color(0.55, 1, 0.55)
const BAD := Color(1, 0.55, 0.5)
const CAPTION_FONT := 22
const VALUE_FONT := 30
const SLIDE_FROM := -70.0
## Height of the scrolling Details table (Hud units), so the dialog fits a 720p screen.
const DETAILS_HEIGHT := 260.0

var _rep: Dictionary
var _lost := false
var _tween: Tween
var _done := false
var _slots: Array[Control] = []   # sliding row wrappers, in order
var _fades: Array[Control] = []   # controls that only fade in (title, subtitle, message, buttons)
var _goods_value: Label
var _profit_value: Label
var _money_value: Label
var _money_fly: Label
var _details: Control
var _details_button: Button


func setup(rep: Dictionary, lost: bool, m) -> void:
	_rep = rep
	_lost = lost
	var content := VBoxContainer.new()
	content.name = "YearContent"
	content.add_theme_constant_override("separation", UiKit.gap(6))
	# The three big stats.
	_goods_value = _stat_row(content, "YearGoods", "Goods transported")
	_profit_value = _stat_row(content, "YearProfit", "Profit")
	_money_value = _stat_row(content, "YearMoney", "Balance")
	_goods_value.text = _goods_text(int(rep["deliveries"]))
	_set_money_label(_profit_value, int(_profit(rep)), true)
	_set_money_label(_money_value, int(rep["money_after"]))
	# The red bill line that flies off the Balance row during the countdown (drawn over the rows).
	_money_fly = UiKit.label("− %s tax + upkeep" % GameData.format_money(int(rep["due"])), 18, BAD)
	_money_fly.name = "YearBill"
	_money_fly.add_theme_color_override("font_outline_color", Color.BLACK)
	_money_fly.add_theme_constant_override("outline_size", 4)
	_money_fly.modulate.a = 0.0
	_money_fly.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_money_value.add_child(_money_fly)
	# Details toggle and the full table.
	_details_button = UiKit.button("Details ▾", _toggle_details)
	_details_button.name = "YearDetails"
	_details_button.add_theme_font_size_override("font_size", UiKit.size(14))
	_details_button.tooltip_text = UiKit.tip("Show or hide the full report: income, refunds, construction, tax, upkeep and all-time totals.")
	_details_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	content.add_child(_slot(_details_button))
	var table := _details_table(rep)
	var scroll := ScrollContainer.new()
	scroll.name = "YearDetailsScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = DETAILS_HEIGHT
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(table)
	_details = scroll
	_details.visible = false
	content.add_child(_details)
	var message := ""
	if lost:
		message = "You couldn't pay the %s bill. You survived %d year%s." % [
			GameData.format_money(rep["due"]), rep["year"] - 1, "" if rep["year"] == 2 else "s"]
	else:
		message = "Next year's tax: %s (+%s). Upkeep rises %.0f%%." % [
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1)),
			GameData.format_money(GameData.tax_for_year(rep["year"] + 1) - rep["tax"]),
			(Config.num("upkeep.growth_per_year") - 1.0) * 100.0]
	var towns: Array = rep.get("new_towns", [])
	if not lost and not towns.is_empty():
		var nt := UiKit.label("New town%s: %s" % ["" if towns.size() == 1 else "s", ", ".join(PackedStringArray(towns))],
			16, TownLabel.NEW_COLOR)
		nt.name = "NewTowns"
		nt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		nt.autowrap_mode = TextServer.AUTOWRAP_WORD
		content.add_child(nt)
		_fades.append(nt)
		# The new towns' flags with their names, centred under the text line.
		var flags := HFlowContainer.new()
		flags.name = "NewTownFlags"
		flags.alignment = FlowContainer.ALIGNMENT_CENTER
		flags.add_theme_constant_override("h_separation", UiKit.gap(14))
		for t in m.new_towns:
			flags.add_child(UiKit.town_name(t, 16, TownLabel.NEW_COLOR))
		if flags.get_child_count() > 0:
			content.add_child(flags)
			_fades.append(flags)
		else:
			flags.free()
	var spec := {"name": "DialogButton", "text": "Start a new game", "color": UiKit.CANCEL_COLOR, "callback": m.restart} if lost else \
		{"name": "DialogButton", "text": "Continue to year %d" % (rep["year"] + 1), "color": Color(0.25, 0.55, 0.3), "callback": m.continue_after_year}
	open(m, "Bankrupt!" if lost else "Year %d survived!" % rep["year"], message, [spec], content, {
		"title_color": Color(1, 0.45, 0.4) if lost else Color(0.55, 1, 0.55),
		"subtitle": "Annual report — the game is paused"})


func _ready() -> void:
	if not _rep.is_empty():
		_prepare_animation()  # tweens need the tree: start once added


## The year's operating profit: rep["profit"] (Economy.year_profit), or income − construction + refunds.
static func _profit(rep: Dictionary) -> int:
	if rep.has("profit"):
		return int(rep["profit"])
	return int(rep["income"]) - int(rep["construction"]) + int(rep["refunds"])


static func _goods_text(n: int) -> String:
	return "%d unit%s" % [n, "" if n == 1 else "s"]


func _set_money_label(l: Label, v: int, signed := false) -> void:
	l.text = ("+" if signed and v > 0 else "") + GameData.format_money(v)
	l.add_theme_color_override("font_color", GOOD if v >= 0 else BAD)


## One big stat row (caption left, value right) in a sliding slot; returns the value label.
func _stat_row(into: VBoxContainer, row_name: String, caption: String) -> Label:
	var row := HBoxContainer.new()
	row.name = row_name
	row.add_theme_constant_override("separation", UiKit.gap(16))
	var k := UiKit.label(caption, CAPTION_FONT, UiKit.SECTION)
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(k)
	var v := UiKit.label("", VALUE_FONT, UiKit.TEXT)
	v.name = "Value"
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_color_override("font_outline_color", Color.BLACK)
	v.add_theme_constant_override("outline_size", 5)
	row.add_child(v)
	into.add_child(_slot(row))
	return v


## Wraps `inner` in a plain Control (not a container) so the inner one can slide sideways: the slot
## keeps the inner's minimum size and resizes it to its own width; the inner's x offset is free.
func _slot(inner: Control) -> Control:
	var slot := Control.new()
	slot.name = str(inner.name) + "Slot"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(inner)
	var fit := func():
		if not is_instance_valid(slot) or not is_instance_valid(inner):
			return
		var ms := inner.get_combined_minimum_size()
		slot.custom_minimum_size = ms
		if inner.size_flags_horizontal == Control.SIZE_SHRINK_CENTER:
			inner.size = ms
			inner.set_meta("rest_x", roundf(maxf(0.0, slot.size.x - ms.x) * 0.5))
		else:
			inner.size = Vector2(maxf(ms.x, slot.size.x), ms.y)
			inner.set_meta("rest_x", 0.0)
		inner.position = Vector2(float(inner.get_meta("rest_x")) + float(inner.get_meta("offset", 0.0)), 0.0)
	inner.set_meta("fit", fit)
	inner.minimum_size_changed.connect(fit)
	slot.resized.connect(fit)
	fit.call()
	_slots.append(slot)
	return slot


## The old full table (Details): profits, expenditures, the bill and the all-time totals.
func _details_table(rep: Dictionary) -> Control:
	var grid := GridContainer.new()
	grid.name = "YearDetailsTable"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiKit.gap(30))
	var totals: Dictionary = rep["totals"]
	var rows := [
		["Profits", null, true],
		["Delivery income (%d units)" % rep["deliveries"], rep["income"], false],
		["Refunds from selling/bulldozing", rep["refunds"], false],
		["Expenditures", null, true],
		["Construction", -rep["construction"], false],
		["Annual tax", -rep["tax"], false],
		["Upkeep (%d trains on %d lines, %d stations, %d track)" % [rep["trains"], rep["lines"], rep["stations"], rep["track"]], -rep["upkeep"], false],
		["", null, false],
		["Tax + upkeep due now", -rep["due"], false],
		["Money before payment", rep["money_before"], false],
		["Money after payment", rep["money_after"], false],
		["", null, false],
		["All-time income", totals["income"], false],
		["All-time spending", -totals["spent"], false],
		["All-time profit", totals["income"] - totals["spent"], false],
	]
	for row in rows:
		var k := UiKit.label(row[0], 18 if row[2] else 16, UiKit.SECTION if row[2] else UiKit.TEXT)
		grid.add_child(k)
		var v := UiKit.label("")
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if row[1] != null:
			v.text = GameData.format_money(row[1])
			v.add_theme_color_override("font_color", GOOD if row[1] >= 0 else BAD)
		grid.add_child(v)
	return grid


func _toggle_details() -> void:
	_details.visible = not _details.visible
	_details_button.text = "Details ▴" if _details.visible else "Details ▾"
	if is_instance_valid(main) and main.sfx:
		main.sfx.play("open" if _details.visible else "close")


# ---------------------------------------------------------------- animation

## Hide everything, then build the sequence (title → stat rows → money countdown → the rest).
func _prepare_animation() -> void:
	var box := find_child("ModalBox", true, false)
	if box == null:
		_done = true
		return
	for n in ["ModalTitle", "ModalMessage", "ModalButtons"]:
		var c := box.find_child(n, false, false) as Control
		if c:
			_fades.append(c)
	for c in box.get_children():
		if c is Label and c.name != "ModalTitle" and not _fades.has(c):
			_fades.append(c)  # the subtitle
	for c in _fades:
		c.modulate.a = 0.0
	for slot in _slots:
		var inner := slot.get_child(0) as Control
		inner.modulate.a = 0.0
		_set_offset(SLIDE_FROM, inner)
	_goods_value.text = _goods_text(0)
	_set_money_label(_profit_value, 0, true)
	_set_money_label(_money_value, 0)
	var delay := maxf(0.0, Config.num("ui.year_row_delay"))
	var slide := maxf(0.01, Config.num("ui.year_row_slide_seconds"))
	var count := maxf(0.05, Config.num("ui.year_money_count_seconds"))
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	# Title and subtitle.
	var title := box.find_child("ModalTitle", false, false) as Control
	if title:
		_tween.tween_property(title, "modulate:a", 1.0, slide)
	for c in _fades:
		if c is Label and c != title and c.name != "ModalMessage" and c.get_parent() == box:
			_tween.parallel().tween_property(c, "modulate:a", 1.0, slide)
	# The three stat rows, one by one, each number counting up as it lands.
	var goods := int(_rep["deliveries"])
	var profit := _profit(_rep)
	var before := int(_rep["money_before"])
	_slide_in(_slots[0], delay, slide)
	_tween.parallel().tween_method(func(v: float): _goods_value.text = _goods_text(int(round(v))), 0.0, float(goods), slide)
	_slide_in(_slots[1], delay, slide)
	_tween.parallel().tween_method(func(v: float): _set_money_label(_profit_value, int(round(v)), true), 0.0, float(profit), slide)
	_slide_in(_slots[2], delay, slide)
	_tween.parallel().tween_method(func(v: float): _set_money_label(_money_value, int(round(v))), 0.0, float(before), slide)
	# The money countdown: the bill flies off and the money runs down to what is left.
	_tween.tween_interval(delay)
	_tween.tween_callback(_start_bill_fly.bind(count))
	_tween.tween_method(func(v: float): _set_money_label(_money_value, int(round(v))), float(before), float(_rep["money_after"]), count) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.tween_callback(_money_landed)
	# Then the Details toggle, the new towns, the message and the button.
	for i in range(3, _slots.size()):
		_slide_in(_slots[i], delay * 0.5, slide)
	var first := true
	for c in _fades:
		if c != title and not (c is Label and c.get_parent() == box and c.name != "ModalMessage"):
			if first:
				_tween.tween_property(c, "modulate:a", 1.0, slide)
				first = false
			else:
				_tween.parallel().tween_property(c, "modulate:a", 1.0, slide)
	_tween.tween_callback(func(): _done = true)


## Queue a slot's inner control: wait `delay`, then slide in from the left and fade in.
func _slide_in(slot: Control, delay: float, slide: float) -> void:
	var inner := slot.get_child(0) as Control
	_tween.tween_interval(delay)
	_tween.tween_method(_set_offset.bind(inner), SLIDE_FROM, 0.0, slide).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.parallel().tween_property(inner, "modulate:a", 1.0, slide)


## Slide offset of a slot's inner control from its resting place (0 = at rest).
func _set_offset(v: float, inner: Control) -> void:
	inner.set_meta("offset", v)
	var fit = inner.get_meta("fit", null)
	if fit is Callable and fit.is_valid():
		fit.call()


## The red bill line rises off the Balance value and fades while the money counts down.
func _start_bill_fly(count: float) -> void:
	if is_instance_valid(main) and main.sfx:
		main.sfx.play("tick")
	var start := Vector2(_money_value.size.x - _money_fly.get_combined_minimum_size().x, _money_value.size.y)
	_money_fly.position = start
	_money_fly.modulate.a = 1.0
	var t := create_tween()
	t.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	t.tween_property(_money_fly, "position", start + Vector2(30.0, 26.0), count)
	t.parallel().tween_property(_money_fly, "modulate:a", 0.0, count).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)


func _money_landed() -> void:
	_set_money_label(_money_value, int(_rep["money_after"]))
	if is_instance_valid(main) and main.sfx:
		main.sfx.play("error" if _lost else "coin")


## Jump to the end state (a click while the animation runs).
func skip_animation() -> void:
	if _done:
		return
	_done = true
	if _tween:
		_tween.kill()
	for c in _fades:
		c.modulate.a = 1.0
	for slot in _slots:
		var inner := slot.get_child(0) as Control
		inner.modulate.a = 1.0
		_set_offset(0.0, inner)
	_goods_value.text = _goods_text(int(_rep["deliveries"]))
	_set_money_label(_profit_value, _profit(_rep), true)
	_set_money_label(_money_value, int(_rep["money_after"]))
	_money_fly.modulate.a = 0.0


func animation_done() -> bool:
	return _done


## While the report animates, the first click (anywhere) skips to the end instead of pressing anything.
func _input(event: InputEvent) -> void:
	if _done:
		return
	if event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled()
		skip_animation()
