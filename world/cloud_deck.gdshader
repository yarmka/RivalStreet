shader_type spatial;
#include "res://world/shader_guard.gdshaderinc"
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, fog_disabled;
// A cloud DECK: one slab of volumetric cumulus between two altitudes (y0..y1), drawn by a short ray-march (4-8 steps) on ONE
// full-screen quad. It replaces the old camera-facing puffs: from the ground it has real depth and a flat base, from a plane it is a
// sea of clouds you can fly over, into and through.
//  - the noise is ONE small seamless texture (world/CloudField.gd builds it); every sample is a textureLod (no derivatives needed),
//  - steps are spaced quadratically: fine near the camera (flying through detail), coarse far away; the sample LOD grows with the step,
//  - a pixel whose ray cannot reach any cloud is rejected after one fetch (steep rays) or never drawn (ray misses the slab),
//  - the quad writes DEPTH at the first cloud it meets: buildings / terrain / planes in FRONT of the cloud cover it, the ones behind do not.
// Colours, weather, time of day come from world/DayNightCycle.gd through world/CloudField.gd (set_look / set_storm / set_moon).

global uniform vec3 sky_sun_dir;
global uniform float sky_cloud_time;

uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;   // equalised seamless noise, R = 0..1 (uniform histogram)
uniform vec3 cloud_light : source_color = vec3(0.93, 0.94, 0.96);
uniform vec3 cloud_dark : source_color = vec3(0.46, 0.51, 0.62);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
uniform vec3 glow_color : source_color = vec3(1.0, 0.45, 0.18);
uniform vec3 horizon_color : source_color = vec3(0.65, 0.74, 0.85);
uniform float dusk_k = 0.0;
uniform float night_k = 0.0;
uniform float overcast = 0.0;
uniform float flash = 0.0;
uniform float moon_k = 0.0;
uniform float storm = 0.0;
uniform float thr = 0.66;            // cloud where the noise is above this (1 - coverage)
uniform float cam_far = 20000.0;     // the camera's far plane (CloudField pushes it)
uniform float y0 = 900.0;            // slab base / top (world metres)
uniform float y1 = 1140.0;
uniform float tile = 3000.0;         // metres covered by one tile of the noise
uniform vec2 wind = vec2(6.0, 2.4);  // metres per second
uniform float ext = 0.05;            // extinction per metre at full density
uniform int steps = 12;              // 1..16
uniform float lit = 1.0;             // 1 = one extra sample toward the sun per step (self shadow); 0 = cheap height shading
uniform float strength = 1.0;        // layer opacity (the high deck fades in with altitude)
uniform float max_dist = 18000.0;    // clouds melt away completely at this distance
uniform float haze_a = 5000.0;       // distance where far clouds start to melt into the horizon colour
uniform float haze_b = 16000.0;
uniform sampler3D noise3d : filter_linear, repeat_enable;   // 32^3 billow noise (R billows, G soft), baked by world/CloudBake.gd
uniform float use3d = 0.0;
uniform int mode = 0;                // 0 = cumulus (full warped shape), 1 = stratus / altocumulus (3 samples), 2 = cirrus wisps (3 samples, stretched)
uniform vec2 aniso = vec2(1.0, 1.0); // stretches the noise (cirrus streaks)
uniform vec2 uv_off = vec2(0.0);     // each layer reads a different part of the noise
uniform float soft = 0.2;            // edge softness (bigger = wispier edge)
uniform float amax = 0.93;           // maximum opacity of the layer (cirrus is thin)

varying vec3 v_dir;

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
	vec4 p = INV_PROJECTION_MATRIX * vec4(VERTEX.xy, 1.0, 1.0);
	v_dir = p.xyz / p.w;
}

// Henyey-Greenstein lobe (without the 1/4pi, the caller scales it)
float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / pow(max(1.0 + g2 - 2.0 * g * c, 1.0e-3), 1.5);
}

// interleaved gradient noise: a cheap per-pixel offset that hides the step pattern
float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

// Cloud shape (2D): warped so no cloud is round, a slow "size" field makes some regions big clouds and others small ones.
// cs_shape > 0 = cloud. About 15 % less sky is covered than with the raw coverage value.
float nz(vec2 uv, vec2 gx, vec2 gy) { return textureGrad(noise_tex, uv, gx, gy).r; }

float cs_full(vec2 uv, vec2 gx, vec2 gy) {
	float c = 1.0 - thr;
	float t = thr + max(c - 0.25, 0.0) * 0.4 * (1.0 - smoothstep(0.65, 0.95, c));
	vec2 w = vec2(nz(uv * 1.9 + vec2(0.13, 0.57), gx * 1.9, gy * 1.9), nz(uv * 1.9 + vec2(0.61, 0.29), gx * 1.9, gy * 1.9)) - 0.5;
	vec2 p = uv + w * 0.09;
	float size = nz(uv * 0.42 + vec2(0.43, 0.19), gx * 0.42, gy * 0.42) - 0.5;
	float s = nz(p * 0.6, gx * 0.6, gy * 0.6) - t + size * 0.55 - 0.085;
	float small = nz(p * 1.7 + vec2(0.23, 0.77), gx * 1.7, gy * 1.7) - t - 0.14 - max(size, 0.0) * 0.5;
	s = max(s, small * 0.7 - 1.0);   // isolated small clouds removed completely: only the big masses stay
	s += (nz(p * 6.1, gx * 6.1, gy * 6.1) - 0.5) * 0.09 + (nz(p * 15.0 + vec2(0.3, 0.8), gx * 15.0, gy * 15.0) - 0.5) * 0.035;
	return s;
}

// Cheap shape for the thin / flat layers: 3 fetches instead of 7. Same sign rule (> 0 = cloud).
float layer_shape(vec2 uv, vec2 gx, vec2 gy) {
	uv = uv * aniso + uv_off;
	gx *= aniso;
	gy *= aniso;
	if (mode == 0) {
		return cs_full(uv, gx, gy);
	}
	float base = nz(uv * 0.8, gx * 0.8, gy * 0.8);
	float det = nz(uv * 3.7 + vec2(0.3, 0.6), gx * 3.7, gy * 3.7);
	float fine = (mode == 2) ? nz(uv * 11.0 + vec2(0.1, 0.9), gx * 11.0, gy * 11.0) : det;
	return base - thr + (det - 0.5) * 0.24 + (fine - 0.5) * 0.10 - 0.04;
}

// Cloud density 0..1 at a world position (used when flying in / above the deck). Same shape as the view from the ground.
float cloud_d(vec3 p, float lod, float det_w) {
	vec2 uv = (p.xz - wind * sky_cloud_time) / tile;
	float g = exp2(lod) / 256.0;
	float s = layer_shape(uv, vec2(g, 0.0), vec2(0.0, g));   // > 0 = inside a cloud footprint; bigger = bigger / taller cloud
	float h = clamp((p.y - y0) / max(y1 - y0, 1.0), 0.0, 1.0);
	if (mode == 0) {
		// Billowy 3D cumulus: the erosion noise slides sideways with height (walls lean and bulge), the height weight is
		// flat at the base and thins toward the top, and a bigger footprint s lets the cloud grow taller (dome-shaped tops).
		float e1;
		float e2;
		if (use3d > 0.5) {
			// real 3D noise (world position, drifts with the wind): true billows. The fine fetch is skipped for far samples (lod grows with distance).
			vec3 q = vec3(p.x - wind.x * sky_cloud_time, p.y, p.z - wind.y * sky_cloud_time) / 1100.0;
			vec2 n1 = textureLod(noise3d, q, 0.0).rg;
			e1 = n1.g - 0.5;
			e2 = (n1.r - 0.5) * 0.9;
			if (lod < 2.5) {
				vec2 n2 = textureLod(noise3d, q * 3.1 + vec3(0.37, 0.11, 0.53), 0.0).rg;
				e2 += (n2.r - 0.5) * 0.45 + (n2.g - 0.5) * 0.15;   // cauliflower lumps, near only
			}
		} else {
			vec2 gx = vec2(g, 0.0);
			vec2 gy = vec2(0.0, g);
			e1 = nz(uv * 3.1 + vec2(h * 0.37, h * 0.21) + 0.5, gx * 3.1, gy * 3.1) - 0.5;
			e2 = nz(uv * 8.3 + vec2(-h * 0.53, h * 0.29), gx * 8.3, gy * 8.3) - 0.5;
			e2 += (nz(uv * 17.0 + vec2(h * 0.7, h * 0.4), gx * 17.0, gy * 17.0) - 0.5) * 0.22;
		}
		float w = smoothstep(0.0, 0.08, h) * (1.0 - smoothstep(0.30, 1.0, h));
		float v = s + e1 * 0.32 + e2 * 0.20 - (1.0 - w) * 0.30;
		return smoothstep(0.06, soft + 0.06, v) * smoothstep(0.0, 0.05, h);   // the faint fringe (tiny detached specks) is cut off
	}
	float top = clamp(0.3 + s * 3.0, 0.0, 1.0);
	float vprof = smoothstep(0.0, 0.10, h) * (1.0 - smoothstep(top * 0.55, top, h));
	return smoothstep(-0.02, soft, s) * vprof;
}

// Daytime colour of the cloud, matched to the reference photo: its cloud pixels run from (0.51,0.60,0.72) in the shade to (0.99,0.99,1.0) in the sun,
// always blue-tinted in the shade (measured percentile by percentile). Maps the computed brightness to that colour: 7 mixes, no fetches.
vec3 ref_tone(vec3 c) {
	float L = dot(c, vec3(0.299, 0.587, 0.114));
	L = (L - 0.84) * 1.5 + 0.90;   // more contrast between the sunlit top and the shaded belly (the reference has strong modelling)
	vec3 r = vec3(0.510, 0.598, 0.715);
	r = mix(r, vec3(0.614, 0.696, 0.805), smoothstep(0.72, 0.76, L));
	r = mix(r, vec3(0.700, 0.770, 0.860), smoothstep(0.76, 0.80, L));
	r = mix(r, vec3(0.780, 0.830, 0.900), smoothstep(0.80, 0.85, L));
	r = mix(r, vec3(0.860, 0.889, 0.943), smoothstep(0.85, 0.90, L));
	r = mix(r, vec3(0.930, 0.948, 0.981), smoothstep(0.90, 0.97, L));
	r = mix(r, vec3(0.987, 0.993, 0.997), smoothstep(0.97, 1.10, L));
	return r;
}

void fragment() {
	vec3 rd = (INV_VIEW_MATRIX * vec4(sg_dir(v_dir, vec3(0.0, 0.0, -1.0)), 0.0)).xyz;
	vec3 ro = INV_VIEW_MATRIX[3].xyz;
	vec3 sun = sg_dir(sky_sun_dir, vec3(0.0, 1.0, 0.0));

	bool outside = mode != 0 && (ro.y < y0 - 40.0 || ro.y > y1 + 40.0);   // the cumulus is ALWAYS marched (real depth from the ground too); flat layers are single-sample
	float face = ro.y < y0 ? 1.0 : -1.0;               // looking up at it, or down on it
	// derivatives are taken for every pixel, before any discard
	float pt = abs(y0 + 0.2 * (y1 - y0) - ro.y) / max(rd.y * face, 0.008);
	vec2 uv0 = (ro.xz + rd.xz * pt - wind * sky_cloud_time) / tile;
	vec2 gx0 = dFdx(uv0);
	vec2 gy0 = dFdy(uv0);

	float trans = 1.0;
	vec3 acc = vec3(0.0);
	float first_t = -1.0;
	float cs = dot(rd, sun);
	float sun_vis = smoothstep(-0.05, 0.10, sun.y) * (1.0 - night_k);
	float ph = 0.32 + hg(cs, 0.70) * 0.05 + hg(cs, -0.25) * 0.03;

	if (outside) {
		if (rd.y * face < 0.008 || pt > max_dist) {
			discard;
		}
		float sh = layer_shape(uv0, gx0, gy0);
		float d = smoothstep(-0.02, soft, sh);
		if (d > 0.003) {
			float thick = clamp(sh * 3.0, 0.0, 1.0);   // thick middle = darker base, thin edge = bright
			float ds = thick;
			if (lit > 0.5) {
				ds = clamp(layer_shape(uv0 + sun.xz * (90.0 / tile), gx0, gy0) * 3.0, 0.0, 1.0);
			}
			vec3 col = mix(cloud_light, cloud_dark, thick * 0.6) * 0.9 + sun_color * (mix(1.0, 0.4, ds) * ph * 0.42 * sun_vis);
			col += vec3(0.50, 0.62, 1.0) * (moon_k * 0.22);
			col += sun_color * ((1.0 - thick) * pow(max(cs, 0.0), 3.0) * 0.5 * sun_vis);   // silver lining on the thin edge facing the sun
			float a = d * amax;
			acc = col * a;
			trans = 1.0 - a;
			first_t = pt;
		}
	} else {
	// where the ray is inside the slab
	float ta = 0.0;
	float tb = max_dist;
	if (abs(rd.y) < 1.0e-4) {
		if (ro.y < y0 || ro.y > y1) {
			discard;
		}
	} else {
		float t_a = (y0 - ro.y) / rd.y;
		float t_b = (y1 - ro.y) / rd.y;
		ta = max(min(t_a, t_b), 0.0);
		tb = max(t_a, t_b);
	}
	tb = min(tb, min(ta + 4500.0, max_dist));
	if (tb <= ta) {
		discard;
	}
	float len = tb - ta;

	float jit = ign(FRAGCOORD.xy);
	float n_steps = float(clamp(steps, 1, 16));
	for (int i = 0; i < 16; i++) {
		if (float(i) >= n_steps) {
			break;
		}
		float k0 = float(i) / n_steps;
		float k1 = float(i + 1) / n_steps;
		float s0 = len * k0 * k0;
		float s1 = len * k1 * k1;
		float dt = s1 - s0;
		float t = ta + s0 + dt * (0.45 + 0.10 * jit);   // a very small jitter: a wider one shows as grain
		vec3 p = ro + rd * t;
		float lod = clamp(log2(max(dt * 0.22 / 11.7, 1.0)) + t * 0.00018, 0.0, 6.0);   // detail falls with distance (near = sharp, far = cheap)
		float d = cloud_d(p, lod, 1.0);
		if (d > 0.004) {
			float h = clamp((p.y - y0) / max(y1 - y0, 1.0), 0.0, 1.0);
			float tl = mix(0.55, 1.0, h);
			if (lit > 0.5) {
				float ds = cloud_d(p + sun * 55.0, lod + 1.0, 0.0);
				tl = mix(0.55, 1.0, exp(-ds * 1.6));
			}
			vec3 amb = mix(cloud_dark, cloud_light, smoothstep(0.0, 0.9, h)) * (0.92 + 0.08 * h);
			vec3 col = amb * 1.0 + sun_color * (tl * ph * 0.42 * sun_vis);
			// realism, a few ALU only (no extra fetches): forward-scatter silver edge toward the sun, faint warm ground bounce under the cloud,
			// sky-blue fill in the shade and a slightly warmer sun-facing top
			float fwd = pow(max(cs, 0.0), 6.0);
			col += sun_color * (fwd * (1.0 - clamp(d * 1.6, 0.0, 1.0)) * 0.55 * sun_vis);
			col += vec3(0.30, 0.27, 0.20) * (0.07 * (1.0 - h) * (1.0 - night_k) * sun_vis);
			col = mix(col, col * vec3(0.93, 0.97, 1.06), (1.0 - tl) * 0.8);
			col += sun_color * (smoothstep(0.55, 1.0, h) * tl * 0.06 * sun_vis);
			col += vec3(0.50, 0.62, 1.0) * (moon_k * 0.22 * (0.5 + 0.5 * h));
			col *= mix(0.88, 1.0, 1.0 - exp(-d * 3.0));   // powder effect: thin edges are a little darker, so the cloud reads thicker and softer
			float a = 1.0 - exp(-d * ext * min(dt, 260.0));
			acc += col * (a * trans);
			trans *= 1.0 - a;
			if (first_t < 0.0) {
				first_t = t;
			}
			if (trans < 0.03) {
				break;
			}
		}
	}
	}
	float alpha = 1.0 - trans;
	if (alpha < 0.01 || first_t < 0.0) {
		discard;
	}
	vec3 col = acc / max(alpha, 1.0e-3);
	col = mix(col, ref_tone(col), sun_vis * (1.0 - overcast * 0.5) * (1.0 - dusk_k * 0.7));   // daytime look = the reference photo

	// storm = darker, sunset = the sun's side glows, lightning = a flash from inside, far = the horizon colour
	col *= mix(1.0, 0.55, storm);
	vec2 sh = sg_dir(vec3(sun.x, 0.0, sun.z), vec3(1.0, 0.0, 0.0)).xz;
	vec2 rh = sg_dir(vec3(rd.x, 0.0, rd.z), vec3(1.0, 0.0, 0.0)).xz;
	float az = max(dot(sh, rh), 0.0);
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, glow_color * (0.35 + 0.90 * lum), clamp(dusk_k * az * az * 0.5 * (1.0 - overcast * 0.6), 0.0, 0.8));
	col += vec3(0.80, 0.85, 1.0) * (flash * 0.6);
	float haze = smoothstep(haze_a, haze_b, first_t) * 0.6;
	col = mix(col, horizon_color, haze);
	alpha *= 1.0 - smoothstep(max_dist * 0.70, max_dist, first_t);

	// depth of the first cloud met (at least 35 m: the plane / helicopter you sit in stays in front of the cloud around it)
	// kept inside the far plane: a cloud written beyond it gets clipped and flickers
	float view_cos = max(-normalize(v_dir).z, 0.05);
	vec3 wp = ro + rd * min(max(first_t, 35.0), cam_far * 0.9 / view_cos);
	vec4 clip = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
	DEPTH = clip.z / clip.w;

	ALBEDO = sg_col(col, vec3(0.8), 8.0);
	ALPHA = clamp(sg_f(alpha, 0.0) * strength, 0.0, 1.0);
}
