// The baked FFT ocean, same data and same numbers as world/SeaWaves.gd (physics). Filled by world/SeaController.gd.
// No baked foam any more: whitecaps are computed live from how much the surface folds, and the foam itself is built per pixel
// from moving bubble cells. The boat's waves / foam come from the C++ simulation (addons/rivalstreet_water).
uniform sampler2DArray ocean_disp : filter_linear_mipmap, repeat_enable;    // height, shift x, shift z
uniform sampler2DArray ocean_slope : filter_linear_mipmap, repeat_enable;
uniform sampler2D dyn_foam : filter_linear, repeat_enable;                  // foam left by bodies (world/FoamField.gd)
uniform vec2 dyn_center = vec2(0.0);
uniform float dyn_size = 0.0;              // 0 = no foam field

const float O_L1 = 96.0;
const float O_T1 = 16.0;
const float O_L2 = 245.76;
const float O_T2 = 25.6;
const float O_K2 = 0.6;
const float O_L3 = 31.35;
const float O_T3 = 9.142857;
const float O_K3 = 0.30;
const vec2 O_R3 = vec2(0.975897, 0.218230);
const vec2 O_R1 = vec2(0.764842, 0.644218);   // cos, sin of SeaWaves.ANG1
const vec2 O_R2 = vec2(0.343646, 0.939099);

vec2 o_to(vec2 p, vec2 r) { return vec2(p.x * r.x + p.y * r.y, -p.x * r.y + p.y * r.x); }
vec2 o_from(vec2 p, vec2 r) { return vec2(p.x * r.x - p.y * r.y, p.x * r.y + p.y * r.x); }

vec4 o_fetch(sampler2DArray tex, vec2 uv, float time01, float lod) {
	float f = fract(time01) * 64.0;
	float f0 = floor(f);
	uv += 0.5 / 128.0;
	return mix(textureLod(tex, vec3(uv, f0), lod), textureLod(tex, vec3(uv, mod(f0 + 1.0, 64.0)), lod), f - f0);
}

// horizontal shift of the two big layers only (for the fold test below)
vec2 o_shift(vec2 p, float t, float amp) {
	vec2 a = o_fetch(ocean_disp, o_to(p, O_R1) / O_L1, t / O_T1, 0.0).gb * 2.0 - 1.0;
	vec2 b = o_fetch(ocean_disp, o_to(p, O_R2) / O_L2, t / O_T2, 0.0).gb * 2.0 - 1.0;
	return (o_from(a, O_R1) + o_from(b, O_R2) * O_K2) * 4.0 * amp;
}

// 0..1 where the surface folds over (Jacobian of the displacement): that is where a real wave breaks into foam
float o_crest(vec2 p, float t, float amp) {
	const float e = 0.8;
	vec2 c = o_shift(p, t, amp);
	vec2 dx = (o_shift(p + vec2(e, 0.0), t, amp) - c) / e;
	vec2 dz = (o_shift(p + vec2(0.0, e), t, amp) - c) / e;
	float jac = (1.0 + dx.x) * (1.0 + dz.y) - dz.x * dx.y;
	return clamp((0.86 - jac) / 0.18, 0.0, 1.0);
}

// returns (world shift x, height, world shift z) of the water that rests at p; amp = SeaWaves.amplitude()
// foam = whitecap born here now or a moment ago (only worked out near the camera)
vec3 ocean_displace(vec2 p, float t, float amp, float cell, out float foam) {
	vec4 a = o_fetch(ocean_disp, o_to(p, O_R1) / O_L1, t / O_T1, clamp(log2(cell / 1.5), 0.0, 6.0));
	vec4 b = o_fetch(ocean_disp, o_to(p, O_R2) / O_L2, t / O_T2, clamp(log2(cell / 3.8), 0.0, 6.0));
	vec3 va = (a.rgb * 2.0 - 1.0) * 4.0 * amp;
	vec3 vb = (b.rgb * 2.0 - 1.0) * 4.0 * amp * O_K2;
	vec4 c3 = o_fetch(ocean_disp, o_to(p, O_R3) / O_L3, t / O_T3, clamp(log2(cell / 0.5), 0.0, 6.0));
	vec3 vc = (c3.rgb * 2.0 - 1.0) * 4.0 * amp * O_K3 * (1.0 - smoothstep(2.0, 4.0, cell));
	vec2 s = o_from(va.gb, O_R1) + o_from(vb.gb, O_R2) + o_from(vc.gb, O_R3);
	foam = 0.0;
	float near_k = 1.0 - smoothstep(7.0, 14.0, cell);
	if (near_k > 0.0 && amp > 0.17) {
		foam = max(o_crest(p, t, amp), o_crest(p, t - 0.9, amp) * 0.6) * near_k;
	}
	return vec3(s.x, va.r + vb.r + vc.r, s.y);
}

// per pixel: slope of the surface at rest position p (mipmapped, so no shimmer far away)
vec2 ocean_slope_at(vec2 p, float t, float amp, float dist, int q) {
	float lod = clamp(log2(max(dist, 1.0) / 90.0), 0.0, 5.0);
	float k = amp / 0.30;
	vec2 s = o_from((o_fetch(ocean_slope, o_to(p, O_R1) / O_L1, t / O_T1, lod).rg * 2.0 - 1.0) * 0.9, O_R1) * k;
	vec2 s2 = o_from((o_fetch(ocean_slope, o_to(p, O_R2) / O_L2, t / O_T2, lod).rg * 2.0 - 1.0) * 0.9, O_R2);
	s += s2 * k * O_K2 * 0.4;
	vec2 s3 = o_from((o_fetch(ocean_slope, o_to(p, O_R3) / O_L3, t / O_T3, lod).rg * 2.0 - 1.0) * 0.9, O_R3);
	s += s3 * k * O_K3 * 1.6;
	if (q > 0 && dist < 260.0) {
		// small waves: the same ocean shrunk to 13 m and 3.7 m
		float fade = 1.0 - smoothstep(90.0, 260.0, dist);
		s += (o_fetch(ocean_slope, p / 13.0, t / 6.4, lod).rg * 2.0 - 1.0) * 0.48 * fade * (0.55 + amp);
		if (q > 1 && dist < 45.0) {
			s += (o_fetch(ocean_slope, o_to(p, O_R2) / 3.7, t / 3.2, 0.0).rg * 2.0 - 1.0) * 0.24 * (1.0 - smoothstep(15.0, 45.0, dist));
		}
	}
	return s;
}

// ---------------------------------------------------------------- the boat's water (C++ simulation, set by vehicles/boat/BoatWake.gd)
uniform sampler2D wk_field : filter_linear, repeat_disable, hint_default_black;   // height (m), surface foam, bubbles under water
uniform vec4 wk_rect = vec4(0.0);          // world x, z of the corner, size (m), 1 = on

vec2 wake_uv(vec2 p, out float fade) {
	fade = 0.0;
	if (wk_rect.w < 0.5) {
		return vec2(0.0);
	}
	vec2 uv = (p - wk_rect.xy) / wk_rect.z;
	vec2 e = min(uv, 1.0 - uv);
	fade = smoothstep(0.0, 0.07, min(e.x, e.y));
	return uv;
}

// height only (vertex shader)
float wake_height(vec2 p) {
	float fade;
	vec2 uv = wake_uv(p, fade);
	return fade <= 0.0 ? 0.0 : textureLod(wk_field, uv, 0.0).r * fade;
}

// height (x) and slope (yz)
vec3 wake_eval(vec2 p) {
	float fade;
	vec2 uv = wake_uv(p, fade);
	if (fade <= 0.0) {
		return vec3(0.0);
	}
	float tx = 1.0 / float(textureSize(wk_field, 0).x);
	float h = textureLod(wk_field, uv, 0.0).r;
	float hx = textureLod(wk_field, uv + vec2(tx, 0.0), 0.0).r - textureLod(wk_field, uv - vec2(tx, 0.0), 0.0).r;
	float hz = textureLod(wk_field, uv + vec2(0.0, tx), 0.0).r - textureLod(wk_field, uv - vec2(0.0, tx), 0.0).r;
	float cell2 = 2.0 * wk_rect.z * tx;
	return vec3(h, hx / cell2, hz / cell2) * fade;
}

// x = foam on the surface, y = bubbles under it
vec2 wake_foam(vec2 p) {
	float fade;
	vec2 uv = wake_uv(p, fade);
	return fade <= 0.0 ? vec2(0.0) : textureLod(wk_field, uv, 0.0).gb * fade;
}

// ---------------------------------------------------------------- foam made of bubbles, worked out per pixel
float o_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 o_hash2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float o_noise(vec2 p) {
	vec2 i = mod(floor(p), 289.0);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(o_hash(i), o_hash(mod(i + vec2(1.0, 0.0), 289.0)), f.x),
			mix(o_hash(mod(i + vec2(0.0, 1.0), 289.0)), o_hash(mod(i + vec2(1.0, 1.0), 289.0)), f.x), f.y);
}

// nearest and second nearest bubble: x = d1, y = d2, zw = vector to the nearest centre. The bubbles swell and shift slowly.
vec4 o_cells(vec2 p, float t) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float f1 = 8.0;
	float f2 = 8.0;
	vec2 to1 = vec2(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 h = o_hash2(mod(i + g, 289.0));
			vec2 d = g + 0.5 + 0.42 * sin(6.2831 * h + t * (0.35 + 0.5 * h.yx)) - f;
			float r = dot(d, d);
			if (r < f1) {
				f2 = f1;
				f1 = r;
				to1 = d;
			} else if (r < f2) {
				f2 = r;
			}
		}
	}
	return vec4(sqrt(f1), sqrt(f2), to1);
}

// density (0..1) -> foam as it looks on real water: a solid churned mat when fresh, then a lace of walls between bubbles whose
// holes grow as it dies, then loose bubbles. `bump` is the slope of the bubble domes. Far away it turns into its average.
float foam_shape(vec2 p, float t, float density, float dist, out vec2 bump) {
	bump = vec2(0.0);
	vec2 warp = vec2(o_noise(p * 0.55 + vec2(t * 0.11, 0.0)), o_noise(p * 0.55 + vec2(17.3, -t * 0.09))) - 0.5;
	// a second, fine warp bends the walls between the bubbles, so they are never straight lines
	vec2 q = p + warp * 0.6 + (vec2(o_noise(p * 2.7), o_noise(p * 2.7 + 31.7)) - 0.5) * 0.24;
	float patches = o_noise(q * 0.23 + vec2(t * 0.02, 0.0)) * 0.6 + o_noise(q * 0.93 - vec2(0.0, t * 0.05)) * 0.4;
	// ragged patches and clear gaps; only very fresh foam closes up completely
	float d = clamp(density * (0.15 + 1.5 * patches * patches + 0.25 * patches) + 0.55 * smoothstep(0.84, 1.0, density), 0.0, 1.0);
	if (d < 0.015) {
		return 0.0;
	}
	float average = d * (0.35 + 0.6 * d);
	float far_k = smoothstep(28.0, 95.0, dist);
	if (far_k >= 1.0) {
		return average;
	}
	vec4 a = o_cells(q * 1.25, t);                       // big holes: ~80 cm
	vec4 b = o_cells(q * 4.3, t * 1.7);     // small bubbles: ~23 cm
	float wall_a = 1.0 - smoothstep(0.0, d * d * 0.62 + d * 0.08, a.y - a.x);
	float wall_b = 1.0 - smoothstep(0.0, d * 0.55, b.y - b.x);
	float lace = max(wall_a * (0.55 + 0.45 * wall_b), wall_b * smoothstep(0.30, 0.90, d) * 0.78);
	float solid = smoothstep(0.80, 1.0, d);
	float froth = 0.96 - 0.38 * smoothstep(0.36, 0.0, b.x) - 0.24 * smoothstep(0.45, 0.0, a.x);
	float foam = mix(lace, froth, solid);
	float loose = (1.0 - smoothstep(0.10, 0.19, b.x)) * step(0.62, o_noise(q * 2.7)) * smoothstep(0.03, 0.30, d);
	foam = max(foam, loose * 0.75) * smoothstep(0.015, 0.16, d);
	bump = b.zw * (1.0 - smoothstep(0.0, 0.65, b.x)) * 0.55 * foam * (1.0 - far_k);
	return mix(clamp(foam, 0.0, 1.0), average, far_k);
}

float dyn_density(vec2 p) {
	float boat = wake_foam(p).x;
	if (dyn_size <= 0.0) {
		return boat;
	}
	vec2 d = abs(p - dyn_center);
	float w = 1.0 - smoothstep(dyn_size * 0.38, dyn_size * 0.48, max(d.x, d.y));
	// ragged edges + streaks, and never a solid sheet
	vec2 q = p + vec2(o_noise(p * 0.8), o_noise(p * 0.8 + 5.2)) * 1.4 - 0.7;
	float body = w <= 0.0 ? 0.0 : texture(dyn_foam, q / dyn_size).r * w * (0.55 + 0.45 * o_noise(q * 1.3));
	return max(boat, body);
}

// Baked reflection of the boat (used only when the live mirror camera is off, world/SeaReflection.gd): its side and end views
// were rendered once (assets/boats/boat_reflection.png); the mirrored view ray is intersected with those two planes.
uniform sampler2D refl_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform mat4 refl_inv;                    // world -> boat
uniform bool refl_on = false;
const float REFL_W = 8.4;                 // metres covered by one view
const float REFL_H = 4.2;

vec4 boat_reflection(vec3 wp, vec3 dir) {
	if (!refl_on) {
		return vec4(0.0);
	}
	vec3 o = (refl_inv * vec4(wp, 1.0)).xyz;
	if (dot(o.xz, o.xz) > 900.0) {
		return vec4(0.0);
	}
	vec3 d = mat3(refl_inv) * dir;
	vec4 res = vec4(0.0);
	float best = 1e9;
	for (int i = 0; i < 2; i++) {
		float od = i == 0 ? o.x : o.z;
		float dd = i == 0 ? d.x : d.z;
		if (abs(dd) < 0.02) {
			continue;
		}
		float k = -od / dd;
		if (k <= 0.0 || k >= best) {
			continue;
		}
		vec3 h = o + d * k;
		float u = (i == 0 ? -h.z : h.x) / REFL_W + 0.5;
		float v = 1.0 - (h.y + 0.2) / REFL_H;
		if (u < 0.0 || u > 1.0 || v < 0.0 || v > 1.0) {
			continue;
		}
		vec4 c = textureLod(refl_tex, vec2(u, v * 0.5 + float(i) * 0.5), 2.0);
		if (c.a > 0.4) {
			best = k;
			res = c;
		}
	}
	return res;
}
