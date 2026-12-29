shader_type spatial;
// The sea of the island map (section 2). Built from world/sea_water.gdshader, same look and same waves (world/SeaWaves.gd),
// but the water depth under every pixel is read from the screen depth texture (the ground of this map is a big noise terrain,
// not the known profile of the city slab). That gives the clear green shallows, the darker deep sea, the foam line on every
// beach and river bank, and the colour of the water in the rivers (they are trenches below sea level, filled by this same sea).
//
// Two meshes use it: the wave mesh that follows the camera (world/SeaController.gd, use_displacement = true) and one huge flat plane
// for the far field (use_displacement = false, cut_dist = size of the wave mesh, so the two never overlap).

render_mode blend_mix, cull_disabled, diffuse_lambert, specular_schlick_ggx;

global uniform vec3 sky_sun_dir;       // direction TO the sun (world), set by world/DayNightCycle.gd

// section 2: bodies in the water (player, cars, NPCs, falling objects) from world/WaterEffects.gd
#include "res://world/water_fx.gdshaderinc"
#include "res://world/shader_guard.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform float sea_y = 0.0;
uniform float cut_dist = 0.0;
uniform vec3 shallow_color : source_color = vec3(0.06, 0.50, 0.58);
uniform vec3 deep_color : source_color = vec3(0.004, 0.078, 0.165);
uniform vec3 scatter_color : source_color = vec3(0.01, 0.40, 0.55);
uniform vec3 foam_color : source_color = vec3(0.90, 0.93, 0.94);
uniform vec3 bubble_color : source_color = vec3(0.07, 0.40, 0.43);   // water full of air behind the propeller
uniform sampler2D plane_refl : filter_linear, repeat_disable, hint_default_black;   // the mirrored picture (world/SeaReflection.gd), linear light
uniform float plane_k = 0.0;           // 1 = the mirror camera is running
uniform vec3 horizon_color : source_color = vec3(0.5, 0.66, 0.88);
uniform float fade_start = 700.0;
uniform float fade_end = 2000.0;
uniform bool use_displacement = false;
uniform float wave_time = 0.0;
uniform float wave_amp = 0.2;
uniform float weather_gray = 0.0;
uniform float foam_boost = 0.0;
uniform int quality = 2;

#include "res://world/ocean.gdshaderinc"

varying vec3 w_pos;
varying vec2 rest;
varying float v_h;
varying float v_crest;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rest = wp.xz;
	v_h = 0.0;
	v_crest = 0.0;
	vec3 d = vec3(0.0);
	if (use_displacement) {
		float dist = length(wp - CAMERA_POSITION_WORLD);
		float cell = max(0.6, dist * 0.075);
		float fm;
		d = ocean_displace(wp.xz, wave_time, wave_amp, cell, fm) * (1.0 - smoothstep(700.0, 1600.0, dist));
		v_crest = quality > 0 ? fm : 0.0;
		v_h = d.y;
		d.y += wake_height(wp.xz + d.xz);
		if (fx_count + rg_count > 0 && dist < 260.0) {
			d.y += wfx_eval(wp.xz + d.xz, fx_time, false, cell).x;
		}
	}
	VERTEX.x += d.x;
	VERTEX.z += d.z;
	VERTEX.y = sea_y + d.y - MODEL_MATRIX[3].y;
	w_pos = vec3(wp.x + d.x, sea_y + d.y, wp.z + d.z);
}

void fragment() {
	float dist = length(w_pos - CAMERA_POSITION_WORLD);
	if (dist < cut_dist) {
		discard;
	}
	bool below = !FRONT_FACING;
	float scene_depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_depth, 1.0);
	float thick = max(-sv.z / sv.w + VERTEX.z, 0.0);
	vec3 v = sg_dir(CAMERA_POSITION_WORLD - w_pos, vec3(0.0, 1.0, 0.0));
	float de = thick * abs(v.y) / max(abs(sg_dir(VERTEX, vec3(0.0, 0.0, -1.0)).z), 0.08);
	if (scene_depth <= 0.0001 || cut_dist > 0.0) {
		de = 400.0;
		thick = 400.0;
	}
	if (below) {
		de = max(de, 1.0);
	}

	// ---- surface shape: ocean + the boat's waves + wind ripples + bodies in the water
	vec2 sl = ocean_slope_at(rest, wave_time, wave_amp, dist, quality);
	sl += wake_eval(w_pos.xz).yz;
	// fine wind ripples: the ocean data again at 6 m and 2.3 m, filtered to the pixel size, so they never turn into grain
	float px = max(length(fwidth(rest)), 0.001);
	mat2 r1 = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	mat2 r2 = mat2(vec2(0.28, -0.96), vec2(0.96, 0.28));
	vec2 rip = (o_fetch(ocean_slope, r1 * rest / 4.3, wave_time / 4.3, max(log2(px * 128.0 / 4.3), 0.0)).rg * 2.0 - 1.0) * r1;
	rip += (o_fetch(ocean_slope, r2 * rest / 1.9, wave_time / 2.3, max(log2(px * 128.0 / 1.9), 0.0)).rg * 2.0 - 1.0) * r2 * 0.6;
	rip *= 1.0 - smoothstep(150.0, 450.0, dist);
	// wind gusts: patches of rougher and calmer water travelling over the sea
	float gust = 0.45 + 1.1 * o_noise(rest * 0.021 + vec2(wave_time * 0.025, -wave_time * 0.018));
	rip *= gust;
	sl += rip * (0.45 + 0.35 * smoothstep(0.1, 0.4, wave_amp));
	vec3 wfx = vec3(0.0);
	if (!below && dist < 160.0 && fx_count + rg_count > 0) {
		wfx = wfx_surface(w_pos.xz, fx_time);
		sl += wfx.xy;
	}

	// ---- foam: whitecaps (live), what the boat and bodies leave, and the surf on every shore
	float crest = v_crest * (0.55 + 0.45 * foam_boost) * (1.0 - smoothstep(130.0, 260.0, dist));
	vec2 wake = wake_foam(w_pos.xz);
	float surge = 0.5 + 0.5 * sin(wave_time * 1.4 + (rest.x + rest.y) * 0.35);
	float surge2 = 0.5 + 0.5 * sin(wave_time * 1.4 - 2.1 + (rest.x - rest.y) * 0.23);
	float shore = (1.0 - smoothstep(0.05, 0.45 + 0.7 * surge * surge, de)) * smoothstep(0.0, 0.05, de);
	float shore2 = (1.0 - smoothstep(0.1, 0.35, abs(de - 0.5 - 0.9 * surge2))) * 0.5;   // the line of the wave before
	float density = clamp(max(max(crest, dyn_density(w_pos.xz)), max(max(shore * 0.95, shore2), wfx.z * 0.7)), 0.0, 1.0);
	float foam = 0.0;
	vec2 bump = vec2(0.0);
	if (density > 0.015 && !below) {
		foam = foam_shape(rest, wave_time, density, dist, bump);
	}

	vec2 sn = mix(sl, sl * 0.35 + bump, foam);
	vec3 n_world = sg_dir(vec3(-sn.x, 1.0, -sn.y), vec3(0.0, 1.0, 0.0));
	vec3 nrm = sg_dir((VIEW_MATRIX * vec4(n_world, 0.0)).xyz, vec3(0.0, 0.0, 1.0));
	NORMAL = below ? -nrm : nrm;
	float ndv = clamp(dot(n_world, v), 0.0, 1.0);
	// Fresnel of water (F0 = 2 %); a rough sea never becomes a perfect mirror at the horizon
	float rough_mix = smoothstep(40.0, 600.0, dist);
	float fres = below ? 0.0 : 0.02 + (0.98 - 0.30 * rough_mix) * pow(1.0 - clamp(ndv, 0.03, 1.0), 5.0);
	vec3 sd = sg_dir(sky_sun_dir, vec3(0.0, 1.0, 0.0));
	float sun = smoothstep(-0.05, 0.25, sd.y) * (1.0 - weather_gray * 0.75);

	// ---- the water itself: red dies first, then green (Beer-Lambert), so shallows are turquoise and the deep is navy
	vec3 dp = mix(deep_color, vec3(0.040, 0.070, 0.085), weather_gray * 0.8);
	vec3 through = exp(-de * vec3(0.55, 0.20, 0.16));
	vec3 col = mix(dp, shallow_color, through.g) + vec3(0.02, 0.06, 0.03) * through.r;
	float high = clamp(v_h / max(wave_amp * 2.5, 0.1) * 0.5 + 0.45, 0.0, 1.0);
	float toward = pow(clamp(dot(-v.xz, sd.xz) * 0.5 + 0.5, 0.0, 1.0), 2.0);
	// light passing through the thin tops of the waves
	vec3 sss = scatter_color * high * high * (0.20 + 0.80 * toward) * (1.0 - ndv * 0.5) * sun;
	// air bubbles churned in by the propeller: pale turquoise under the surface
	float air = clamp(wake.y * (0.75 + 0.5 * o_noise(rest * 1.9 + vec2(wave_time * 0.3, 0.0))), 0.0, 1.0);
	col = mix(col, bubble_color, air * 0.85);
	col = mix(col, vec3(0.16, 0.42, 0.43), clamp(density * 0.45, 0.0, 0.4) * (1.0 - foam));

	float alpha = clamp(de / 0.2, 0.0, 1.0) * mix(0.16, scene_depth <= 0.0001 ? 1.0 : 0.93, 1.0 - exp(-thick * 0.42));
	alpha = clamp(max(alpha, max(air * 0.85, foam * 0.96)), 0.0, 1.0);
	float far_f = smoothstep(fade_start, fade_end, dist);

	// ---- reflection
	vec3 r = reflect(-v, n_world);
	vec3 refl = vec3(0.0);
	float refl_k = fres * (1.0 - foam) * smoothstep(0.02, 0.25, de);
	if (plane_k > 0.5 && !below) {
		// the mirrored camera drew the world upside down: flip, then bend by the waves (stretched downwards like on real water)
		vec3 bend = (VIEW_MATRIX * vec4(n_world.x, 0.0, n_world.z, 0.0)).xyz;
		vec2 ruv = vec2(SCREEN_UV.x, 1.0 - SCREEN_UV.y) + bend.xy * vec2(0.14, 0.30) / (1.0 + dist * 0.035);
		float streak = 0.004 + 0.012 * clamp(length(rip), 0.0, 1.0);
		refl = textureLod(plane_refl, clamp(ruv, vec2(0.002), vec2(0.998)), 0.0).rgb * 0.46;
		refl += textureLod(plane_refl, clamp(ruv + vec2(0.0, streak), vec2(0.002), vec2(0.998)), 0.0).rgb * 0.27;
		refl += textureLod(plane_refl, clamp(ruv - vec2(0.0, streak), vec2(0.002), vec2(0.998)), 0.0).rgb * 0.27;
	} else {
		float up = sqrt(clamp(r.y, 0.0, 1.0));
		vec3 sky = mix(horizon_color * 1.05, horizon_color * vec3(0.40, 0.60, 1.05), up);
		col = mix(col, sky, clamp(fres * 0.55, 0.0, 0.7) * (1.0 - foam));
		refl_k = 0.0;
		vec4 br = boat_reflection(w_pos, sg_dir(reflect(-v, sg_dir(mix(vec3(0.0, 1.0, 0.0), n_world, 0.9), vec3(0.0, 1.0, 0.0))), vec3(0.0, 1.0, 0.0)));
		float br_k = br.a * clamp(0.30 + fres * 2.0, 0.0, 0.80) * (1.0 - foam) * (below ? 0.0 : 1.0);
		if (br_k > 0.0) {
			refl = br.rgb * 0.34;
			refl_k = br_k;
		}
	}
	alpha = clamp(max(alpha, refl_k + fres * 0.5 * smoothstep(0.0, 0.8, de)), 0.0, 1.0);
	if (below) {
		alpha *= 0.6;
	}

	// ---- sun glitter: GGX highlight on the rippled surface, broader far away
	float gl = 0.0;
	if (!below && sun > 0.0) {
		vec3 hv = sg_dir(v + sd, vec3(0.0, 1.0, 0.0));
		vec2 gs = sl + rip * 0.8;
		vec3 ng = sg_dir(vec3(-gs.x, 1.0, -gs.y), vec3(0.0, 1.0, 0.0));
		float a = mix(0.085, 0.24, rough_mix) + 0.08 * weather_gray;
		float nh = max(dot(ng, hv), 0.0);
		float den = nh * nh * (a * a - 1.0) + 1.0;
		float d_ggx = a * a / (3.14159 * den * den);
		float f_sun = 0.02 + 0.98 * pow(1.0 - max(dot(v, hv), 0.0), 5.0);
		gl = min(d_ggx * f_sun / (4.0 * max(ndv, 0.12)), 5.0) * sun * (1.0 - foam) * (1.0 - far_f) * smoothstep(0.02, 0.3, de);
	}
	vec3 sun_col = mix(vec3(1.0, 0.52, 0.22), vec3(1.0, 0.95, 0.86), smoothstep(0.02, 0.32, sd.y));
	alpha = clamp(max(alpha, gl * 0.4), 0.0, 1.0);

	vec3 foam_c = mix(vec3(0.60, 0.71, 0.75), foam_color, smoothstep(0.1, 0.95, foam));
	ALBEDO = sg_col(mix(col * (1.0 - refl_k), foam_c, foam) * (1.0 - far_f * 0.75), vec3(0.0), 4.0);
	// the material is alpha blended: reflection and glitter are divided by alpha so thin water still mirrors at full strength
	float ia = 1.0 / max(alpha, 0.08);
	EMISSION = sg_col(sss * 0.22 * (1.0 - foam) * (1.0 - far_f) + horizon_color * far_f * 0.55 + refl * refl_k * (1.0 - far_f) * ia + sun_col * gl * ia * 0.9, horizon_color, 16.0);
	ROUGHNESS = mix(mix(0.07 + 0.08 * weather_gray, 0.28, smoothstep(60.0, 800.0, dist)), 0.92, foam);
	// with the live mirror the engine's own sky reflection would be counted twice
	SPECULAR = (plane_k > 0.5 && !below) ? 0.0 : 0.35 * (1.0 - foam);
	METALLIC = 0.0;
	ALPHA = clamp(sg_f(alpha, 1.0), 0.0, 1.0);
}
