// Track bob: the rails sag under each locomotive and carriage and spring back behind
// them. Applied to TrackNetwork's tile layer (a CanvasGroup), so only rail pixels move:
// trains, stations, signs and the map are drawn by other nodes and never wobble.
// TrackNetwork feeds the car points and wake pulses every frame (see
// TrackNetwork._update_bob); track_bob_at() mirrors this maths on the CPU for tests.
shader_type canvas_item;
render_mode unshaded;

// Must match TrackNetwork.MAX_CARS / MAX_WAKES.
const int MAX_CARS = 64;
const int MAX_WAKES = 32;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

// Where the locomotives and carriages are, in viewport pixels.
uniform vec2 car_pos[MAX_CARS];
uniform int car_count = 0;
// Spring-back pulses left where a locomotive passed, in viewport pixels, and their ages (s).
uniform vec2 wake_pos[MAX_WAKES];
uniform float wake_age[MAX_WAKES];
uniform int wake_count = 0;
// Camera zoom, so depth and radius stay the same size in the world.
uniform float zoom = 1.0;

// Look. depth and radius are in world pixels at zoom 1.
uniform float depth = 6.0;
uniform float radius = 44.0;
uniform float wake_duration = 0.5;
// Half-waves the wake makes before it settles.
uniform float wobbles = 2.5;

void fragment() {
	vec2 px = SCREEN_UV / SCREEN_PIXEL_SIZE;
	float r = radius * zoom;
	// Weight of the train: the deepest sag of any car (cars close together don't add up).
	float sag = 0.0;
	for (int i = 0; i < MAX_CARS; i++) {
		if (i >= car_count) {
			break;
		}
		float dist = length(px - car_pos[i]);
		sag = max(sag, 1.0 - smoothstep(0.0, r, dist));
	}
	// Spring-back behind the train: a damped wave that starts at the bottom of the sag.
	float wake = 0.0;
	for (int i = 0; i < MAX_WAKES; i++) {
		if (i >= wake_count) {
			break;
		}
		float k = wake_age[i] / wake_duration;
		if (k < 0.0 || k >= 1.0) {
			continue;
		}
		float dist = length(px - wake_pos[i]);
		float falloff = 1.0 - smoothstep(0.0, r, dist);
		wake += falloff * (1.0 - k) * (1.0 - k) * cos(k * 3.14159265 * wobbles);
	}
	float down = clamp(sag + wake, -1.0, 1.0) * depth * zoom;
	// Sampling from above moves the picture down.
	vec4 c = textureLod(screen_texture, SCREEN_UV - vec2(0.0, down) * SCREEN_PIXEL_SIZE, 0.0);
	// CanvasGroup content is premultiplied: undo it.
	if (c.a > 0.0001) {
		c.rgb /= c.a;
	}
	COLOR *= c;
}
