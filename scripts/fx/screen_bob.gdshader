// Screen bob: makes the pixels already on screen dip and spring back around the
// points where the player just built something. Used by ScreenBob (screen_bob.gd),
// which feeds the pulse list every frame. Tune the look with the uniforms below.
shader_type canvas_item;
render_mode unshaded;

// Must match ScreenBob.MAX_PULSES.
const int MAX_PULSES = 8;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

// Pulse centres in viewport pixels, ages in seconds and directions (set by ScreenBob).
// Direction 1 = build (dip down, push out first); -1 = remove (lift up, pull in first).
uniform vec2 pulse_pos[MAX_PULSES];
uniform float pulse_age[MAX_PULSES];
uniform float pulse_dir[MAX_PULSES];
uniform int pulse_count = 0;
// Camera zoom, so radius and strength stay the same size in the world.
uniform float zoom = 1.0;

// Look. radius and strength are in world pixels at zoom 1.
uniform float radius = 190.0;
uniform float strength = 13.0;
uniform float duration = 0.45;
// How many half-waves the spring makes before it settles.
uniform float wobbles = 3.0;
// Share of the motion that is a downward dip (the rest pushes outward from the centre).
uniform float dip_share : hint_range(0.0, 1.0) = 0.65;

void fragment() {
	vec2 px = SCREEN_UV / SCREEN_PIXEL_SIZE;
	vec2 offset_px = vec2(0.0);
	float r = radius * zoom;
	for (int i = 0; i < MAX_PULSES; i++) {
		if (i >= pulse_count) {
			break;
		}
		float k = pulse_age[i] / duration;
		if (k < 0.0 || k >= 1.0) {
			continue;
		}
		vec2 d = px - pulse_pos[i];
		float dist = length(d);
		if (dist >= r) {
			continue;
		}
		float falloff = 1.0 - smoothstep(0.0, r, dist);
		float env = (1.0 - k) * (1.0 - k);
		float wave = sin(k * 3.14159265 * wobbles);
		float amount = strength * zoom * env * wave * falloff * pulse_dir[i];
		vec2 dir = dist > 0.001 ? d / dist : vec2(0.0);
		// Sampling from above moves the picture down; sampling toward the centre pushes it out.
		offset_px += vec2(0.0, -amount * dip_share) - dir * amount * (1.0 - dip_share);
	}
	COLOR = textureLod(screen_texture, SCREEN_UV + offset_px * SCREEN_PIXEL_SIZE, 0.0);
}
