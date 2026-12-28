class_name TierGlow
## The small "rare goods" glow: tier 2 goods get a soft blue halo, tier 3 a purple one, tier 1 none
## (config ui.tier_glow_colors, keyed by tier; ui.tier_glow_size / _strength / _pulse_seconds).
## apply() puts a halo behind a good's icon (a TextureRect: GameData.make_icon does it for every icon
## in labels, panels, banners and setup toggles); apply_button() does the same for a Button's icon
## (UiKit.resource_toggle); draw_halo() is the code-drawn version for _draw users (the train cargo
## badge). The halo is drawn by tier_glow.gdshader on a child "TierGlow" TextureRect padded around
## the icon (a shader can't draw outside its own rect), masked where the icon is opaque.

const SHADER := preload("res://scripts/ui/tier_glow.gdshader")
## Icon size the configured halo width (ui.tier_glow_size, px) is meant for; bigger icons get a
## proportionally wider halo so it reads the same.
const REFERENCE_ICON := 24.0
const NODE_NAME := "TierGlow"

static var _materials := {}  # tier -> ShaderMaterial (shared: every icon of a tier pulses together)


## The halo colour of good r: tier 2 blue, tier 3 purple (ui.tier_glow_colors); transparent for
## tier 1 or a tier with no colour.
static func color(r: int) -> Color:
	if r < 0 or r >= GameData.res_count():
		return Color(0, 0, 0, 0)
	var colors = Config.value("ui.tier_glow_colors")
	var key := str(GameData.tier(r))
	if GameData.tier(r) <= 1 or not (colors is Dictionary) or not colors.has(key):
		return Color(0, 0, 0, 0)
	return Color.html(str(colors[key]))


## Whether good r gets a glow at all.
static func glows(r: int) -> bool:
	return color(r).a > 0.0


## "Tier 2 · rare" / "Tier 3 · very rare" for tooltips ("" for tier 1).
static func tier_text(r: int) -> String:
	if r < 0 or r >= GameData.res_count():
		return ""
	match GameData.tier(r):
		1: return ""
		2: return "Tier 2 · rare"
		3: return "Tier 3 · very rare"
		var t: return "Tier %d · very rare" % t


## Halo padding as a fraction of the icon's side (ui.tier_glow_size at REFERENCE_ICON).
static func _pad_ratio() -> float:
	return maxf(0.0, Config.num("ui.tier_glow_size")) / REFERENCE_ICON


## The shared halo material for good r's tier (null for tier 1).
static func material_for(r: int) -> ShaderMaterial:
	if not glows(r):
		return null
	var tier := GameData.tier(r)
	if _materials.has(tier):
		return _materials[tier]
	var q := _pad_ratio()
	var inset := q / (1.0 + 2.0 * q)
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("glow_color", color(r))
	m.set_shader_parameter("glow_size", inset * 0.95)
	m.set_shader_parameter("strength", clampf(Config.num("ui.tier_glow_strength"), 0.0, 1.0))
	m.set_shader_parameter("pulse_seconds", maxf(0.0, Config.num("ui.tier_glow_pulse_seconds")))
	m.set_shader_parameter("inset", inset)
	_materials[tier] = m
	return m


## The padded halo rect for an icon texture: a TextureRect drawing the same texture with the glow
## shader. Its caller sizes and places it.
static func _halo_rect(tex: Texture2D, r: int) -> TextureRect:
	var g := TextureRect.new()
	g.name = NODE_NAME
	g.texture = tex
	g.material = material_for(r)
	g.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	g.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g


## Put good r's halo behind `icon` (a TextureRect showing r's icon). Tier 1: nothing. The halo is a
## child drawn behind its parent and reaching ui.tier_glow_size px (at a 24 px icon) past it. Keep the
## icon's tint on self_modulate (as make_icon does) so the halo keeps its own colour.
static func apply(icon: TextureRect, r: int) -> void:
	if icon == null or icon.texture == null or not glows(r) or icon.has_node(NODE_NAME):
		return
	var g := _halo_rect(icon.texture, r)
	g.show_behind_parent = true
	icon.add_child(g)
	var place := func():
		if not is_instance_valid(icon) or not is_instance_valid(g):
			return
		var s := icon.size if icon.size.x > 0.0 and icon.size.y > 0.0 else icon.custom_minimum_size
		var pad := roundf(minf(s.x, s.y) * _pad_ratio())
		g.position = Vector2(-pad, -pad)
		g.size = s + Vector2(pad, pad) * 2.0
	place.call()
	icon.resized.connect(place)


## Good r's halo around a Button's own icon (UiKit.resource_toggle): a child laid over the icon's
## square (the button's content area), masked where the icon is, so the button background stays
## under it. Tier 1: nothing.
static func apply_button(b: Button, r: int) -> void:
	if b == null or b.icon == null or not glows(r) or b.has_node(NODE_NAME):
		return
	var g := _halo_rect(b.icon, r)
	b.add_child(g)
	var place := func():
		if not is_instance_valid(b) or not is_instance_valid(g):
			return
		var sb := b.get_theme_stylebox("normal")
		var s := b.size if b.size.x > 0.0 else b.custom_minimum_size
		var content := Rect2(Vector2.ZERO, s)
		if sb:
			content = Rect2(Vector2(sb.get_margin(SIDE_LEFT), sb.get_margin(SIDE_TOP)), s - sb.get_minimum_size())
		var side := maxf(1.0, minf(content.size.x, content.size.y))
		var pad := roundf(side * _pad_ratio())
		var sq := Rect2(content.get_center() - Vector2(side, side) * 0.5, Vector2(side, side)).grow(pad)
		g.position = sq.position
		g.size = sq.size
	place.call()
	b.resized.connect(place)


## Code-drawn halo for _draw users: soft rings of good r's glow colour around `center`, starting at
## `radius` (the icon's own radius) and fading out over ui.tier_glow_size px, with the slow pulse.
## Draw it BEFORE the icon. Tier 1: nothing. The caller redraws to animate the pulse.
static func draw_halo(canvas: CanvasItem, center: Vector2, radius: float, r: int) -> void:
	var col := color(r)
	if col.a <= 0.0 or canvas == null:
		return
	var width := maxf(1.0, Config.num("ui.tier_glow_size") * radius / (REFERENCE_ICON * 0.5))
	var secs := Config.num("ui.tier_glow_pulse_seconds")
	var pulse := 1.0
	if secs > 0.0:
		pulse = 0.65 + 0.35 * sin(Time.get_ticks_msec() * 0.001 * TAU / secs)
	var a := clampf(Config.num("ui.tier_glow_strength"), 0.0, 1.0) * pulse * col.a
	const STEPS := 5
	# Outer rings first: each filled circle adds a little, so the colour thickens towards the icon.
	for i in STEPS:
		var t := 1.0 - float(i) / STEPS  # 1 (outermost) .. 0.2
		canvas.draw_circle(center, radius + width * t, Color(col.r, col.g, col.b, a * 0.22))
