class_name CargoList
extends VBoxContainer
## The cargo choices for one stop of a train, as a vertical list: one row per good this
## station and another station on the route both have, made or wanted (Train.shared_goods), each
## with its icon, name, what this stop's town makes / wants / the station stores, how
## many are aboard now, and toggles: green "↑ Pick up" and orange "↓ Drop off" (named
## pickup_<stop>_<res> and dropoff_<stop>_<res>). Toggles are never disabled: the
## player decides. `kinds` limits the row to one toggle, and `on_choice` (if set) is called
## after a toggle is switched on. Used by the TrainPanel's Cargo section.

const ICON_SIZE := 34
const NAME_WIDTH := 150.0

var main
var train: Train
var stop := 0
var kinds: Array = [Train.PICKUP, Train.DROPOFF]
var on_choice := Callable()

var _rows_key := ""
var _rebuild_queued := false
var _buttons := {}  # kind -> {res -> Button}
var _info := {}     # res -> Label
var _empty: Label


func _init(m, t: Train, i: int, only_kinds: Array = [], choice := Callable()) -> void:
	main = m
	train = t
	stop = i
	if not only_kinds.is_empty():
		kinds = only_kinds
	on_choice = choice
	add_theme_constant_override("separation", UiKit.gap(4))
	_build()


func _goods() -> Array:
	return train.shared_goods(stop)


func _build() -> void:
	UiKit.clear(self)
	_buttons.clear()
	_info.clear()
	if not is_instance_valid(train) or stop >= train.stops.size():
		return
	var goods := _goods()
	_rows_key = str(goods)
	_empty = UiKit.label("No goods in common: no good is made or wanted both here and at another station on this route.", 14, UiKit.TEXT_2)
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.custom_minimum_size.x = NAME_WIDTH + 200
	_empty.visible = goods.is_empty()
	add_child(_empty)
	for kind in kinds:
		_buttons[kind] = {}
	for r in goods:
		add_child(_row(r))
	refresh()


func _row(r: int) -> PanelContainer:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.04)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(2))
	card.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	card.add_child(hb)
	var icon := GameData.make_icon(r, ICON_SIZE)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(icon)
	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", 0)
	text.custom_minimum_size.x = NAME_WIDTH
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tier := GameData.tier(r)
	text.add_child(UiKit.label(GameData.res_name(r) + ("" if tier == 1 else " (T%d)" % tier), 16))
	var info := UiKit.label("", 13, UiKit.TEXT_2)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(info)
	_info[r] = info
	hb.add_child(text)
	for kind in kinds:
		var label := "↑ Pick up" if kind == Train.PICKUP else "↓ Drop off"
		var col := UiKit.PICKUP_COLOR if kind == Train.PICKUP else UiKit.DROPOFF_COLOR
		var b := UiKit.colored_toggle(label, col, false, func(): _toggle(kind, r))
		b.name = "%s_%d_%d" % [kind, stop, r]
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.tooltip_text = UiKit.tip(("Load %s here (for a later stop that drops it off)." if kind == Train.PICKUP
			else "Unload %s here: the town buys what it wants, the rest goes into the town's shared stock.") % GameData.res_name(r))
		hb.add_child(b)
		_buttons[kind][r] = b
	return card


func _toggle(kind: String, r: int) -> void:
	main.toggle_stop_resource(train, stop, kind, r)
	if on_choice.is_valid() and is_instance_valid(train) and stop < train.stops.size() and r in train.stop_resources(stop, kind):
		on_choice.call_deferred()  # the dialog swaps this list out; not from inside its own signal


## Live update: toggle states and the per-good info (aboard count). Rebuilds (deferred,
## since its own buttons trigger it) when the set of goods changed.
func refresh() -> bool:
	if not is_instance_valid(train) or stop >= train.stops.size():
		return false
	if str(_goods()) != _rows_key:
		if not _rebuild_queued:
			_rebuild_queued = true
			(func():
				_rebuild_queued = false
				_build()).call_deferred()
		return true
	for kind in _buttons:
		var on := train.stop_resources(stop, kind)
		for r in _buttons[kind]:
			_buttons[kind][r].set_pressed_no_signal(r in on)
	for r in _info:
		_info[r].text = info_text(r)
	return true


## "makes 40/yr · 12 left · aboard 3/8": what this stop offers or wants, and the load.
func info_text(r: int) -> String:
	var st: Station = train.stops[stop]["station"]
	var parts := PackedStringArray()
	if st.town:
		if st.town.production.has(r):
			parts.append("makes %d/yr · %d left" % [int(round(st.town.production[r])), int(st.town.stock.get(r, 0.0))])
		if st.town.demand.has(r):
			parts.append("wants %d" % st.town.wanted(r))
	var stored := Cargo.total(st.storage, r)
	if stored > 0:
		parts.append("in stock %d" % stored)
	parts.append("aboard %d/%d" % [Cargo.total(train.cargo, r), TrainPanel.per_type_capacity()])
	return " · ".join(parts)


func aboard_text(r: int) -> String:
	return _info[r].text if _info.has(r) else ""


## The toggle for kind and r, or null.
func button(kind: String, r: int) -> Button:
	return _buttons.get(kind, {}).get(r)
