class_name NotificationBar
extends VBoxContainer
## The notification bar (v0.2.10): short event lines stacked at the left edge of the screen under the
## Settings button (Hud places it), newest on top, at most ui.notify_max shown (the oldest drops off).
## Hud.notify(text, kind, where) adds one. Kinds: INFO (gold: a town can level up), WARN (orange: a
## train collision), CRITICAL (red: a must-have quota at risk): bigger bold text, a pulsing red glow
## and a short shake on arrival. Entries fade out after ui.notify_seconds (CRITICAL:
## ui.notify_critical_seconds) in real time, also while the tree is paused. Clicking one glides the
## camera to `where` (a world point, if given; Main.camera.focus_on) and dismisses it. Sounds are
## played by Main, not here. Entries are named Notification<n>.

const INFO := 0
const WARN := 1
const CRITICAL := 2

const INFO_COLOR := Color(1.0, 0.82, 0.3)
const WARN_COLOR := Color(1.0, 0.6, 0.2)
const CRITICAL_COLOR := Color(1.0, 0.28, 0.24)
const WIDTH := 340.0
const FONT := 16
const CRITICAL_FONT := 20
const FADE_SECONDS := 0.6
const SHAKE_SECONDS := 0.5
const SHAKE_PX := 9.0

var main
var _serial := 0
## One dict per shown entry: {node, sb, kind, age, life, where, shake}.
var _entries: Array = []


func _init(m) -> void:
	main = m
	name = "NotificationBar"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_theme_constant_override("separation", UiKit.gap(4))


## Add an entry (newest on top). kind = INFO / WARN / CRITICAL; where = a world Vector2 or null.
func push(text: String, kind := INFO, where: Variant = null) -> void:
	_serial += 1
	var col := kind_color(kind)
	var p := PanelContainer.new()
	p.name = "Notification%d" % _serial
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if where is Vector2 else Control.CURSOR_ARROW
	p.custom_minimum_size.x = WIDTH
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.92) if kind != CRITICAL else Color(0.32, 0.05, 0.04, 0.95)
	sb.border_color = col
	sb.set_border_width_all(2 if kind == CRITICAL else 1)
	sb.border_width_left = UiKit.gap(6)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(6))
	sb.content_margin_left = UiKit.gap(12)
	if kind == CRITICAL:
		sb.shadow_color = Color(CRITICAL_COLOR, 0.6)
		sb.shadow_size = UiKit.gap(8)
	p.add_theme_stylebox_override("panel", sb)
	var l := UiKit.label(text, CRITICAL_FONT if kind == CRITICAL else FONT, col if kind != INFO else Color(1.0, 0.9, 0.55))
	l.name = "Text"
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4 if kind == CRITICAL else 2)
	if kind == CRITICAL:
		l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.8))
	p.add_child(l)
	var tip := text
	if where is Vector2:
		tip += "\nClick to look."
	else:
		tip += "\nClick to dismiss."
	p.tooltip_text = UiKit.tip(tip)
	var e := {"node": p, "sb": sb, "kind": kind, "age": 0.0, "where": where,
		"life": Config.num("ui.notify_critical_seconds") if kind == CRITICAL else Config.num("ui.notify_seconds"),
		"shake": SHAKE_SECONDS if kind == CRITICAL else 0.0}
	p.gui_input.connect(func(ev: InputEvent): _on_entry_input(e, ev))
	add_child(p)
	move_child(p, 0)
	_entries.push_front(e)
	var cap := maxi(1, Config.integer("ui.notify_max"))
	while _entries.size() > cap:
		_remove(_entries.back())
	if kind == CRITICAL:
		# Pop in: start big and settle.
		p.pivot_offset = Vector2(0, 0)
		p.scale = Vector2.ONE * 1.15
		create_tween().tween_property(p, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


static func kind_color(kind: int) -> Color:
	match kind:
		WARN: return WARN_COLOR
		CRITICAL: return CRITICAL_COLOR
	return INFO_COLOR


## The shown entries' texts, newest first (tests).
func texts() -> Array[String]:
	var out: Array[String] = []
	for e in _entries:
		out.append((e["node"].get_node("Text") as Label).text)
	return out


func clear_all() -> void:
	for e in _entries.duplicate():
		_remove(e)


func _on_entry_input(e: Dictionary, ev: InputEvent) -> void:
	if not (ev is InputEventMouseButton) or not ev.pressed:
		return
	if ev.button_index != MOUSE_BUTTON_LEFT and ev.button_index != MOUSE_BUTTON_RIGHT:
		return
	(e["node"] as Control).accept_event()
	if ev.button_index == MOUSE_BUTTON_LEFT and e["where"] is Vector2 and main != null and main.camera != null:
		main.camera.focus_on(e["where"])
		main.sfx.play("select")
	_remove(e)


func _remove(e: Dictionary) -> void:
	_entries.erase(e)
	var n: Control = e["node"]
	if is_instance_valid(n):
		remove_child(n)
		n.queue_free()


## Real time: ages, fades, the critical glow pulse and the arrival shake.
func _process(delta: float) -> void:
	if _entries.is_empty():
		return
	var t := Time.get_ticks_msec() * 0.001
	for e in _entries.duplicate():
		e["age"] += delta
		var life: float = maxf(float(e["life"]), 0.5)
		var n: Control = e["node"]
		if e["age"] >= life + FADE_SECONDS:
			_remove(e)
			continue
		n.modulate.a = clampf(1.0 - (e["age"] - life) / FADE_SECONDS, 0.0, 1.0)
		if e["kind"] == CRITICAL:
			var k := 0.5 + 0.5 * sin(t * TAU * 1.6)
			var sb: StyleBoxFlat = e["sb"]
			sb.shadow_size = int(lerpf(UiKit.gap(4), UiKit.gap(16), k))
			sb.bg_color = Color(0.32, 0.05, 0.04, 0.95).lerp(Color(0.55, 0.08, 0.06, 0.95), k)
			if e["shake"] > 0.0:
				e["shake"] = maxf(0.0, e["shake"] - delta)
				var amp: float = SHAKE_PX * e["shake"] / SHAKE_SECONDS
				n.position.x = sin(e["age"] * 60.0) * amp
			elif n.position.x != 0.0:
				n.position.x = 0.0
