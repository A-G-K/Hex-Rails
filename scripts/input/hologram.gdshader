// Hologram look for the build preview (BuildGhost, a CanvasGroup). The group draws
// its children into the screen texture; this shader turns that into a pale, see-through,
// softly pulsing hologram with faint scrolling scanlines. Set `tint` reddish for
// "will be removed" previews.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;

uniform vec4 tint : source_color = vec4(0.86, 0.95, 1.0, 1.0);
// 0 keeps the art's colours, 1 is pure tint.
uniform float whiten : hint_range(0.0, 1.0) = 0.8;
uniform float alpha : hint_range(0.0, 1.0) = 0.85;
// Alpha swings by this much, `pulse_speed` radians per second.
uniform float pulse : hint_range(0.0, 0.5) = 0.1;
uniform float pulse_speed = 4.0;
uniform float scanline_px = 4.0;
uniform float scanline_strength : hint_range(0.0, 1.0) = 0.25;
uniform float scroll_speed = 18.0;

void fragment() {
	// CanvasGroup content (premultiplied): undo it before recolouring.
	vec4 c = textureLod(screen_texture, SCREEN_UV, 0.0);
	if (c.a > 0.0001) {
		c.rgb /= c.a;
	}
	float lum = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	vec3 holo = tint.rgb * mix(0.82, 1.15, lum);
	vec3 rgb = mix(c.rgb, holo, whiten);
	float line = step(0.5, fract((FRAGCOORD.y + TIME * scroll_speed) / scanline_px));
	rgb *= 1.0 - scanline_strength * 0.5 * line;
	float a = alpha * (1.0 - pulse + pulse * sin(TIME * pulse_speed));
	a *= 1.0 - scanline_strength * 0.4 * line;
	COLOR *= vec4(rgb, c.a * a);
}
