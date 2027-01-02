class_name RouteCargoDialog
extends PanelContainer
## The line setup screen (Main.open_line_setup, Hud.show_line_setup): shows EVERY station stop of
## a train line at once, one row per station in loop order (plain waypoints have no cargo and are
## skipped): the stop letter and station, then "↑ Pick up" (a wrapping flow of CargoIconToggle,
## each with the units waiting at the station, 0 included) and "↓ Drop off" (a flow marked
## "(wanted)" where the town's yearly list wants the good, "(makes)" on pick-up likewise; every
## icon also has a small grey "imported" / "exported" note when ANOTHER line drops it off / picks
## it up at the station, and goods with no role anywhere on the line are dimmed until ticked).
## A good is relevant at EVERY station stop if ANY of the line's stations makes, wants, imports
## or exports it (line_relevance). Each flow shows only the relevant goods (visible_goods);
## the rest sit behind a small "+N more" button
## (MoreGoods_<kind>_<stop>) that expands the flow to every good ("Show less" folds it again).
## Clicking an icon toggles it (Main.toggle_stop_resource) and stays here. Stops are not edited
## here: use the line panel's Redraw and stop arrows. "Done ✓" (SetupDone) ends
## setup. The amber SetupPickupWarning at the top lists goods picked up but never dropped off
## (TrainLine.undropped_pickups), updated on every toggle. A good can't be both picked up and
## dropped off at one stop: ticking one kind greys out (disables) the other kind's toggle there.
## Opening it pauses the game (Main.open_line_setup); counts refresh live and include the
## town's shared stock. The Hud centres it and hides the line panel while it is open.

const STATION_WIDTH := 190.0
const LABEL_WIDTH := 112.0
const PASS_COLOR := Color(0.6, 0.62, 0.66)
## Every good can be picked in every flow (row_goods lists them all); only the relevant ones
## are shown until the flow's "+N more" button expands it.
const SHOW_ALL_GOODS := true

var main
var line: TrainLine

var _rows: VBoxContainer
var _scroll: ScrollContainer
var _row_nodes := {}     # stop index -> PanelContainer
var _toggles := {}       # "<kind>_<stop>_<res>" -> CargoIconToggle
var _flows: Array = []   # every HFlowContainer (fit() sets their width)
var _key := ""
var _rebuild_queued := false
var _width := 900.0
var _expanded := {}      # "<station instance id>_<kind>" -> true: that flow shows every good
var _pickup_warn: PanelContainer   # SetupPickupWarning: TrainLine.undropped_pickups, live


func _init(m, l: TrainLine) -> void:
	main = m
	line = l
	name = "RouteCargoDialog"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.96)
	sb.border_color = Color(UiKit.CARGO_COLOR, 0.9)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(12))
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(6))
	add_child(vb)
	var title := UiKit.title("%s: what to carry" % l.title())
	title.name = "SetupTitle"
	title.add_theme_color_override("font_color", l.color)
	vb.add_child(title)
	var hint := UiKit.label("Click a good: green ↑ picks it up at that stop, orange ↓ drops it off there.", 14, UiKit.TEXT_2)
	vb.add_child(hint)
	# Amber warning (v0.2.10): goods some stop picks up that no stop drops off, live on every toggle.
	_pickup_warn = UiKit.pickup_warning_box("SetupPickupWarning")
	vb.add_child(_pickup_warn)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.name = "SetupRows"
	_rows.add_theme_constant_override("separation", UiKit.gap(4))
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", UiKit.gap(8))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(spacer)
	var done := UiKit.big_button("Done ✓", UiKit.CARGO_COLOR, func(): finish.call_deferred())
	done.name = "SetupDone"
	done.tooltip_text = UiKit.tip("Finish setting up. You can change cargo later with the line panel's Cargo buttons.")
	bottom.add_child(done)
	vb.add_child(bottom)
	_build()


# ---------------------------------------------------------------- what each row lists

## The stops with a station, as indices into line.stops.
func station_stops() -> Array[int]:
	var out: Array[int] = []
	if line != null:
		for i in line.stops.size():
			if line.stops[i]["station"] != null:
				out.append(i)
	return out


## The goods row i shows for kind (TrainLine.PICKUP / DROPOFF): every resource in index order.
static func row_goods(_l: TrainLine, _i: int, _kind: String) -> Array:
	return range(GameData.res_count())


## The goods that matter somewhere on the line: r -> true when ANY station stop's town makes or
## wants it (its yearly lists, production / demand_cap; v0.2.11 also process inputs and outputs:
## town_wants / town_makes), or another line imports or exports it
## at any of the line's stations (Station.goods_roles(main, line)). Such a good is relevant at
## EVERY station stop of the line.
func line_relevance() -> Dictionary:
	var out := {}
	for i in station_stops():
		var st: Station = line.stops[i]["station"]
		var roles: Dictionary = _flows_at(st)
		for r in GameData.res_count():
			var role: Dictionary = roles[r]
			if role["imported"] or role["exported"] or town_makes(st.town, r) or town_wants(st.town, r):
				out[r] = true
	return out


## Whether good r matters in stop i's flow of kind: it is relevant somewhere on the line
## (relevance = line_relevance()), units of it wait here (pick-up only), or it is already
## ticked for this stop and kind.
func is_relevant(i: int, kind: String, r: int, relevance: Dictionary) -> bool:
	if relevance.has(r):
		return true
	if kind == TrainLine.PICKUP and pickup_count(line, i, r) > 0:
		return true
	return r in line.stop_resources(i, kind)


## [shown goods, hidden count] for stop i's flow of kind: the relevant goods of row_goods, or
## all of them once the flow is expanded (the hidden count is then what the fold would hide).
func visible_goods(i: int, kind: String, relevance: Dictionary) -> Array:
	var all := row_goods(line, i, kind)
	var shown := all.filter(func(r): return is_relevant(i, kind, r, relevance))
	var hidden := all.size() - shown.size()
	if is_expanded(i, kind):
		return [all, hidden]
	return [shown, hidden]


func is_expanded(i: int, kind: String) -> bool:
	return _expanded.has(_expand_key(i, kind))


func _expand_key(i: int, kind: String) -> String:
	return "%d_%s" % [line.stops[i]["station"].get_instance_id(), kind]


## The flow's "+N more" / "Show less" button: expand or fold it (rebuild deferred, since the
## button lives in the row being rebuilt).
func _toggle_more(i: int, kind: String) -> void:
	if not is_instance_valid(main) or i >= line.stops.size() or line.stops[i]["station"] == null:
		return
	var k := _expand_key(i, kind)
	if _expanded.has(k):
		_expanded.erase(k)
	else:
		_expanded[k] = true
	main.sfx.play("select")
	_queue_rebuild()


## Units of r waiting at stop i's station for pick-up: its town's stock plus what the
## station stores.
static func pickup_count(l: TrainLine, i: int, r: int) -> int:
	var st: Station = l.stops[i]["station"]
	var n := Cargo.total(st.storage, r)
	if st.town:
		n += int(st.town.stock.get(r, 0.0))
	return n


## Whether stop i's town wants r this year (its yearly list, so a fully delivered want still counts),
## or takes it into a process (v0.2.11: a process input counts as wanted).
static func is_wanted(l: TrainLine, i: int, r: int) -> bool:
	var st: Station = l.stops[i]["station"]
	return town_wants(st.town, r)


## Whether town t (null: none) wants r (its yearly list) or processes it (Town.has_process_input).
static func town_wants(t: Town, r: int) -> bool:
	return t != null and (t.demand_cap.has(r) or t.has_process_input(r))


## Whether town t (null: none) makes r (its yearly production) or a process of it turns r out.
static func town_makes(t: Town, r: int) -> bool:
	return t != null and (t.production.has(r) or r in t.process_outputs())


# ---------------------------------------------------------------- building

## Whether there is anything to set up (false for a line with no station stop).
func has_steps() -> bool:
	return line != null and not station_stops().is_empty()


func row_count() -> int:
	return _row_nodes.size()


## The row for stop i, or null.
func row(i: int) -> PanelContainer:
	return _row_nodes.get(i)


## The toggle for kind, stop and resource, or null.
func toggle(kind: String, i: int, r: int) -> CargoIconToggle:
	return _toggles.get("%s_%d_%d" % [kind, i, r])


func _layout_key() -> String:
	var parts := PackedStringArray()
	var rel := line_relevance()
	for i in station_stops():
		parts.append("%d:%d:%s:%s" % [i, line.stops[i]["station"].get_instance_id(),
			str(visible_goods(i, TrainLine.PICKUP, rel)), str(visible_goods(i, TrainLine.DROPOFF, rel))])
	return "|".join(parts)


func _build() -> void:
	UiKit.clear(_rows)
	_row_nodes.clear()
	_toggles.clear()
	_flows.clear()
	if not main.lines.has(line):
		return
	_key = _layout_key()
	for i in station_stops():
		var r := _row(i)
		_rows.add_child(r)
		_row_nodes[i] = r
	_apply_width()
	refresh()


func _row(i: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "SetupRow%d" % i
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.05)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(4))
	card.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(10))
	card.add_child(hb)
	var st: Station = line.stops[i]["station"]
	var col: Color = UiKit.stop_color(i)
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 0)
	who.custom_minimum_size.x = STATION_WIDTH
	who.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# Stop letter, the town's flag and the station name.
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", UiKit.gap(6))
	var letter_l := UiKit.label(UiKit.stop_letter(i), 18, col)
	letter_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_row.add_child(letter_l)
	var name_box := UiKit.town_name(st.town, 18, col, st.display_name)
	name_box.name = "StationName%d" % i
	var name_l: Label = name_box.get_node("Name")
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_l.custom_minimum_size.x = STATION_WIDTH - 60.0
	title_row.add_child(name_box)
	title_row.custom_minimum_size.x = STATION_WIDTH
	who.add_child(title_row)
	hb.add_child(who)
	var rel := line_relevance()
	hb.add_child(_section(i, TrainLine.PICKUP, visible_goods(i, TrainLine.PICKUP, rel)))
	hb.add_child(_section(i, TrainLine.DROPOFF, visible_goods(i, TrainLine.DROPOFF, rel)))
	return card


## "↑ Pick up" / "↓ Drop off" label and its flow of icon toggles, ending with the "+N more" /
## "Show less" button when some goods are folded away. vis: visible_goods(i, kind, roles).
func _section(i: int, kind: String, vis: Array) -> HBoxContainer:
	var goods: Array = vis[0]
	var hidden: int = vis[1]
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(4))
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := UiKit.kind_color(kind)
	var head := UiKit.label(("↑ Pick up" if kind == TrainLine.PICKUP else "↓ Drop off"), 15, col)
	head.custom_minimum_size.x = LABEL_WIDTH
	head.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(head)
	var flow := HFlowContainer.new()
	flow.name = "%s_flow_%d" % [kind, i]
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", UiKit.gap(2))
	flow.add_theme_constant_override("v_separation", UiKit.gap(2))
	hb.add_child(flow)
	_flows.append(flow)
	if goods.is_empty() and hidden == 0:
		var none := UiKit.label("nothing yet" if kind == TrainLine.DROPOFF else "nothing to load", 14, PASS_COLOR)
		none.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flow.add_child(none)
	for r in goods:
		var b := CargoIconToggle.new(r, kind, i, func(): _toggle(kind, i, r))
		flow.add_child(b)
		_toggles[b.name] = b
	if hidden > 0:
		var open := is_expanded(i, kind)
		var more := UiKit.button("Show less" if open else "+%d more" % hidden, func(): _toggle_more(i, kind))
		more.name = "MoreGoods_%s_%d" % [kind, i]
		more.add_theme_font_size_override("font_size", UiKit.size(12))
		more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		more.tooltip_text = UiKit.tip("Show every good, including ones with no use at this stop.")
		flow.add_child(more)
	return hb


func _toggle(kind: String, i: int, r: int) -> void:
	if not main.lines.has(line) or i >= line.stops.size():
		return
	main.toggle_stop_resource(line, i, kind, r)
	refresh()
	main.hud.relayout_cargo_setup()  # the warning box may have grown or shrunk


## Done: say how the line looks and close (setup ends, the game resumes).
func finish() -> void:
	if not main.lines.has(line):
		main.hud.close_cargo_setup()
		return
	if line.picks_up_nothing():
		main.hud.toast("Nothing is picked up yet: trains will run empty. Use the line panel's Cargo buttons to change that.", 4.0)
	elif line.trains.is_empty():
		main.hud.toast("%s is ready. Buy a train to run it." % line.title(), 3.0)
	else:
		main.hud.toast("%s is ready!" % line.title(), 3.0)
	main.sfx.play("close")
	main.hud.close_cargo_setup()


# ---------------------------------------------------------------- layout and refresh

## Size to max_w × max_h (set by the Hud): the flows get a fixed width so their icons wrap,
## and the rows scroll when they don't fit.
func fit(max_w: float, max_h: float) -> void:
	_width = maxf(600.0, max_w)
	_apply_width()
	var rows_h := _rows.get_combined_minimum_size().y
	var chrome := get_combined_minimum_size().y - _scroll.custom_minimum_size.y
	_scroll.custom_minimum_size = Vector2(_width, maxf(80.0, minf(rows_h, max_h - chrome)))


func _apply_width() -> void:
	# Panel margins and the row's own margins/separations, then two equal flow columns.
	var inner := _width - UiKit.gap(12) * 2 - 16.0
	var flow_w := (inner - STATION_WIDTH - UiKit.gap(10) * 2 - UiKit.gap(4) * 2 - (LABEL_WIDTH + UiKit.gap(4)) * 2) * 0.5
	for f in _flows:
		if is_instance_valid(f):
			f.custom_minimum_size.x = maxf(120.0, flow_w)
	_rows.custom_minimum_size.x = inner


## Rebuild the rows next frame and let the Hud re-size and re-centre the dialog.
func _queue_rebuild() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	(func():
		_rebuild_queued = false
		if is_instance_valid(self) and main.lines.has(line):
			_build()
			main.hud.relayout_cargo_setup()).call_deferred()


## Which goods OTHER lines drop off ("imported") or pick up ("exported") at station st or any other
## station serving the same town (a depot: only itself): {res: {"imported", "exported"}}.
func _flows_at(st: Station) -> Dictionary:
	var out := {}
	for r in GameData.res_count():
		out[r] = {"imported": false, "exported": false}
	# Other lines only, at any station serving the same town (a depot: just itself).
	for l: TrainLine in main.lines:
		if l == line:
			continue
		for j in l.stops.size():
			var other = l.stops[j]["station"]
			if other == null or not (other == st or (st.town != null and other.town == st.town)):
				continue
			for r in l.stop_resources(j, TrainLine.DROPOFF):
				out[r]["imported"] = true
			for r in l.stop_resources(j, TrainLine.PICKUP):
				out[r]["exported"] = true
	return out


## Live update: toggle states and the count / "wanted" badges. Rebuilds (deferred) when
## the stops or the goods they list changed. False once the line is gone.
func refresh() -> bool:
	if not main.lines.has(line):
		return false
	if _layout_key() != _key:
		_queue_rebuild()
		return true
	if UiKit.set_pickup_warning(_pickup_warn, line.undropped_pickups()):
		main.hud.relayout_cargo_setup()
	var roles := {}  # stop index -> Station.goods_roles
	var rel := line_relevance()
	for key in _toggles:
		var b: CargoIconToggle = _toggles[key]
		var i := int(key.get_slice("_", 1))
		if i >= line.stops.size() or line.stops[i]["station"] == null:
			continue
		var st: Station = line.stops[i]["station"]
		if not roles.has(i):
			roles[i] = _flows_at(st)
		var role: Dictionary = roles[i].get(b.res, {})
		b.set_pressed_no_signal(b.res in line.stop_resources(i, b.kind))
		# The other kind already has this good at this stop: greyed out (Main refuses it too).
		var other := TrainLine.DROPOFF if b.kind == TrainLine.PICKUP else TrainLine.PICKUP
		var blocked: bool = not b.button_pressed and b.res in line.stop_resources(i, other)
		b.set_blocked(blocked)
		# Always shown next to the "(wanted)" / count badge, never instead of it.
		var notes := PackedStringArray()
		if role.get("imported", false):
			notes.append("imported")
		if role.get("exported", false):
			notes.append("exported")
		b.set_note(" ".join(notes))
		b.set_relevant(rel.has(b.res))
		if b.kind == TrainLine.PICKUP:
			var n := pickup_count(line, i, b.res)
			var makes := town_makes(st.town, b.res)
			b.set_badge("%d (makes)" % n if makes else str(n))
			var made := ""
			if makes and st.town.production.has(b.res):
				made = " This town makes %s." % Town.per_year_text(st.town.production[b.res])
			elif makes:
				made = " This town processes goods into it."
			b.tooltip_text = UiKit.tip(UiKit.res_tooltip(b.res, "%s: %d waiting here. Click to pick it up at this stop.%s" % [GameData.res_name(b.res), n, made]))
		else:
			var w := is_wanted(line, i, b.res)
			b.set_badge("(wanted)" if w else "")
			var why := ""
			if w and st.town.demand_cap.has(b.res):
				why = ": the town wants it (%d left this year)" % st.town.takes(b.res)
			elif w:
				why = ": the town processes it (%d more this year)" % st.town.takes(b.res)
			b.tooltip_text = UiKit.tip(UiKit.res_tooltip(b.res, "%s%s. Click to drop it off at this stop." % [GameData.res_name(b.res), why]))
		if blocked:
			b.tooltip_text = UiKit.tip("%s: %s. A stop can't pick up and drop off the same good." % [GameData.res_name(b.res),
				"Already dropped off here" if b.kind == TrainLine.PICKUP else "Already picked up here"])
	return true
