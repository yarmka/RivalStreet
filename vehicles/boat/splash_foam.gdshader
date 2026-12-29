shader_type spatial;
// Real foam: lumps of bubbles with their own geometry, floating on the same ocean as the sea, drifting apart,
// flattening and opening into holes. INSTANCE_CUSTOM = rest x, rest z, birth, size. COLOR = drift x, drift z, life, seed.
render_mode blend_mix, cull_disabled, depth_draw_never, world_vertex_coords, shadows_disabled, specular_schlick_ggx;

#include "res://world/ocean.gdshaderinc"

uniform float wave_time = 0.0;
uniform float wave_amp = 0.25;
uniform float sea_y = 0.0;
uniform float clock = 0.0;

varying float fade;
varying float old;
varying vec2 tuv;

void vertex() {
	float age = clock - INSTANCE_CUSTOM.z;
	float life = COLOR.b;
	fade = 0.0;
	old = 1.0;
	tuv = vec2(0.0);
	if (life <= 0.0 || age < 0.0 || age > life) {
		VERTEX = vec3(0.0, -10000.0, 0.0);
	} else {
		float t = age / life;
		old = t;
		float seed = COLOR.a;
		vec2 centre = INSTANCE_CUSTOM.xy + COLOR.rg * 3.0 * (1.0 - exp(-age / 3.0));   // spreads, then stops
		float an = seed * 6.2831 + age * (seed - 0.5) * 0.35;
		mat2 rot = mat2(vec2(cos(an), sin(an)), vec2(-sin(an), cos(an)));
		float s = INSTANCE_CUSTOM.w * (0.75 + 1.1 * sqrt(t));
		vec2 offs = rot * (VERTEX.xz * s);
		vec2 rest = centre + offs;
		float fm;
		float dist = length(vec3(centre.x, sea_y, centre.y) - CAMERA_POSITION_WORLD);
		vec3 d = ocean_displace(rest, wave_time, wave_amp, max(0.6, dist * 0.075), fm);
		float h = wake_eval(rest).x;
		float high = VERTEX.y * s * (1.0 - smoothstep(0.0, 0.6, t));       // the lump collapses
		VERTEX = vec3(rest.x + d.x, sea_y + d.y + h + 0.1 + dist * 0.0008 + high, rest.y + d.z);
		vec3 to_cam = CAMERA_POSITION_WORLD - VERTEX;
		float cam_d = max(length(to_cam), 0.001);
		VERTEX += to_cam / cam_d * min(0.3 + cam_d * 0.014, cam_d * 0.3) * smoothstep(0.1, 0.5, age);
		tuv = UV * s * 0.5 + vec2(seed * 7.31, seed * 3.17);
		fade = smoothstep(0.0, 0.12, age) * (1.0 - smoothstep(0.65, 1.0, t));
	}
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec3 tx = texture(bubble_tex, tuv).rgb;
	float fine = texture(bubble_tex, tuv * 2.7 + 0.31).r;
	float edge = 1.0 - smoothstep(0.35, 1.0, length(UV * 2.0 - 1.0) + (tx.g - 0.5) * 0.9);
	float lace = clamp(tx.r * 0.7 + fine * 0.6, 0.0, 1.0);
	float holes = smoothstep(old * 0.85 - 0.15, old * 0.85 + 0.2, lace);      // opens into holes as it dies
	ALBEDO = mix(vec3(0.74, 0.85, 0.90), vec3(0.97, 0.98, 0.99), lace);
	EMISSION = ALBEDO * 0.08;
	ROUGHNESS = 0.75;
	ALPHA = clamp(edge * mix(1.0, holes, smoothstep(0.0, 0.35, old)) * (0.65 + 0.45 * lace) * fade, 0.0, 1.0);
}
