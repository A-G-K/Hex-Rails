class_name NewTownBanner
extends PanelContainer
## A year-start showcase banner (Hud.show_new_town_banner, driven by Main). By default the new-town
## banner (node NewTownBanner): a big gold "A NEW TOWN APPEARED" title, the town's flag and name, and
## its archetype ("Factory town", v0.2.11), small Makes (green) / Wants (orange) icon rows and a
## "Process [in] → [out]" row per process (factory towns). `opts` turns it into another town banner:
## {name, title, color, body (a line under the name), change_lines ([{res, color, text}]: one icon +
## coloured text row each, instead of the Makes / Wants rows)}.
## `changes_banner(entry, cb)` builds the year-start town-changes one (TownChangeBanner), and
## `contract_banner(entry, cb)` the red-orange one for a contract assigned automatically
## (ContractBanner, quota.choose false). It fades in, stays SHOW_SECONDS (real time, also
## while the game is paused) and fades out, then calls `on_done` (Main shows the next town). A click
## on it skips to the next at once.

## How long one town is shown, fades included (real seconds).
const SHOW_SECONDS := 2.5
## Fade in / out time (real seconds).
const FADE_SECONDS := 0.35
const TITLE_COLOR := Color(1.0, 0.82, 0.3)
## The town-changes banner: gold for a level-up, light blue for other changes.
const LEVEL_COLOR := Color(1.0, 0.85, 0.25)
const CHANGED_COLOR := Color(0.55, 0.8, 1.0)
## The contract banner's accent (ChoicePanel.CONTRACT_COLOR).
const CONTRACT_COLOR := Color(1.0, 0.45, 0.3)

var town: Town
var _on_done: Callable
var _done := false
var _tween: Tween


func _init(t: Town, on_done: Callable, opts := {}) -> void:
	town = t
	_on_done = on_done
	name = opts.get("name", "NewTownBanner")
	var accent: Color = opts.get("color", TITLE_COLOR)
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = UiKit.tip("Click to skip")
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.14, 0.9)
	sb.border_color = accent
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(14))
	add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiKit.gap(6))
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(col)
	var title := UiKit.label(opts.get("title", "A NEW TOWN APPEARED"), 34, accent)
	title.name = "NewTownTitle"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_outline_color", Color.BLACK)
	title.add_theme_constant_override("outline_size", 8)
	col.add_child(title)
	var name_row := UiKit.town_name(t, 26, Color.WHITE)  # flag + name
	name_row.name = "TownName"
	name_row.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(name_row)
	if opts.has("body"):
		var body := UiKit.label(opts["body"], 18, Color.WHITE)
		body.name = "Body"
		body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(body)
	if opts.has("change_lines"):
		for line: Dictionary in opts["change_lines"]:
			_change_row(col, line)
	elif opts.get("wants_only", false):
		_goods_row(col, "Wants", t.demand_cap.keys(), UiKit.DROPOFF_COLOR)
	else:
		# The new-town banner: its archetype ("Mining town"), then makes / wants / processes.
		var kind := UiKit.label("%s town" % t.archetype_name(), 18, accent.lightened(0.3))
		kind.name = "Archetype"
		kind.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(kind)
		_goods_row(col, "Makes", t.production.keys(), UiKit.PICKUP_COLOR)
		_goods_row(col, "Wants", t.demand.keys(), UiKit.DROPOFF_COLOR)
		for p: Dictionary in t.processes:
			var row := UiKit.process_row(p, "")
			row.name = "ProcessRow"
			row.alignment = BoxContainer.ALIGNMENT_CENTER
			col.add_child(row)
	_ignore_mouse(col)
	modulate.a = 0.0


func _ready() -> void:
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 1.0, FADE_SECONDS)
	_tween.tween_interval(maxf(0.0, SHOW_SECONDS - 2.0 * FADE_SECONDS))
	_tween.tween_property(self, "modulate:a", 0.0, FADE_SECONDS)
	_tween.tween_callback(finish)


## The year-start town-changes banner for one entry of Main.resource_changes() ({town, level,
## lines: [{res, color, text}]}), node TownChangeBanner: "TOWN LEVELLED UP — LEVEL N" in gold when
## it levelled up, else "TOWN CHANGED" in light blue; then one icon + text row per change line.
static func changes_banner(entry: Dictionary, on_done: Callable) -> NewTownBanner:
	var level := int(entry.get("level", 0))
	return NewTownBanner.new(entry["town"], on_done, {"name": "TownChangeBanner",
		"title": "TOWN LEVELLED UP — LEVEL %d" % level if level > 0 else "TOWN CHANGED",
		"color": LEVEL_COLOR if level > 0 else CHANGED_COLOR,
		"change_lines": entry.get("lines", [])})


## The contract showcase banner for an auto-assigned contract {town, need} (Quotas.auto_pick), node
## ContractBanner: "MUST-HAVE CONTRACT" in red-orange, the town, "Satisfy N of its M wants this year",
## then its Wants icons.
static func contract_banner(entry: Dictionary, on_done: Callable) -> NewTownBanner:
	var t: Town = entry["town"]
	var need := int(entry.get("need", 1))
	var m := t.demand_cap.size()
	var b := NewTownBanner.new(t, on_done, {"name": "ContractBanner", "title": "MUST-HAVE CONTRACT",
		"color": CONTRACT_COLOR, "body": "Satisfy %d of its %d want%s this year, or the game is lost." % [need, m, "" if m == 1 else "s"],
		"wants_only": true})
	return b


## One change line: the good's icon and its text ("Makes Planks 60/yr") in the line's colour.
func _change_row(into: VBoxContainer, line: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.name = "ChangeRow"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiKit.gap(4))
	row.add_child(GameData.make_icon(int(line["res"]), 24))
	row.add_child(UiKit.label(str(line["text"]), 18, line["color"]))
	into.add_child(row)


## "Makes:" / "Wants:" and one small icon per good (nothing when the list is empty).
func _goods_row(into: VBoxContainer, what: String, res: Array, col: Color) -> void:
	if res.is_empty():
		return
	var row := HBoxContainer.new()
	row.name = what + "Row"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiKit.gap(4))
	row.add_child(UiKit.label(what + ":", 16, col))
	for r in res:
		row.add_child(GameData.make_icon(int(r), 24))
	into.add_child(row)


func _ignore_mouse(n: Node) -> void:
	for ch in n.get_children():
		if ch is Control:
			ch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ignore_mouse(ch)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		accept_event()
		finish()


## Time is up or the banner was clicked: tell Main once (it shows the next town or ends).
func finish() -> void:
	if _done:
		return
	_done = true
	if _tween:
		_tween.kill()
	if _on_done.is_valid():
		_on_done.call_deferred()
