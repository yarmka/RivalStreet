shader_type spatial;
#include "res://world/shader_guard.gdshaderinc"
// Weather overlay for every surface of the map (set as `material_overlay` by world/WeatherController.gd, only while it is
// raining or snowing, and removed when the ground is dry again).
//
//  * WET   (weather_wet 0..1):  the ground darkens and turns glossy; on flat ground water PUDDLES appear (irregular
//                               patches made from noise). Puddles are very smooth, so the engine mirrors the sky in them
//                               (the sky radiance map + the sun's highlight) - a cheap, fake reflection that looks real
//                               and costs almost nothing. Falling rain draws expanding ripple rings in them.
//  * SNOW  (weather_snow 0..1): a white layer that grows on every up-facing surface (ground, crate tops, platforms, tree
//                               branches ...), thicker on flat parts, patchy on steep parts. It is raised a few
//                               centimetres, so the player stands IN the snow. Footprints are drawn by WeatherController.
//
// Both amounts are GLOBAL uniforms (project.godot [shader_globals]); changing them each frame is free.

render_mode blend_mix, cull_back, depth_draw_never, diffuse_burley, specular_schlick_ggx;

global uniform float weather_wet;
global uniform float weather_snow;
global uniform float weather_rain;  // how hard it rains right now (ripples in the puddles)
global uniform float sky_cloud_time;
global uniform vec3 sky_sun_dir;

uniform sampler2D skyline_tex : filter_linear, repeat_enable;   // the SAME baked city skyline the car paint reflects (DayNightCycle builds it, 256 x 1)
uniform float skyline_on = 0.0;
uniform vec3 snow_color : source_color = vec3(0.91, 0.94, 1.0);
uniform vec3 water_color : source_color = vec3(0.34, 0.36, 0.38);     // damp (not flooded) ground: just darker
uniform vec3 puddle_color : source_color = vec3(0.92, 0.95, 0.98);     // tint of the mirror of standing water: almost white, so the sky, the sun and the skyline show clearly (the water is NOT black any more)
// Basin map (world/PuddleMap.gd, one texture): R = how much of a basin this spot is (water collects there first), G / B = ground height (16 bit)
uniform sampler2D basin_tex : filter_linear, repeat_disable;
uniform sampler2D basin_tex_n : filter_nearest, repeat_disable;
uniform vec4 basin_rect = vec4(0.0, 0.0, 1.0, 0.0);   // x0, z0, 1 / cell size
uniform vec2 basin_size = vec2(1.0, 1.0);             // cells in x / z
uniform float basin_on = 0.0;                         // 1 = the map is built and set

// Snow mask (world/SnowMask.gd, one texture): R = snow may lie here (0 on asphalt / grass), G / B = ground height. Only ground level is masked: roofs, crate tops and bridges keep their snow.
uniform sampler2D snow_tex : filter_linear, repeat_disable;
uniform sampler2D snow_tex_n : filter_nearest, repeat_disable;
uniform vec4 snow_rect = vec4(0.0, 0.0, 1.0, 0.0);   // x0, z0, 1 / cell size
uniform vec2 snow_size = vec2(1.0, 1.0);             // cells in x / z
uniform float snow_on = 0.0;                         // 1 = the mask is built and set

// Rings made by wheels / feet that enter a puddle (world/WaterEffects.gd fills them, WeatherController.set_puddle_rings passes them): x, z, age (s), power
uniform vec4 pd_a[12];
uniform int pd_count = 0;

varying vec3 w_pos;
varying vec3 w_nrm;

// A hash without the stripes / squares of the old fract(p * big) hash.
float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

const mat2 ROT = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));

// fractal noise with a rotation per octave: the shapes do not line up with the world grid
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise2(p);
		p = ROT * p * 2.03 + vec2(17.0, 3.0);
		a *= 0.5;
	}
	return v / 0.875;
}

// Expanding rain rings: one random ring per cell, two layers of cells. The ring never grows past its cell
// (max radius + centre offset < half a cell), so the rings stay round instead of being cut into squares.
vec2 ripples(vec2 p, float t) {
	vec2 offs = vec2(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float fl = float(layer);
		vec2 q = p * (2.6 + fl * 1.7) + fl * 13.7;
		vec2 id = floor(q);
		vec2 f = fract(q) - 0.5;
		float h = hash21(id + fl * 7.1);
		float ph = fract(t * (0.70 + 0.30 * fl) + h);
		vec2 c = (vec2(hash21(id + 3.3), hash21(id + 9.1)) - 0.5) * 0.20;
		vec2 d = f - c;
		float r = length(d);
		float ring = ph * 0.26;
		float w = exp(-pow((r - ring) / 0.03, 2.0)) * (1.0 - ph) * step(0.30, hash21(id + 5.5));
		offs += normalize(d + vec2(0.0001)) * w * sin((r - ring) * 60.0);
	}
	return offs;
}

// Splash rings of vehicles / people in the puddles: xy = normal offset (the wave), z = crest brightness 0..1. Only runs where pd_count > 0.
vec3 puddle_rings(vec2 p) {
	vec2 offs = vec2(0.0);
	float crest = 0.0;
	for (int i = 0; i < 12; i++) {
		if (i >= pd_count) {
			break;
		}
		vec4 a = pd_a[i];
		vec2 dv = p - a.xy;
		float d = length(dv);
		float xx = d - (0.15 + a.z * 1.6);   // distance from the ring front (it spreads at 1.6 m/s)
		float w = 0.10 + 0.10 * a.z;
		if (abs(xx) > w * 3.0) {
			continue;
		}
		float env = a.w * exp(-a.z * 2.4) * smoothstep(0.0, 0.05, a.z);
		float g = exp(-xx * xx / (2.0 * w * w));
		offs += (dv / max(d, 0.001)) * sin(xx * 38.0) * g * env;
		crest += g * env;
	}
	return vec3(offs, crest);
}

void vertex() {
	vec3 wn = sg_dir((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz, vec3(0.0, 1.0, 0.0));
	float up = smoothstep(0.35, 0.85, wn.y);
	// 4 mm above the real surface (no z-fighting with it) + the snow thickness (up to 3.5 cm) on up-facing parts
	// the offset is in WORLD metres: the mesh's own scale is divided out (a model imported in cm, or a node scaled x100, used to lift
	// the snow layer by metres: "snow floating in the air" that swallowed the car and the player)
	float sc = max(length(MODEL_MATRIX[0].xyz), 0.0001);
	VERTEX += sg_dir(NORMAL, vec3(0.0, 1.0, 0.0)) * (0.004 + 0.035 * weather_snow * up) / sc;
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = wn;
}

void fragment() {
	vec3 wn = sg_dir(w_nrm, vec3(0.0, 1.0, 0.0));
	float up = clamp(wn.y, 0.0, 1.0);
	float flat_k = smoothstep(0.90, 0.985, up);   // 1 only on (almost) flat surfaces
	vec2 xz = w_pos.xz;

	float alpha = 0.0;
	vec3 albedo = vec3(0.5);
	float rough = 0.5;
	float spec = 0.5;
	float metal = 0.0;
	vec3 emis = vec3(0.0);
	vec3 nrm_off = vec3(0.0); // world-space normal offset (ripples, snow grain)

	// ------------------------------------------------------------ snow
	float snow_a = 0.0;
	if (weather_snow > 0.01) {
		float n = fbm3(xz * 1.4);
		// snow stays on up-facing surfaces; steep ones only get patches
		float cover_k = smoothstep(0.25, 0.80, up) * mix(0.55, 1.0, flat_k);
		// where the snow may not lie (asphalt, grass, chosen places): the mask bakes it in; the flat ground level only
		if (snow_on > 0.5) {
			vec2 sf = (xz - snow_rect.xy) * snow_rect.z;
			vec2 suv = clamp((sf + 0.5) / max(snow_size, vec2(1.0)), vec2(0.0), vec2(1.0));
			float s_in = step(0.0, sf.x) * step(0.0, sf.y) * step(sf.x, snow_size.x - 1.0) * step(sf.y, snow_size.y - 1.0);
			float s_ok = smoothstep(0.35, 0.65, textureLod(snow_tex, suv, 0.0).r);
			vec4 sn = textureLod(snow_tex_n, suv, 0.0);
			float sgy = (sn.g * 255.0 * 256.0 + sn.b * 255.0) / 65535.0 * 220.0 - 60.0;
			float s_gnd = 1.0 - smoothstep(1.0, 1.6, abs(w_pos.y - sgy));
			cover_k *= mix(1.0, s_ok, s_gnd * s_in);
		}
		float amount = weather_snow * cover_k * 1.25;
		snow_a = smoothstep(0.05, 0.65, amount + (n - 0.5) * 0.18); // soft film while it builds up: no dark speckles of bare ground
		// soft grain + drifts so the snow is not a flat white sheet; it is slightly bluish in the hollows
		float drift = noise2(xz * 9.0) * 0.5 + noise2(xz * 23.0) * 0.5;
		albedo = snow_color * (0.95 + 0.08 * drift) * mix(vec3(0.93, 0.96, 1.0), vec3(1.0), n);
		rough = 0.80;
		spec = 0.50;
		alpha = snow_a * 0.93;   // not fully opaque: the texture of the object stays faintly visible under the snow
		// small bumps: the light catches the grain, the surface is no longer perfectly smooth
		float g0 = noise2(xz * 12.0);
		float gx = noise2((xz + vec2(0.05, 0.0)) * 12.0) - g0;
		float gz = noise2((xz + vec2(0.0, 0.05)) * 12.0) - g0;
		nrm_off += vec3(gx, 0.0, gz) * 0.6 * snow_a; // gentle grain (the strong bumps made dark specks)
		// a few glints in daylight
		vec2 cell = floor(xz * 70.0);
		float glint = step(0.993, hash21(cell)) * (0.5 + 0.5 * sin(sky_cloud_time * 3.0 + hash21(cell + 1.7) * 40.0));
		emis = vec3(glint * 0.8) * snow_a * smoothstep(-0.10, 0.30, sky_sun_dir.y);
	}

	// ------------------------------------------------------------ wet ground + puddles
	if (weather_wet > 0.01) {
		float dry_snow = 1.0 - snow_a;
		// organic puddle outlines: warped, rotated noise gives round blobs instead of squares / lines
		vec2 q = xz * 0.30;
		q += 0.9 * vec2(noise2(q * 1.3 + 3.1), noise2(q * 1.3 + 8.7));
		float nn = fbm3(q);
		// where is the water going to collect? The basin map tells (lower than the surroundings = puddle first). Reads are textureLod: no derivatives.
		vec2 bf = (xz - basin_rect.xy) * basin_rect.z;
		vec2 buv = clamp((bf + 0.5) / max(basin_size, vec2(1.0)), vec2(0.0), vec2(1.0));
		float in_map = basin_on * step(0.0, bf.x) * step(0.0, bf.y) * step(bf.x, basin_size.x - 1.0) * step(bf.y, basin_size.y - 1.0);
		float basin = textureLod(basin_tex, buv, 0.0).r;
		vec4 bn = textureLod(basin_tex_n, buv, 0.0);
		float gy = (bn.g * 255.0 * 256.0 + bn.b * 255.0) / 65535.0 * 220.0 - 60.0;
		float g_k = mix(1.0, 1.0 - smoothstep(1.0, 1.6, abs(w_pos.y - gy)), in_map);   // roofs, crate tops, bridges: not at ground level, no puddles
		// puddles grow with the wetness and, because of the square root, shrink slowly as the ground dries
		float pw = sqrt(weather_wet);
		// with a map: basins fill first (even in light rain) and the water spreads outwards; ordinary flat ground gets puddles in heavy rain
		float pv = mix(nn, nn * 0.55 + basin * 0.65, in_map);
		float thr = mix(0.60 - 0.28 * pw, mix(0.72, 0.22, pw), in_map);   // lower threshold = many more puddles (basins still fill first)
		float puddle = smoothstep(thr, thr + 0.04, pv) * flat_k * g_k;
		// a thin, irregular rim of damp ground around every puddle
		float rim = smoothstep(thr - 0.07, thr, pv) * flat_k * g_k;
		float wet_dark = (0.12 * weather_wet) * smoothstep(0.30, 0.85, up);

		float wet_alpha = max(wet_dark, rim * 0.45 * weather_wet);
		// clear water: see-through when you look straight down (the ground shows, darkened), a solid mirror at grazing angles (Fresnel)
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		float pdepth0 = smoothstep(thr, thr + 0.16, pv);
		wet_alpha = max(wet_alpha, puddle * mix(0.50, 0.95, fres) * mix(0.80, 1.0, pdepth0));

		// puddle ripples (only while it is really raining)
		float rip_amount = puddle * weather_rain;
		vec2 ro = ripples(xz, sky_cloud_time) * 0.55 * rip_amount;
		// a little wind wobble on the surface (very soft, slow) so the mirror is alive; stronger while it rains
		vec2 wob = vec2(noise2(xz * 3.1 + vec2(sky_cloud_time * 0.35, 0.0)), noise2(xz * 3.1 + vec2(7.3, sky_cloud_time * 0.31))) - 0.5;
		ro += wob * 0.035 * puddle * (0.4 + 0.6 * weather_rain);
		// wheels / feet that splash in the puddle: expanding rings (bent normal + a lighter crest)
		float rg_crest = 0.0;
		if (pd_count > 0 && puddle > 0.02) {
			vec3 pr = puddle_rings(xz);
			ro += pr.xy * 0.9 * puddle;
			rg_crest = clamp(pr.z, 0.0, 1.0) * puddle;
			wet_alpha = max(wet_alpha, rg_crest * 0.9);
		}
		vec3 off_w = vec3(ro.x, 0.0, ro.y);
		// depth: shallow rim (see-through, ground shows) -> deeper middle (darker, more mirror)
		float pdepth = smoothstep(thr, thr + 0.16, pv) * flat_k * g_k;

		// standing water mirrors the sky: a mid-grey reflective surface, so the sky radiance map shows in it
		// (a dark albedo would give dead, black patches; the mirror is nearly full strength so the sky is clearly visible)
		vec3 wcol = mix(water_color, puddle_color * mix(1.0, 0.84, pdepth), puddle);
		wcol = mix(wcol, vec3(1.0), rg_crest * 0.30);
		float wrough = mix(0.32, 0.012, puddle);
		float wspec = mix(0.5, 1.0, puddle);
		float wmetal = puddle * 0.97;   // a bright mirror: it reflects the sky radiance map and the sun's glint (the alpha above makes it see-through)

		// baked skyline in the puddle: the same silhouettes + wall colours as in the car paint (see sky_day_night.gdshader), found with
		// the mirror direction. Only up-going directions, only inside puddles; added as light so it shows on the dark water.
		if (skyline_on > 0.5 && puddle > 0.02) {
			vec3 nw = normalize(vec3(ro.x, 1.0, ro.y));
			vec3 vw = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
			vec3 rd = reflect(-vw, nw);
			if (rd.y > 0.0) {
				float saz = atan(rd.z, rd.x + 0.00001) / 6.2831853 + 0.5;
				vec4 sk = textureLod(skyline_tex, vec2(saz, 0.5), 0.0);
				float top_ang = sk.r * 1.2;
				float elev = asin(clamp(rd.y, -1.0, 1.0));
				float bm = (1.0 - smoothstep(top_ang - 0.025, top_ang + 0.012, elev)) * step(0.004, sk.r);
				vec3 sdir = normalize(sky_sun_dir);
				vec2 wall_n = -normalize(rd.xz + vec2(0.0001));
				float facing = clamp(dot(wall_n, normalize(sdir.xz + vec2(0.0001))) * 0.5 + 0.5, 0.0, 1.0);
				float sun_up = smoothstep(-0.05, 0.25, sdir.y);
				vec3 base_b = mix(vec3(0.20, 0.23, 0.28), vec3(0.34, 0.37, 0.42), hash21(vec2(floor(saz * 256.0), 3.0)));
				vec3 lit_b = base_b * (0.30 + 1.15 * facing * sun_up);
				lit_b = mix(lit_b, vec3(0.50, 0.55, 0.62) * (0.25 + 0.75 * sun_up), (1.0 - sk.g) * 0.55);
				float win = step(0.55, fract(elev * 70.0)) * step(0.45, fract(saz * 1400.0));
				lit_b += vec3(1.0, 0.78, 0.45) * win * (1.0 - sun_up) * 0.35 * hash21(floor(vec2(saz * 1400.0, elev * 70.0)));
				emis += lit_b * bm * puddle * (0.40 + 0.25 * pdepth) * (1.0 - snow_a);
			}
		}

		albedo = mix(wcol, albedo, snow_a);
		rough = mix(wrough, rough, snow_a);
		spec = mix(wspec, spec, snow_a);
		metal = wmetal * dry_snow;
		alpha = mix(wet_alpha * dry_snow, 1.0, snow_a);
		nrm_off += off_w * dry_snow;
	}

	if (alpha < 0.01) {
		discard;
	}

	vec3 view_nrm = NORMAL;
	if (dot(nrm_off, nrm_off) > 0.000001) {
		view_nrm = sg_dir(NORMAL + (VIEW_MATRIX * vec4(nrm_off, 0.0)).xyz, NORMAL);
	}
	NORMAL = view_nrm;
	ALBEDO = sg_col(albedo, vec3(0.5), 4.0);   // glitch protection
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = metal;
	EMISSION = sg_col(emis, vec3(0.0), 8.0);
	ALPHA = clamp(sg_f(alpha, 0.0), 0.0, 1.0);
}
