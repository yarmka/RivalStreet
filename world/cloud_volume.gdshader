shader_type spatial;
#include "res://world/shader_guard.gdshaderinc"
render_mode unshaded, blend_mix, depth_draw_never, cull_front, fog_disabled;
// Real 3D cumulus clouds. Every cloud is one box of the MultiMesh built by world/CloudField.gd; the fragment shader walks through a
// sculpted 3D shape inside that box (tools/bake_clouds.py -> assets/clouds/cumulus.bin). Real volumes: you can fly around and into them.
// Why it is fast on phones:
//  - only the pixels of a cloud's (tight) box run the shader, the rest of the sky costs nothing,
//  - R of the 3D texture is a distance field, so the ray jumps over empty space instead of stepping through it,
//  - the cloud is nearly opaque after a few samples and the walk stops there,
//  - lighting is 1-2 extra reads toward the sun (no light ray-march).
// Every read is textureLod (no derivatives), safe on Mali.

global uniform vec3 sky_sun_dir;

uniform sampler3D shape_tex : filter_linear, repeat_disable;   // 2 x 2 atlas of clouds: R = distance, G = sky light
uniform sampler3D detail_tex : filter_linear, repeat_enable;   // billow noise: the small cauliflower bumps
uniform vec3 box_min[4];                                       // tight box of each shape (-0.5 .. 0.5)
uniform vec3 box_max[4];
uniform vec3 cloud_light : source_color = vec3(0.93, 0.94, 0.96);
uniform vec3 cloud_dark : source_color = vec3(0.61, 0.70, 0.83);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
uniform vec3 glow_color : source_color = vec3(1.0, 0.45, 0.18);
uniform vec3 horizon_color : source_color = vec3(0.65, 0.78, 0.92);
uniform float dusk_k = 0.0;
uniform float night_k = 0.0;
uniform float overcast = 0.0;
uniform float flash = 0.0;
uniform float moon_k = 0.0;
uniform float storm = 0.0;
uniform int quality = 2;          // 0 low (phones / weak GPUs), 1 medium, 2 high
uniform vec3 strike_pos;           // lightning: the clouds around it light up from inside
uniform float strike_k = 0.0;
uniform float far_fade = 9500.0;  // clouds are gone at this distance

varying vec3 v_pos;               // position inside the unit box
varying vec3 v_ray;               // world vector camera -> fragment
varying flat vec3 v_cam;          // camera in box space
varying flat vec3 v_size;         // box size in metres
varying flat vec3 v_sun;          // direction to the sun in the box's own axes (metres)
varying flat vec4 v_data;         // x = shape 0..3, y = opacity, z = random seed

void vertex() {
	int k = int(INSTANCE_CUSTOM.x + 0.5);
	vec3 p = mix(box_min[k], box_max[k], VERTEX + 0.5);   // shrink the unit cube onto the shape
	vec3 ax = MODEL_MATRIX[0].xyz;
	vec3 ay = MODEL_MATRIX[1].xyz;
	vec3 az = MODEL_MATRIX[2].xyz;
	v_size = vec3(length(ax), length(ay), length(az));
	mat3 rot = mat3(ax / v_size.x, ay / v_size.y, az / v_size.z);
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	v_cam = ((cam - MODEL_MATRIX[3].xyz) * rot) / v_size;      // vec * mat = transposed rotation
	v_sun = sky_sun_dir * rot;
	v_data = INSTANCE_CUSTOM;
	v_pos = p;
	vec4 wp = MODEL_MATRIX * vec4(p, 1.0);
	v_ray = wp.xyz - cam;
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * wp);
	POSITION.z = max(POSITION.z, POSITION.w * 1.0e-5);        // never clipped by a short view distance (reversed Z: 0 = far)
}

// --- core begin
const float SDF_RANGE = 12.0;                       // voxels, same as tools/bake_clouds.py
const vec3 GRID = vec3(80.0, 48.0, 80.0);           // voxels of one shape

// x = distance to the surface in voxels (< 0 inside), y = sky light
vec2 shape_at(vec3 p, vec3 tile) {
	vec3 q = clamp(p + 0.5, vec3(0.007), vec3(0.993));
	vec2 t = textureLod(shape_tex, (q + tile) * vec3(0.5, 1.0, 0.5), 0.0).rg;
	return vec2((t.r - 0.5) * 2.0 * SDF_RANGE, t.g);
}

// Walks from tn to tf (metres) along ro + rd * t (box space). Returns colour (not premultiplied) + alpha.
vec4 cloud_march(vec3 ro, vec3 rd, float tn, float tf, vec3 size, vec3 sun_m, float cs, float kind, float seed, float jitter, float sun_vis, out float first_t) {
	vec3 tile = vec3(mod(kind, 2.0), 0.0, floor(kind * 0.5));
	vec3 vs = size / GRID;
	float vox = min(vs.x, min(vs.y, vs.z));              // metres per voxel (the smallest: safe jumps)
	float stride = quality >= 2 ? 1.05 : (quality == 1 ? 1.4 : 1.8);
	int n = quality >= 2 ? 56 : (quality == 1 ? 40 : 26);
	vec3 sun_l = sun_m / size;                           // box units per metre toward the sun

	// colours of the lit side, the shaded side facing the open sky and the deep shade (blue-grey, like a real cumulus)
	vec3 lit = cloud_light * mix(vec3(1.0), sun_color, 0.65) * 1.22;
	vec3 deep = cloud_dark * vec3(0.27, 0.37, 0.55);
	vec3 airy = mix(cloud_dark, cloud_light, 0.40) * vec3(0.70, 0.78, 0.93);
	float sun_k = sun_vis * (1.0 - overcast * 0.75);
	float silver = pow(max(cs, 0.0), 8.0) * 0.7 * sun_k;

	vec3 acc = vec3(0.0);
	float trans = 1.0;
	first_t = -1.0;
	float t = tn + jitter * vox * stride * 0.6;
	for (int i = 0; i < 56; i++) {
		if (i >= n || t >= tf || trans < 0.04) {
			break;
		}
		vec3 p = ro + rd * t;
		vec2 s = shape_at(p, tile);
		float step_m = vox * stride * (1.0 + t * 0.00012);   // coarser far away
		if (s.x > 2.6) {                                  // empty: jump
			t += max((s.x - 2.0) * vox, step_m);
			continue;
		}
		vec3 dp = p * size / 370.0 + vec3(seed * 7.0, seed * 3.0, seed * 5.0);
		float calm = smoothstep(0.20, 0.60, overcast);
		float det = textureLod(detail_tex, dp, 0.0).r - 0.5;
		float core = smoothstep(0.3, 3.0, -s.x);      // soft, calm middle; the bumps stay on the outline
		if (quality >= 1) {
			det += (textureLod(detail_tex, dp * 3.3 + vec3(0.37), 0.0).r - 0.5) * 0.22;
			det *= mix(1.0, 0.25, core);
			det *= 1.0 - 0.35 * calm;
		}
		float dens = clamp((0.45 - (s.x + det * 3.8)) * 0.48, 0.0, 1.0);
		if (dens > 0.004) {
			// lighting: is the surface turned to the sun (near read) and how much cloud stands in front of the sun (far read)
			float near_d = shape_at(p + sun_l * (vox * 3.0), tile).x;
			float face = clamp(0.5 + (near_d - s.x) * mix(0.22, 0.12, core) - det * 0.18, 0.0, 1.0);
			float open_k = clamp(near_d * 0.20 + 0.75, 0.0, 1.0);
			if (quality >= 1) {
				open_k = clamp(shape_at(p + sun_l * (vox * 11.0), tile).x * 0.11 + 0.80, 0.0, 1.0);
			}
			float direct = open_k * (0.20 + 0.80 * face);
			float sky_l = s.y;
			if (calm > 0.0) {
				float wide = textureLod(detail_tex, p * size / 3600.0 + vec3(seed), 0.0).r;
				direct = mix(direct, 0.20 + 0.45 * wide, calm * 0.85);
				sky_l = mix(sky_l, wide, calm * 0.85);
			}
			vec3 col = mix(deep, airy, clamp(sky_l - det * 0.15, 0.0, 1.0));
			col = mix(col, lit, clamp(direct * direct * 0.55 + direct * 0.55, 0.0, 1.0) * sun_k);
			col += sun_color * (silver * (1.0 - dens) * open_k);
			float a = 1.0 - exp(-dens * dens * 1.5 * step_m / vox);
			acc += col * (a * trans);
			trans *= 1.0 - a;
			if (first_t < 0.0) {
				first_t = t;
			}
		}
		t += step_m;
	}
	float alpha = 1.0 - trans;
	if (alpha <= 0.0) {
		return vec4(0.0);
	}
	return vec4(acc / alpha, clamp(alpha * 1.04, 0.0, 1.0));
}

// weather, time of day and distance: same for every sample, so done once per pixel
vec3 cloud_post(vec3 col, vec3 rd_w, vec3 sun_w, float dist) {
	col *= mix(1.0, 0.28, night_k) * mix(1.0, 0.55, storm) * mix(1.0, 0.85, overcast);
	col += vec3(0.20, 0.27, 0.48) * (moon_k * 0.05);
	vec2 sh = sg_dir(vec3(sun_w.x, 0.0, sun_w.z), vec3(1.0, 0.0, 0.0)).xz;
	vec2 rh = sg_dir(vec3(rd_w.x, 0.0, rd_w.z), vec3(1.0, 0.0, 0.0)).xz;
	float az = max(dot(sh, rh), 0.0);
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, glow_color * (0.30 + 0.90 * lum), clamp(dusk_k * (0.20 + 0.45 * az * az) * (1.0 - overcast * 0.6), 0.0, 0.8));
	col += vec3(0.80, 0.85, 1.0) * (flash * 0.05);
	return mix(col, horizon_color, smoothstep(2200.0, far_fade, dist) * 0.70);   // aerial perspective
}
// --- core end

// interleaved gradient noise: a cheap per-pixel offset that hides the steps
float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	int k = int(v_data.x + 0.5);
	vec3 dm = sg_dir((v_pos - v_cam) * v_size, vec3(0.0, 1.0, 0.0));   // ray in metres (box axes)
	vec3 rd = dm / v_size;
	vec3 inv = 1.0 / vec3(abs(rd.x) < 1.0e-7 ? 1.0e-7 : rd.x, abs(rd.y) < 1.0e-7 ? 1.0e-7 : rd.y, abs(rd.z) < 1.0e-7 ? 1.0e-7 : rd.z);
	vec3 a = (box_min[k] - v_cam) * inv;
	vec3 b = (box_max[k] - v_cam) * inv;
	vec3 lo = min(a, b);
	vec3 hi = max(a, b);
	float tn = max(max(lo.x, lo.y), max(lo.z, 0.0));
	float tf = min(hi.x, min(hi.y, hi.z));
	if (tf <= tn) {
		discard;
	}
	vec3 sun_w = sg_dir(sky_sun_dir, vec3(0.0, 1.0, 0.0));
	vec3 rd_w = sg_dir(v_ray, vec3(0.0, 1.0, 0.0));
	float sun_vis = smoothstep(-0.05, 0.12, sun_w.y) * (1.0 - night_k);
	float first_t;
	vec4 c = cloud_march(v_cam, rd, tn, tf, v_size, v_sun, dot(rd_w, sun_w), float(k), v_data.z, ign(FRAGCOORD.xy), sun_vis, first_t);
	float alpha = c.a * v_data.y * (1.0 - smoothstep(far_fade * 0.78, far_fade, first_t));
	if (alpha < 0.01 || first_t < 0.0) {
		discard;
	}
	// depth of the first cloud met (at least 35 m: the aircraft you sit in stays in front), so terrain / towers in front cover it
	vec3 wp = INV_VIEW_MATRIX[3].xyz + rd_w * max(first_t, 35.0);
	vec4 clip = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
	DEPTH = max(clip.z / clip.w, 1.0e-5);
	vec3 col = cloud_post(c.rgb, rd_w, sun_w, first_t);
	if (strike_k > 0.01) {
		vec3 off = wp - strike_pos;
		col += vec3(0.65, 0.72, 1.0) * (strike_k * 2.2 * exp(-dot(off, off) / 1.4e6) * (0.4 + c.r));
	}
	ALBEDO = sg_col(col, vec3(0.8), 8.0);
	ALPHA = clamp(sg_f(alpha, 0.0), 0.0, 1.0);
}
