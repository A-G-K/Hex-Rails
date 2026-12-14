class_name TrainPanel
extends VBoxContainer
## Info panel for one train: status and cargo on board, the route as one card per stop
## (Stop/Pass, a big Cargo button opening the stop's CargoList: one row per good with
## green ↑ Pick up and orange ↓ Drop off toggles, delete), a big Add stop button (the panel hides while stops are picked and
## set up; the PickBanner has the Cancel), sell and close. Pick up is always green and drop off always orange
## (UiKit.PICKUP_COLOR / DROPOFF_COLOR).

const STOP_COLORS := [Color(0.3, 0.7, 1.0), Color(1.0, 0.6, 0.2), Color(0.5, 0.9, 0.5), Color(0.9, 0.6, 0.95)]
const KIND_ARROWS := {Train.PICKUP: "↑", Train.DROPOFF: "↓"}
const WIDTH := 520.0
const MODE_TIP := "Stop: load and unload here, then wait. Pass: swap cargo while driving through, without stopping."
const CARGO_TIP := "Choose what to pick up and drop off here. A town buys what it wants; the rest goes into the town's shared stock for another train. Pass stops swap cargo without stopping."

var main
var train: Train
var editing := -1   # stop whose cargo lists are open, or -1

var _status: Label
var _cargo_title: Label
var _cargo_box: HFlowContainer
var _stops_box: VBoxContainer
var _add_button: Button
var _summaries := {}    # "kind:i" -> HFlowContainer (icons, rebuilt on refresh)
var _rebuild_queued := false
var _empty_warning: Label
var _open_editor: Control


## Units of one good a train can carry (every carriage holds this many of one type).
static func per_type_capacity() -> int:
	return Config.integer("train.capacity_per_carriage")


## Units a train can carry in all (carriages × per-carriage capacity).
static func total_capacity() -> int:
	return Config.integer("train.carriages") * per_type_capacity()


static func kind_color(kind: String) -> Color:
	return UiKit.PICKUP_COLOR if kind == Train.PICKUP else UiKit.DROPOFF_COLOR


func _init(m, t: Train) -> void:
	main = m
	train = t
	add_theme_constant_override("separation", UiKit.gap(6))
	custom_minimum_size.x = WIDTH
	add_child(UiKit.title("Train #%d" % t.number))
	_status = UiKit.label("", 16, UiKit.TEXT_2)
	add_child(_status)
	var cargo_row := HBoxContainer.new()
	_cargo_title = UiKit.label("")
	cargo_row.add_child(_cargo_title)
	_cargo_box = HFlowContainer.new()
	_cargo_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cargo_row.add_child(_cargo_box)
	add_child(cargo_row)
	_empty_warning = UiKit.label("Carries nothing yet. Choose cargo at a stop.", 14, Color(1, 0.6, 0.5))
	_empty_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_warning.custom_minimum_size.x = WIDTH - 40
	add_child(_empty_warning)

	add_child(UiKit.section("Route"))
	_stops_box = VBoxContainer.new()
	_stops_box.add_theme_constant_override("separation", UiKit.gap(6))
	add_child(_stops_box)
	_add_button = UiKit.big_button("+ Add stop", UiKit.ADD_COLOR, func(): main.controller.begin_stop_pick(train, 1), 56)
	_add_button.name = "AddStop"
	_add_button.tooltip_text = UiKit.tip("Add a stop: click a station on the map.")
	add_child(_add_button)
	# TEMP: remove when no longer needed. Opens the train setup screen for this train.
	var open_setup := UiKit.button("Setup screen (temp)", func(): _open_setup.call_deferred())
	open_setup.name = "OpenSetup"
	open_setup.tooltip_text = UiKit.tip("Temporary: open the train setup screen with every stop of this route.")
	add_child(open_setup)

	var bottom := HBoxContainer.new()
	var sell := UiKit.button("Sell train (+%s)" % GameData.format_money(int(Config.integer("costs.train") * Config.num("refund_rate"))),
		func(): main.sell_train(train))
	sell.name = "Sell"
	sell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(sell)
	bottom.add_child(UiKit.button("Close", func(): main.deselect()))
	add_child(bottom)
	rebuild_stops()
	refresh()


# TEMP: remove when no longer needed. Hides this panel (begin_setup) and shows the setup
# screen; Done / Close ends setup and the panel comes back.
func _open_setup() -> void:
	if not is_instance_valid(train) or main.setup_train != null:
		return
	main.begin_setup(train)
	main.hud.show_cargo_setup(train)
	if main.hud.cargo_setup == null:  # a route with no stops: nothing to show
		main.hud.toast("This train has no stops yet: use Add stop first.")
		main.end_setup()


static func _letter(i: int) -> String:
	return char(65 + i) if i < 26 else str(i + 1)


## Rebuild after the route changed. Deferred so a button can safely trigger it.
func rebuild_stops() -> void:
	if not _rebuild_queued:
		_rebuild_queued = true
		_do_rebuild.call_deferred()


func _do_rebuild() -> void:
	_rebuild_queued = false
	if not is_instance_valid(train):
		return
	UiKit.clear(_stops_box)
	_summaries.clear()
	_open_editor = null
	if editing >= train.stops.size():
		editing = -1
	if train.stops.is_empty():
		_stops_box.add_child(UiKit.label("No stops yet.", 14, UiKit.TEXT_2))
	for i in train.stops.size():
		_stops_box.add_child(_stop_card(i))
	refresh()
	main.hud.relayout_info()
	if _open_editor:
		_scroll_to(_open_editor)


## Scroll the info panel so c is in view (after layout settles): the open cargo list.
func _scroll_to(c: Control) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_instance_valid(c):
		return
	var p := get_parent()
	while p and not p is ScrollContainer:
		p = p.get_parent()
	if p:
		(p as ScrollContainer).ensure_control_visible(c)


## One stop: a card with a stop-coloured left edge. Name and delete, then Stop/Pass and
## the big Cargo button, then a one-line summary (green ↑ pick-ups, orange ↓ drop-offs),
## then the open lists.
func _stop_card(i: int) -> PanelContainer:
	var stop: Dictionary = train.stops[i]
	var col: Color = STOP_COLORS[i % STOP_COLORS.size()]
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.05)
	sb.set_corner_radius_all(6)
	sb.border_color = col
	sb.border_width_left = 4
	sb.set_content_margin_all(UiKit.gap(6))
	sb.content_margin_left = UiKit.gap(10)
	card.add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	card.add_child(vb)

	var head := HBoxContainer.new()
	var tag := UiKit.label(_letter(i) + ("▸" if i == train.stop_index else ""), 20, col)
	tag.custom_minimum_size.x = 34
	head.add_child(tag)
	var st: Station = stop["station"]
	var n := UiKit.town_name(st.town, 16, UiKit.TEXT, st.display_name)
	n.name = "StopName%d" % i
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var n_label: Label = n.get_node("Name")
	n_label.clip_text = true
	n_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(n)
	var del := UiKit.button("✕", func(): main.remove_stop(train, i), 34)
	del.name = "Delete%d" % i
	del.tooltip_text = "Delete this stop"
	head.add_child(del)
	vb.add_child(head)

	var row := HBoxContainer.new()
	var mode := UiKit.button(Train.MODE_NAMES[stop["mode"]], func(): main.cycle_stop_mode(train, i), 90)
	mode.name = "Mode%d" % i
	mode.custom_minimum_size.y = UiKit.BIG_BUTTON_H
	mode.tooltip_text = UiKit.tip(MODE_TIP)
	row.add_child(mode)
	var open := editing == i
	var cargo := UiKit.big_button("Cargo ▴" if open else "Cargo ▾", UiKit.CARGO_COLOR, func():
		editing = -1 if editing == i else i
		rebuild_stops())
	UiKit.set_button_color(cargo, UiKit.CARGO_COLOR, open)
	cargo.name = "Cargo%d" % i
	cargo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cargo.tooltip_text = UiKit.tip(CARGO_TIP)
	row.add_child(cargo)
	vb.add_child(row)
	if stop["mode"] == Train.StopMode.PASS:
		var pass_l := UiKit.label("passes through: swaps cargo without stopping", 14, UiKit.TEXT_2)
		pass_l.name = "PassNote%d" % i
		vb.add_child(pass_l)

	var sum := HBoxContainer.new()
	for kind in [Train.PICKUP, Train.DROPOFF]:
		sum.add_child(UiKit.label(KIND_ARROWS[kind], 18, kind_color(kind)))
		var icons := HFlowContainer.new()
		icons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sum.add_child(icons)
		_summaries["%s:%d" % [kind, i]] = icons
	vb.add_child(sum)
	if editing == i:
		_open_editor = _editor(i)
		vb.add_child(_open_editor)
	return card


## The open stop's cargo choices (a vertical CargoList).
func _editor(i: int) -> CargoList:
	var list := CargoList.new(main, train, i)
	list.name = "cargo_list_%d" % i
	return list


func refresh() -> bool:
	if not is_instance_valid(train):
		return false
	_status.text = train.status_text()
	_cargo_title.text = "Cargo %d/%d:" % [train.cargo_count(), total_capacity()]
	_cargo_title.tooltip_text = UiKit.tip("Total aboard / total capacity. Each carriage holds up to %d of one good, and a train can carry at most %d different goods." % [
		per_type_capacity(), Config.integer("train.max_cargo_types")])
	_cargo_title.mouse_filter = Control.MOUSE_FILTER_PASS
	UiKit.clear(_cargo_box)
	var on_board := Cargo.summary(train.cargo)
	if on_board.is_empty():
		_cargo_box.add_child(UiKit.label("empty", 16, UiKit.TEXT_2))
	for r in on_board:
		_cargo_box.add_child(GameData.make_icon(r, 26))
		var cnt := UiKit.label("%d/%d" % [on_board[r], per_type_capacity()])
		cnt.name = "Count%d" % r
		_cargo_box.add_child(cnt)
	_empty_warning.visible = not train.stops.is_empty() and train.picks_up_nothing()
	# Live summaries and toggle states.
	for key in _summaries:
		var parts: PackedStringArray = key.split(":")
		var i := int(parts[1])
		if i >= train.stops.size():
			continue
		var box: HFlowContainer = _summaries[key]
		UiKit.clear(box)
		var res_list := train.stop_resources(i, parts[0])
		if res_list.is_empty():
			box.add_child(UiKit.label("–", 14, UiKit.TEXT_2))
		for r in res_list:
			box.add_child(GameData.make_icon(r, 22))
	if _open_editor and is_instance_valid(_open_editor):
		_open_editor.refresh()
	return true
