class_name UiKit
## Small factory helpers so every panel looks the same.

const TEXT := Color(1, 1, 1)
const TEXT_2 := Color(0.76, 0.76, 0.72)
const SECTION := Color(0.65, 0.75, 0.9)
## Added to every text size in the game (UI and map). Sizes in code are the original
## design sizes; always pass them through size() (label/title/section/hint do it).
const TEXT_BOOST := 6
const HINT_WIDTH := 380.0


## Godot's own default size (buttons, tooltips, any text without a size): 16 boosted.
## Main applies it at start-up via apply_default_font_size().
static func apply_default_font_size() -> void:
	ThemeDB.fallback_font_size = size(16)


## The real font size for a design size n.
static func size(n: int) -> int:
	return n + TEXT_BOOST


static func panel(alpha: float = 0.88) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, alpha)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(10)
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", sb)
	return p


static func label(text: String, font_size: int = 16, col: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size(font_size))
	l.add_theme_color_override("font_color", col)
	return l


static func title(text: String) -> Label:
	return label(text, 24)


static func section(text: String) -> Label:
	return label(text, 15, SECTION)


static func hint(text: String) -> Label:
	var l := label(text, 13, TEXT_2)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = HINT_WIDTH
	return l


static func button(text: String, on_press: Callable, min_w: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.x = min_w
	b.pressed.connect(on_press)
	return b


## Toggle button showing a resource icon (tinted like everywhere else).
static func resource_toggle(r: int, pressed: bool, on_toggle: Callable) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = pressed
	b.focus_mode = Control.FOCUS_NONE
	b.icon = load(GameData.res(r)["icon"])
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(46, 46)
	b.tooltip_text = "%s (tier %d, $%d/unit)" % [GameData.res_name(r), GameData.tier(r), int(GameData.price(r))]
	var tint: Color = GameData.res(r)["tint"]
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(key, tint)
	b.add_theme_color_override("icon_disabled_color", Color(tint, 0.3))
	var on := StyleBoxFlat.new()
	on.bg_color = Color(0.2, 0.45, 0.75, 0.9)
	on.set_corner_radius_all(6)
	on.border_color = Color(0.5, 0.8, 1.0)
	on.set_border_width_all(2)
	b.add_theme_stylebox_override("pressed", on)
	b.add_theme_stylebox_override("hover_pressed", on)
	b.toggled.connect(func(_on: bool): on_toggle.call())
	return b


## Row: icon, name, value text.
static func resource_row(r: int, value_text: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_child(GameData.make_icon(r, 26))
	var n := label(GameData.res_name(r) + ("" if GameData.tier(r) == 1 else " (T%d)" % GameData.tier(r)))
	n.custom_minimum_size.x = 130
	hb.add_child(n)
	hb.add_child(label(value_text))
	return hb


static func clear(node: Node) -> void:
	for ch in node.get_children():
		node.remove_child(ch)
		ch.queue_free()
