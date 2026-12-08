class_name TrainPanel
extends VBoxContainer
## Info panel for one train: status and cargo on board, the route stops (mode,
## per-stop pick-up / drop-off lists, delete), Add route / Cancel adding, sell/close.

const STOP_COLORS := [Color(0.3, 0.7, 1.0), Color(1.0, 0.6, 0.2), Color(0.5, 0.9, 0.5), Color(0.9, 0.6, 0.95)]
const KIND_TITLES := {Train.PICKUP: "Pick up", Train.DROPOFF: "Drop off"}

var main
var train: Train
var editing := -1   # stop whose cargo lists are open, or -1

var _status: Label
var _cargo_title: Label
var _cargo_box: HFlowContainer
var _stops_box: VBoxContainer
var _add_button: Button
var _cancel_row: HBoxContainer
var _pick_hint: Label
var _summaries := {}    # "kind:i" -> HFlowContainer (icons, rebuilt on refresh)
var _toggles := {}      # "kind:i:r" -> Button
var _rebuild_queued := false
var _empty_warning: Label


func _init(m, t: Train) -> void:
	main = m
	train = t
	add_theme_constant_override("separation", 6)
	custom_minimum_size.x = 340
	add_child(UiKit.title("Train #%d" % t.number))
	_status = UiKit.label("")
	add_child(_status)
	_empty_warning = UiKit.label("This train carries nothing until you pick resources up: open a stop's Cargo list.", 14, Color(1, 0.6, 0.5))
	_empty_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_warning.custom_minimum_size.x = 300
	add_child(_empty_warning)
	_cargo_title = UiKit.section("")
	add_child(_cargo_title)
	_cargo_box = HFlowContainer.new()
	add_child(_cargo_box)

	add_child(UiKit.section("Route stops (visited in order, then loops)"))
	_stops_box = VBoxContainer.new()
	_stops_box.add_theme_constant_override("separation", 4)
	add_child(_stops_box)
	_add_button = UiKit.button("+ Add route", func(): main.controller.begin_stop_pick(train, 1))
	_add_button.name = "AddRoute"
	add_child(_add_button)
	_cancel_row = HBoxContainer.new()
	_pick_hint = UiKit.label("", 15, Color(1, 0.9, 0.3))
	_pick_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cancel_row.add_child(_pick_hint)
	var cancel := UiKit.button("Cancel adding", func(): main.controller.cancel_pick())
	cancel.name = "CancelPick"
	_cancel_row.add_child(cancel)
	add_child(_cancel_row)
	add_child(UiKit.hint("Stop: load and unload here. Pass through: drive past. Cargo opens a stop's lists - click resources to pick them up or drop them off there. A town buys what it wants (unsold goods stay aboard); a station away from towns stores what you drop for another train."))

	var sell := UiKit.button("Sell train (+%s)" % GameData.format_money(int(Config.integer("costs.train") * Config.num("refund_rate"))),
		func(): main.sell_train(train))
	sell.name = "Sell"
	add_child(sell)
	add_child(UiKit.button("Close", func(): main.deselect()))
	rebuild_stops()
	refresh()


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
	_toggles.clear()
	if editing >= train.stops.size():
		editing = -1
	if train.stops.is_empty():
		_stops_box.add_child(UiKit.label("No stops yet - press Add route.", 14, UiKit.TEXT_2))
	for i in train.stops.size():
		_stops_box.add_child(_stop_row(i))
		var stop: Dictionary = train.stops[i]
		if stop["mode"] == Train.StopMode.PASS:
			_stops_box.add_child(UiKit.label("      drives through without stopping", 13, UiKit.TEXT_2))
			continue
		for kind in [Train.PICKUP, Train.DROPOFF]:
			_stops_box.add_child(_summary_row(i, kind))
		if editing == i:
			_stops_box.add_child(_editor(i))
	refresh()
	main.hud.relayout_info()


func _stop_row(i: int) -> HBoxContainer:
	var stop: Dictionary = train.stops[i]
	var row := HBoxContainer.new()
	var tag := UiKit.label(_letter(i) + ("▸" if i == train.stop_index else " "), 20, STOP_COLORS[i % STOP_COLORS.size()])
	tag.custom_minimum_size.x = 34
	row.add_child(tag)
	var n := UiKit.label(stop["station"].display_name, 15)
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	n.clip_text = true
	n.custom_minimum_size.x = 90
	row.add_child(n)
	var mode := UiKit.button(Train.MODE_NAMES[stop["mode"]], func(): main.cycle_stop_mode(train, i), 100)
	mode.name = "Mode%d" % i
	row.add_child(mode)
	if stop["mode"] == Train.StopMode.STOP:
		var cargo := UiKit.button("Cargo ▴" if editing == i else "Cargo ▾", func():
			editing = -1 if editing == i else i
			rebuild_stops(), 70)
		cargo.name = "Cargo%d" % i
		row.add_child(cargo)
	var del := UiKit.button("✕", func(): main.remove_stop(train, i), 30)
	del.name = "Delete%d" % i
	del.tooltip_text = "Delete this stop"
	row.add_child(del)
	return row


## "↑ Pick up  [icons]" summary under a stop; icons are refreshed live.
func _summary_row(i: int, kind: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	var arrow := "      ↑ " if kind == Train.PICKUP else "      ↓ "
	var cap := UiKit.label(arrow + KIND_TITLES[kind], 13,
		Color(0.6, 1.0, 0.6) if kind == Train.PICKUP else Color(1.0, 0.8, 0.45))
	cap.custom_minimum_size.x = 150
	hb.add_child(cap)
	var icons := HFlowContainer.new()
	icons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(icons)
	_summaries["%s:%d" % [kind, i]] = icons
	return hb


## Toggle grids for one stop's pick-up and drop-off lists.
func _editor(i: int) -> PanelContainer:
	var p := UiKit.panel(0.6)
	var vb := VBoxContainer.new()
	p.add_child(vb)
	var st: Station = train.stops[i]["station"]
	for kind in [Train.PICKUP, Train.DROPOFF]:
		vb.add_child(UiKit.section("%s at %s" % [KIND_TITLES[kind], st.display_name]))
		var grid := GridContainer.new()
		grid.columns = 7
		var current := train.stop_resources(i, kind)
		for r in GameData.res_count():
			var b := UiKit.resource_toggle(r, r in current, func(): main.toggle_stop_resource(train, i, kind, r))
			b.custom_minimum_size = Vector2(42, 42)
			b.name = "%s_%d_%d" % [kind, i, r]
			_toggles["%s:%d:%d" % [kind, i, r]] = b
			grid.add_child(b)
		vb.add_child(grid)
	return p


func refresh() -> bool:
	if not is_instance_valid(train):
		return false
	_status.text = train.status_text()
	var picking: bool = main.controller.pick_train == train
	_add_button.visible = not picking
	_cancel_row.visible = picking
	_pick_hint.text = "Click a station for stop %s" % _letter(train.stops.size())
	_cargo_title.text = "On board (%d / %d)" % [train.cargo_count(), train.capacity]
	UiKit.clear(_cargo_box)
	var on_board := Cargo.summary(train.cargo)
	if on_board.is_empty():
		_cargo_box.add_child(UiKit.label("empty", 15, UiKit.TEXT_2))
	for r in on_board:
		_cargo_box.add_child(GameData.make_icon(r, 26))
		_cargo_box.add_child(UiKit.label("%d  " % on_board[r]))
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
			box.add_child(UiKit.label("nothing", 13, UiKit.TEXT_2))
		for r in res_list:
			box.add_child(GameData.make_icon(r, 20))
	for key in _toggles:
		var parts: PackedStringArray = key.split(":")
		var i := int(parts[1])
		if i < train.stops.size():
			_toggles[key].set_pressed_no_signal(int(parts[2]) in train.stop_resources(i, parts[0]))
	return true
