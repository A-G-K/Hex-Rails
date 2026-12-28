// Tier glow (TierGlow.apply): a soft, slowly pulsing halo around a good's icon, built from the
// icon texture's alpha. Drawn on a TextureRect that is `inset` larger than the icon on every
// side (the halo needs room outside the icon), so the icon itself sits in the middle of UV.
// The halo is masked out where the icon is opaque, so it never covers the icon.
shader_type canvas_item;

uniform vec4 glow_color : source_color = vec4(0.3, 0.65, 1.0, 1.0);
// How far the halo reaches, in UV units of this (padded) rect.
uniform float glow_size = 0.15;
// Halo opacity 0..1 at the peak of the pulse.
uniform float strength = 0.7;
// One slow pulse, in seconds (0 = steady).
uniform float pulse_seconds = 2.4;
// Padding on each side of this rect around the icon, as a fraction of the rect (UV units).
uniform float inset = 0.1667;

// The icon's own UV for a UV of this padded rect.
vec2 icon_uv(vec2 uv) {
	return (uv - vec2(inset)) / max(1.0 - 2.0 * inset, 0.001);
}

// 1 inside the icon's square, 0 outside (TEXTURE can only be sampled in fragment() itself).
float inside(vec2 iuv) {
	return step(0.0, iuv.x) * step(0.0, iuv.y) * step(iuv.x, 1.0) * step(iuv.y, 1.0);
}

void fragment() {
	vec2 iuv = icon_uv(UV);
	float own = texture(TEXTURE, clamp(iuv, 0.0, 1.0)).a * inside(iuv);
	float acc = 0.0;
	float wsum = 0.0;
	// Three rings of twelve samples: nearer rings weigh more, so the halo fades outwards.
	for (int ring = 1; ring <= 3; ring++) {
		float rad = glow_size * float(ring) / 3.0;
		float w = 1.0 - float(ring - 1) * 0.3;
		for (int k = 0; k < 12; k++) {
			float ang = 6.2831853 * float(k) / 12.0 + float(ring) * 0.26;
			vec2 suv = icon_uv(UV + vec2(cos(ang), sin(ang)) * rad);
			acc += texture(TEXTURE, clamp(suv, 0.0, 1.0)).a * inside(suv) * w;
			wsum += w;
		}
	}
	float halo = clamp(acc / wsum * 1.8, 0.0, 1.0);
	float pulse = 1.0;
	if (pulse_seconds > 0.0) {
		pulse = 0.65 + 0.35 * sin(TIME * 6.2831853 / pulse_seconds);
	}
	float a = halo * (1.0 - own) * strength * pulse * glow_color.a;
	COLOR = vec4(glow_color.rgb, a * COLOR.a);
}
