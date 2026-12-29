shader_type spatial;
// The breaking bow wave: a sheet of water torn off each side of the hull, thrown up and out, curling over and
// falling back as foam. VERTEX.x = metres behind the bow, VERTEX.y = 0 at the hull .. 1 at the lip, VERTEX.z = side.
render_mode blend_mix, cull_disabled, depth_draw_never, world_vertex_coords, shadows_disabled, specular_schlick_ggx;

#include "res://world/ocean.gdshaderinc"

uniform float wave_time = 0.0;
uniform float wave_amp = 0.25;
uniform float sea_y = 0.0;
uniform vec2 bow = vec2(0.0);
uniform vec2 stern = vec2(0.0, 7.7);
uniform float rush = 0.0;            // 0 = slow, 1 = full speed

varying float t_up;
varying float bwm;
varying vec2 tuv;

// offset (outwards, up) of the sheet; u = 0 at its root, 1 at the lip
vec2 shape(float u, float bw, float side) {
	float env = smoothstep(-0.3, 1.6, bw) * (1.0 - smoothstep(5.0, 14.0, bw));
	float boil = sin(bw * 2.3 - wave_time * 9.0 + side * 1.7) * 0.6 + sin(bw * 5.1 - wave_time * 14.0 + u * 3.0) * 0.4;
	float high = 1.55 * rush * env * (1.0 + 0.22 * boil);
	float reach = (0.5 + 2.3 * rush) * (0.35 + 0.65 * smoothstep(0.0, 5.0, bw)) * (1.0 + 0.12 * boil);
	// a parabola that rises fast and whose lip curls over and drops
	float out_d = reach * (u + 0.18 * sin(u * 3.14159));
	float up = high * 4.0 * u * (1.0 - u * 0.86);
	up -= high * 1.1 * smoothstep(0.72, 1.0, u);
	return vec2(out_d, max(up, -0.1));
}

void vertex() {
	float bw = VERTEX.x;
	float u = VERTEX.y;
	float side = VERTEX.z;
	vec2 fwd = normalize(bow - stern + vec2(1e-4, 0.0));
	vec2 right = vec2(-fwd.y, fwd.x);
	vec2 centre = bw < 7.7 ? mix(bow, stern, bw / 7.7) : stern - fwd * (bw - 7.7);
	float root = mix(0.2, 1.4, smoothstep(0.0, 3.2, bw));
	root = mix(root, max(wake_c(bw) - 0.7, root), smoothstep(6.5, 10.0, bw));
	vec2 o = shape(u, bw, side);
	vec2 rest = centre + right * side * (root + o.x) - fwd * u * u * 1.2 * rush;    // the lip is left behind
	float fm;
	float dist = length(vec3(centre.x, sea_y, centre.y) - CAMERA_POSITION_WORLD);
	vec3 d = ocean_displace(rest, wave_time, wave_amp, max(0.6, dist * 0.075), fm);
	float h = wake_eval(rest).x;
	VERTEX = vec3(rest.x + d.x, sea_y + d.y + h + o.y + 0.08, rest.y + d.z);
	vec2 o2 = shape(min(u + 0.05, 1.0), bw, side) - shape(max(u - 0.05, 0.0), bw, side);
	vec2 n2 = normalize(vec2(-o2.y, o2.x) + vec2(0.0, 1e-4));
	NORMAL = normalize(vec3(right.x * side * n2.x, n2.y, right.y * side * n2.x));
	t_up = u;
	bwm = bw;
	tuv = vec2(bw / 3.2 - wave_time * 1.1 + side * 0.37, u * 1.1 - wave_time * 0.9);
}

void fragment() {
	vec3 a = texture(bubble_tex, tuv).rgb;
	vec3 b = texture(bubble_tex, tuv.yx * 2.3 + vec2(0.17, -wave_time * 0.8)).rgb;
	float lace = clamp(a.r * 0.6 + b.r * 0.5, 0.0, 1.0);
	float grain = a.g * 0.5 + b.b * 0.5;
	// glassy water at the root, white and torn at the lip
	float white = clamp(smoothstep(0.18, 0.72, t_up + (grain - 0.5) * 0.7) + lace * 0.45, 0.0, 1.0);
	float torn = smoothstep(t_up * 1.05 - 0.55, t_up * 1.05 - 0.2, grain);
	float ends = smoothstep(-0.2, 0.8, bwm) * (1.0 - smoothstep(8.0, 14.0, bwm));
	ALBEDO = mix(vec3(0.06, 0.36, 0.45), vec3(0.95, 0.98, 1.0), white);
	EMISSION = ALBEDO * (0.05 + 0.05 * white);
	ROUGHNESS = mix(0.08, 0.7, white);
	ALPHA = clamp(mix(0.62, 0.97, white) * torn * ends * smoothstep(0.05, 0.3, rush) * (1.0 - smoothstep(0.93, 1.0, t_up)), 0.0, 1.0);
}
