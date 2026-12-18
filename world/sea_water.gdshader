shader_type spatial;
// The sea around the city map (built by world/MapBuilder.gd).
//
// No depth texture is read: the sand under the water is a known shape (a function of the distance to the city slab), so the
// shader evaluates the same profile as MapBuilder.height_at() and knows exactly how deep the water is under every pixel.
// That gives: clear shallow water you can see the sand through, a darker sea further out, a moving foam line on the shore,
// and a fade into the horizon colour in the distance (the far plane of the camera never shows as a hard edge).
//
// Realism pass: six crossing wave trains + a domain warp (no repeating pattern), fine ripples near the camera that fade out with distance
// (no shimmering far away), a real Fresnel term (the sea turns into a mirror at grazing angles and clear glass looking down), sky
// reflection from the engine's sky radiance (follows the day / night cycle and the clouds), a sun glitter path on the waves
// (global sky_sun_dir, gone at night), white caps on the steep crests, and a little haze towards the horizon.

// Waves pass (section 3): the sea mesh is now a polar grid that follows the camera (world/SeaController.gd), and the vertex shader lifts it
// with the SAME four waves the physics uses (world/SeaWaves.gd), so a swimmer rises and falls with exactly what is drawn. The waves come in
// sets, travel along the wind, shrink in the shallows, run up the beach, and leave wet sand behind. The weather changes size, colour and foam.
// Quality: 0 low (primary waves only), 1 medium (+ chop detail), 2 high (+ fine ripples).

render_mode blend_mix, cull_disabled, diffuse_lambert, specular_schlick_ggx;

global uniform vec3 sky_sun_dir;       // direction TO the sun (world), set by world/DayNightCycle.gd

// section 2: bodies in the water (player, cars, NPCs, falling objects) from world/WaterEffects.gd
#include "res://world/water_fx.gdshaderinc"
#include "res://world/shader_guard.gdshaderinc"

uniform vec2 city_min;                 // footprint of the city slab (x, z), world space
uniform vec2 city_max;
uniform float sea_y = -1.5;            // must match MapBuilder.SEA_Y
uniform float beach_w = 28.0;          // must match MapBuilder.BEACH_W
uniform float floor_y = -16.0;         // must match MapBuilder.FLOOR_Y

uniform vec3 shallow_color : source_color = vec3(0.20, 0.68, 0.66);
uniform vec3 deep_color : source_color = vec3(0.010, 0.120, 0.270);
uniform vec3 foam_color : source_color = vec3(0.96, 0.98, 1.0);
uniform vec3 horizon_color : source_color = vec3(0.5, 0.66, 0.88);   // set by MapBuilder from the sky every half second
uniform float fade_start = 500.0;
uniform float fade_end = 1400.0;
uniform float wave_strength = 0.2;
uniform float ripple_strength = 0.55;  // fine ripples near the camera (0 = off)
uniform float glitter_strength = 1.0;  // sun glitter path (0 = off)
uniform float whitecaps = 0.55;        // foam on steep wave crests (0 = off)
uniform float mirror_boost = 1.0;      // how strongly grazing angles turn the water into a mirror
uniform vec3 sun_glint_color : source_color = vec3(1.0, 0.93, 0.78);

// ---- waves (set by world/SeaController.gd; use_displacement stays off on a plain plane, e.g. the menu preview)
uniform bool use_displacement = false;
uniform float wave_time = 0.0;         // shared clock, 0 .. wave_period (SeaWaves.time())
uniform float wave_period = 1024.0;    // must match SeaWaves.PERIOD
uniform float wave_amp = 0.17;         // SeaWaves.amplitude()
uniform float group_depth = 0.55;      // SeaWaves.group_depth()
uniform vec2 wind_dir = vec2(0.64, 0.77);   // x, z: where the waves travel
uniform float chop = 0.3;              // small steep waves on top (rises with the weather)
uniform float wet_mark = 0.15;         // height (m above sea level) the water has recently reached on the beach
uniform float weather_gray = 0.0;      // 0 clear .. 1 stormy: the water turns grey-green
uniform float foam_boost = 0.0;        // more white caps in rough weather
uniform int quality = 2;

varying vec3 w_pos;
varying float v_wave;                  // wave height at this vertex (m above sea_y), shallow water included
varying vec2 v_slope;                  // slope of the primary waves

// Same numbers as MapBuilder.height_at(d): d = distance (m) from the edge of the slab.
float terrain_h(float d) {
	if (d <= 0.0) {
		return 0.0;
	}
	if (d < beach_w) {
		float t = d / beach_w;
		return sea_y * (0.55 * t + 0.45 * t * t);
	}
	float k = d - beach_w;
	float h = sea_y - 0.0667 * k;
	if (k > 60.0) {
		h = sea_y - 4.0 - (k - 60.0) * 0.12;
	}
	return max(h, floor_y);
}

float dist_to_city(vec2 p) {
	vec2 c = 0.5 * (city_min + city_max);
	vec2 hs = 0.5 * (city_max - city_min);
	vec2 q = abs(p - c) - hs;
	return length(max(q, vec2(0.0)));
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// One travelling wave: returns its slope (d/dx, d/dz). k = direction * frequency, lod fades the short waves out with distance.
vec2 wave(vec2 p, vec2 k, float amp, float speed, float t, float dist) {
	float lod = 1.0 - smoothstep(0.6, 2.4, length(k) * dist * 0.012);
	return k * (amp * lod * cos(dot(k, p) + t * speed));
}

// Slope of the whole swell (low frequency): six crossing wave trains on a slightly warped surface.
vec2 swell_slope(vec2 p, float t, float dist) {
	p += 3.2 * vec2(sin(p.y * 0.11 + t * 0.21), cos(p.x * 0.09 - t * 0.17));
	p += 1.6 * vec2(sin(p.y * 0.047 - t * 0.13 + 1.3), cos(p.x * 0.041 + t * 0.11 + 0.6));   // slow sweep: crescent-shaped wave fronts
	vec2 g = vec2(0.0);
	g += wave(p, vec2(0.31, 0.19), 0.50, 1.10, t, dist);
	g += wave(p, vec2(-0.23, 0.41), 0.40, 1.35, t, dist);
	g += wave(p, vec2(0.72, -0.55), 0.25, 1.90, t, dist);
	g += wave(p, vec2(-1.10, -0.85), 0.15, 2.60, t, dist);
	g += wave(p, vec2(1.70, 1.15), 0.085, 3.40, t, dist);
	g += wave(p, vec2(-2.30, 2.10), 0.055, 4.30, t, dist);
	return g;
}

// Fine ripples: slope of two scrolling noise layers (finite differences), only near the camera.
vec2 ripple_slope(vec2 p, float t, float dist) {
	float fade = 1.0 - smoothstep(25.0, 140.0, dist);
	if (fade <= 0.001) {
		return vec2(0.0);
	}
	vec2 q1 = p * 2.3 + vec2(t * 0.35, -t * 0.22);
	vec2 q2 = p * 5.1 + vec2(-t * 0.55, t * 0.41);
	float e = 0.12;
	float h1 = vnoise(q1);
	float h2 = vnoise(q2);
	vec2 g1 = vec2(vnoise(q1 + vec2(e, 0.0)) - h1, vnoise(q1 + vec2(0.0, e)) - h1) / e;
	vec2 g2 = vec2(vnoise(q2 + vec2(e, 0.0)) - h2, vnoise(q2 + vec2(0.0, e)) - h2) / e;
	return (g1 * 0.55 + g2 * 0.30) * fade;
}

const float GRAV = 9.81;
// dir offset (rad), wavelength (m), share of amplitude, phase: same numbers as SeaWaves.WAVES
const vec4 WV[4] = vec4[4](vec4(0.0, 38.0, 0.40, 0.7), vec4(0.35, 23.0, 0.28, 2.1), vec4(-0.45, 14.0, 0.20, 4.0), vec4(0.80, 8.5, 0.12, 5.3));

// angular speed rounded to a whole number of cycles per wave_period, so the shared clock wraps without a jump
float qa(float w) {
	float b = TAU / wave_period;
	return max(1.0, round(w / b)) * b;
}

// sets of waves: a few big ones, then a calm spell (same formula as SeaWaves.envelope)
float group_env(vec2 p) {
	float kg = TAU / 180.0;
	float wg = qa(sqrt(GRAV * TAU / 38.0) * 0.45);
	float along = dot(p, wind_dir);
	float across = -p.x * wind_dir.y + p.y * wind_dir.x;
	float g = 0.5 + 0.5 * sin(kg * along - wg * wave_time + 0.9 * sin(across * 0.013));
	g = g * g * (3.0 - 2.0 * g);
	return 1.0 - group_depth * (1.0 - g);
}

// returns (height, slope x, slope z) of the four primary waves. cell = size of a mesh cell here: waves shorter than ~4 cells fade out
vec3 primary_waves(vec2 p, float cell) {
	float base = atan(wind_dir.y, wind_dir.x);
	float h = 0.0;
	vec2 s = vec2(0.0);
	for (int i = 0; i < 4; i++) {
		vec4 w = WV[i];
		float k = TAU / w.y;
		float a = base + w.x;
		vec2 d = vec2(cos(a), sin(a));
		float lod = 1.0 - smoothstep(0.14, 0.30, cell / w.y);
		float ph = k * dot(p, d) - qa(sqrt(GRAV * k)) * wave_time + w.w;
		h += w.z * lod * sin(ph);
		s += d * (w.z * lod * k * cos(ph));
	}
	float amp = wave_amp * group_env(p);
	return vec3(h * amp, s * amp);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float y = sea_y;
	v_wave = 0.0;
	v_slope = vec2(0.0);
	if (use_displacement) {
		float dist = length(wp - CAMERA_POSITION_WORLD);
		float d = dist_to_city(wp.xz);
		float ter = terrain_h(d);
		float cell = max(1.0, dist * 0.075);
		vec3 pr = primary_waves(wp.xz, cell);
		float shoal = mix(0.5, 1.0, smoothstep(0.3, 4.0, sea_y - ter));   // waves shrink in the shallows
		v_wave = pr.x * shoal;
		v_slope = pr.yz * shoal;
		y = sea_y + v_wave;
		if (fx_count + rg_count > 0 && dist < 260.0) {
			y += wfx_eval(wp.xz, fx_time, false, cell).x;   // real 3D waves of the bodies in the water (world/water_fx.gdshaderinc)
		}
		// on the beach the mesh lies on the sand (3 cm above it): that is where the wet film and the foam of a wave running up are drawn
		float sand_y = ter + 0.03 + dist * 0.0003;
		if (sand_y > y) {
			y = sand_y;
		}
		if (d <= 0.001) {
			y = -30.0;   // under the city slab: nothing to draw
		}
	}
	VERTEX.y = y - MODEL_MATRIX[3].y;
	w_pos = vec3(wp.x, y, wp.z);
}

void fragment() {
	vec2 p = w_pos.xz;
	float t = TIME;
	float dist = length(w_pos - CAMERA_POSITION_WORLD);
	float d = dist_to_city(p);
	float ter = terrain_h(d);
	bool below = !FRONT_FACING;

	// depth of the water over the sand at this very pixel: the wave level (v_wave) is part of it, so a crest runs up the beach
	float de = (sea_y + v_wave) - ter;
	de += 0.03 * (vnoise(p * 0.8 + vec2(t * 0.3, 0.0)) - 0.5);

	// ---- wet sand: the sand the water has recently covered stays dark and glossy
	float above = ter - sea_y;
	float wetness = 0.0;
	if (de <= 0.0) {
		wetness = 1.0 - smoothstep(wet_mark - 0.10, wet_mark + 0.03, above);
	}

	vec3 sh = mix(shallow_color, vec3(0.28, 0.40, 0.40), weather_gray * 0.70);
	vec3 dp = mix(deep_color, vec3(0.045, 0.085, 0.11), weather_gray * 0.80);
	vec3 col = mix(sh, dp, smoothstep(0.3, 7.0, de));

	// ---- foam: leading edge of the water, lace left on the wet sand, and the breaking crest in the surf zone
	float edge = (1.0 - smoothstep(0.0, 0.5, de)) * smoothstep(-0.02, 0.06, de);
	float breakup = 0.6 + 0.4 * sin(p.x * 0.9 + t * 1.1) * sin(p.y * 1.1 - t * 0.8);
	float foam = clamp(edge * breakup * 1.3, 0.0, 1.0);
	float lace = smoothstep(-0.16, -0.03, de) * step(de, 0.0) * wetness;
	foam = max(foam, lace * smoothstep(0.50, 0.78, vnoise(p * 3.0 + vec2(t * 0.3, -t * 0.2))) * 0.75);
	float rel = v_wave / max(wave_amp, 0.05);
	float surf = smoothstep(0.30, 0.85, rel) * smoothstep(0.15, 0.5, de) * (1.0 - smoothstep(1.2, 3.2, de));
	foam = clamp(foam + surf * (0.35 + 0.5 * foam_boost) * (0.5 + 0.5 * breakup), 0.0, 1.0);

	if (de <= 0.0 && wetness < 0.01 && foam < 0.01) {
		discard;   // dry sand: the beach mesh shows through
	}

	// ---- surface normal: primary waves (the same ones the physics uses) + chop + ripples
	float calm = mix(0.35, 1.0, smoothstep(0.0, 3.0, de));
	// wind gusts: slow patches of rougher and calmer water travelling over the sea (breaks the uniform look)
	float gust = 0.55 + 0.9 * vnoise(p * 0.02 + vec2(t * 0.025, -t * 0.018));
	vec2 sl = v_slope * 1.4;
	if (quality >= 1) {
		sl += swell_slope(p, t, dist) * wave_strength * calm * (0.35 + 0.9 * chop) * mix(0.8, 1.25, gust - 0.55);
	}
	vec2 rp = vec2(0.0);
	if (quality >= 2) {
		rp = ripple_slope(p, t, dist) * ripple_strength * 0.10 * calm * gust;
	}
	// section 3: circular waves, ripples round bodies and wakes (world/WaterEffects.gd)
	vec3 wfx = vec3(0.0);
	if (!below && dist < 160.0 && fx_count + rg_count > 0) {
		wfx = wfx_surface(p, fx_time);
		sl += wfx.xy;
	}
	float slope_len = length(sl);

	// white caps: steep crests break into foam (more of them in rough weather)
	float cap_lo = mix(0.085, 0.04, foam_boost);
	float cap_noise = 0.6;
	if (quality >= 1) {
		cap_noise = vnoise(p * 1.7 + vec2(t * 0.4, -t * 0.3));
		// lace: the thin veins of a ridged noise look like the cellular foam of real whitecaps
		float lace = 1.0 - abs(vnoise(p * 2.9 + vec2(-t * 0.25, t * 0.35)) * 2.0 - 1.0);
		cap_noise = mix(cap_noise, lace, 0.5);
	}
	float caps = smoothstep(cap_lo, cap_lo + 0.075, slope_len) * smoothstep(0.35, 0.75, cap_noise) * whitecaps * (1.0 + foam_boost);
	caps *= smoothstep(1.5, 5.0, de) * (1.0 - smoothstep(60.0, 260.0, dist));
	foam = clamp(foam + caps * 0.75 + wfx.z, 0.0, 1.0);

	vec3 n_world = sg_dir(vec3(-(sl.x + rp.x), 1.0, -(sl.y + rp.y)), vec3(0.0, 1.0, 0.0));
	n_world = sg_dir(mix(n_world, vec3(0.0, 1.0, 0.0), foam * 0.8), vec3(0.0, 1.0, 0.0));
	vec3 nrm = sg_dir((VIEW_MATRIX * vec4(n_world, 0.0)).xyz, vec3(0.0, 0.0, 1.0));
	if (below) {
		nrm = -nrm;
	}
	NORMAL = nrm;

	// ---- Fresnel (water: F0 = 0.02): mirror at grazing angles, see-through looking down
	vec3 v_world = sg_dir(CAMERA_POSITION_WORLD - w_pos, vec3(0.0, 1.0, 0.0));
	float ndv = clamp(dot(n_world, v_world), 0.0, 1.0);
	float fres = (0.02 + 0.98 * pow(1.0 - ndv, 5.0)) * (below ? 0.0 : 1.0);

	vec3 sd = sg_dir(sky_sun_dir, vec3(0.0, 1.0, 0.0));
	float sun_up = smoothstep(-0.05, 0.25, sd.y);
	float sss = pow(clamp(dot(-v_world, sd) * 0.5 + 0.5, 0.0, 1.0), 3.0) * smoothstep(0.03, 0.14, slope_len) * sun_up;
	col += sh * sss * 0.35 * (1.0 - foam) * smoothstep(1.0, 6.0, de) * (1.0 - weather_gray * 0.6);
	// emerald light shining through the thin wave crests (strongest looking toward the sun)
	float crest_k = smoothstep(0.45, 0.95, rel);
	float fwd = pow(clamp(dot(-v_world, sd), 0.0, 1.0), 3.0);
	col += vec3(0.02, 0.20, 0.20) * (0.25 + 0.75 * fwd) * crest_k * sun_up * (1.0 - foam) * (1.0 - weather_gray * 0.6) * smoothstep(1.0, 5.0, de);

	// sky colour mirrored at grazing angles (horizon_color follows the sky: day / dusk / night) + slow colour patches in the deep water
	vec3 r_world = reflect(-v_world, n_world);
	float refl_up = sqrt(clamp(r_world.y, 0.0, 1.0));                      // the higher the mirrored ray looks, the deeper blue the sky
	float wave_ao = clamp(0.55 + 0.45 * (n_world.y * 0.5 + 0.5), 0.45, 1.0);   // wave troughs and shielded slopes see less skylight
	vec3 sky_col = mix(horizon_color * 1.05, horizon_color * vec3(0.42, 0.62, 1.15), refl_up) * wave_ao;
	// the sunrise / sunset band is mirrored in the water, on the sun's side (same twilight curve as DayNightCycle's dusk_k)
	float dusk_s = exp(-pow((sd.y + 0.02) / 0.15, 2.0));
	float sun_side = pow(clamp(dot(normalize(r_world.xz + vec2(0.0001)), normalize(sd.xz + vec2(0.0001))) * 0.5 + 0.5, 0.0, 1.0), 3.0);
	sky_col = mix(sky_col, vec3(1.0, 0.48, 0.20) * wave_ao, clamp(dusk_s * sun_side * (1.0 - refl_up) * 0.70, 0.0, 0.7) * (1.0 - weather_gray * 0.6));
	col = mix(col, sky_col, clamp(fres * 0.65 * mirror_boost, 0.0, 0.85) * (1.0 - foam) * smoothstep(0.3, 2.0, de));
	col *= mix(1.0, 0.88 + 0.2 * vnoise(p * 0.012 + vec2(t * 0.01, 0.0)), smoothstep(2.0, 7.0, de));

	float alpha = clamp(de / 0.25, 0.0, 1.0) * mix(0.35, 0.96, smoothstep(0.0, 2.0, de));
	alpha = max(alpha, foam * 0.9);
	alpha = clamp(alpha + fres * mirror_boost * 0.9 * smoothstep(0.0, 0.8, de), 0.0, 1.0);
	if (below) {
		alpha *= 0.6;
	}

	// ---- sun glitter (weaker under cloud)
	float rs = max(dot(r_world, sd), 0.0) * step(0.0, r_world.y);
	float far_k = smoothstep(80.0, 700.0, dist);   // far away the glitter lane gets broader and silkier (no shimmer)
	float lobe = pow(rs, mix(160.0, 70.0, far_k)) * mix(0.55, 0.75, far_k) + pow(rs, mix(1800.0, 420.0, far_k)) * mix(4.0, 2.2, far_k);
	float spark = 0.55 + 0.45 * vnoise(p * 2.6 + vec2(t * 0.9, t * 0.6));
	float clear_sky = (1.0 - weather_gray * 0.85) * (below ? 0.0 : 1.0);
	vec3 glint_c = mix(sun_glint_color, vec3(1.0, 0.50, 0.22), 1.0 - smoothstep(0.02, 0.30, sd.y));   // the glitter path turns orange / red with the low sun
	vec3 glitter = glint_c * lobe * spark * sun_up * glitter_strength * (1.0 - foam) * clear_sky;
	alpha = max(alpha, clamp(lobe * 1.5 * sun_up * glitter_strength * clear_sky, 0.0, 1.0));

	// ---- wet film on the sand just behind the water's edge
	float wf = smoothstep(0.0, 0.12, de);
	vec3 wet_col = vec3(0.16, 0.125, 0.09) * (1.0 - weather_gray * 0.25);
	alpha = max(alpha, wetness * 0.5 * (1.0 - wf));

	ALBEDO = mix(mix(wet_col, col, wf), foam_color, foam);
	if (fx_debug > 0.5) {
		ALBEDO = mix(ALBEDO, vec3(1.0, 0.1, 0.1), wfx_debug_mask(p) * 0.8);
	}
	ROUGHNESS = mix(mix(0.22, 0.04, wf), 0.9, foam);
	SPECULAR = 0.5 + 0.5 * mirror_boost;
	METALLIC = 0.0;

	// ---- far away: only a light haze. The old "melt into the horizon colour" (the water turned opaque beyond fade_start) is removed:
	// the far sea keeps its own transparency, so there is no solid band at the sea limit and the far trees / land stay visible.
	float haze = (1.0 - exp(-dist * 0.00045)) * 0.30;
	// far water takes the horizon colour (colour only: ALPHA stays, so far trees / land still show) instead of staying dark blue = black at a distance
	float far_f = smoothstep(fade_start, fade_end, dist);
	ALBEDO *= (1.0 - far_f);
	EMISSION = glitter * (1.0 - far_f) + horizon_color * (haze * (1.0 - far_f) * 0.5 + far_f);
	ALPHA = alpha;
	// glitch protection: no NaN / inf colour or alpha leaves this shader
	ALBEDO = sg_col(ALBEDO, vec3(0.0), 4.0);
	EMISSION = sg_col(EMISSION, horizon_color, 16.0);
	ALPHA = clamp(sg_f(ALPHA, 1.0), 0.0, 1.0);
}
