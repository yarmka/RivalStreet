shader_type spatial;
// The churned water behind the boat: turquoise aerated water, a boiling white centre, two foaming edge waves and stringy
// filaments that open into holes as it ages. It is displaced by the same ocean as the sea, so it lies exactly on the waves.
render_mode blend_mix, cull_disabled, depth_draw_never, diffuse_burley, specular_schlick_ggx, shadows_disabled;

#include "res://world/ocean.gdshaderinc"

const float LIFE_END = 24.0;

uniform float wave_time = 0.0;
uniform float wave_amp = 0.25;
uniform float sea_y = 0.0;
uniform float clock = 0.0;
uniform vec4 head = vec4(0.0);      // stern now: rest x, z, metres along, strength
uniform vec2 head_r = vec2(1.0, 0.0);
uniform vec2 bow = vec2(0.0);       // bow now, rest x, z

varying float age;
varying float power;
varying vec2 rest;
varying vec2 flow;       // metres across, metres along the track
varying float bw;        // metres behind the bow
varying vec2 v_wk;

void vertex() {
	vec2 centre = VERTEX.xz;
	vec2 side = NORMAL.xz;
	float along = UV.y;
	float hull = 0.0;
	age = max(clock - UV2.x, 0.0);
	power = UV2.y;
	bw = head.z - along + 7.7;
	if (NORMAL.y > 0.5) {      // rows alongside the hull follow the boat every frame; UV2.y: 1 = stern, 0 = bow
		float f = UV2.y;
		hull = 1.0;
		centre = mix(bow, head.xy, f);
		side = head_r;
		bw = f * 7.7;
		along = head.z + (1.0 - f) * 7.7;
		age = 0.0;
		power = head.w;
	}
	float u = UV.x * (wake_c(bw) + wake_w(bw) * 1.9 + 0.8);
	rest = centre + side * u;
	flow = vec2(u, along);
	float fm;
	float dist = length(vec3(rest.x, sea_y, rest.y) - CAMERA_POSITION_WORLD);
	vec3 d = ocean_displace(rest, wave_time, wave_amp, max(0.6, dist * 0.075), fm);
	vec3 wk = wake_eval(rest);
	v_wk = wk.yz;
	float churn = sin(along * 1.9 + u * 2.3 - wave_time * 5.0) * sin(along * 0.83 - u * 3.1 + wave_time * 3.1);
	float lift = (churn * 0.09 + 0.08) * exp(-max(bw - 7.7, 0.0) / 12.0) * power * smoothstep(0.0, 3.0, bw);
	lift *= mix(1.0, smoothstep(1.3, 2.4, abs(u)), hull);
	VERTEX = vec3(rest.x + d.x, sea_y + d.y + wk.x + 0.07 + dist * 0.0008 + lift, rest.y + d.z);
	// depth bias along the view ray (same place on screen); none where the hull has to hide it
	vec3 to_cam = CAMERA_POSITION_WORLD - VERTEX;
	float cam_d = length(to_cam);
	float outboard = smoothstep(1.25, 1.65, abs(u));
	float bias = mix(max(smoothstep(0.05, 0.35, age), outboard), outboard, hull);
	VERTEX += to_cam / max(cam_d, 0.001) * min(0.25 + cam_d * 0.014, cam_d * 0.3) * bias;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

float fil(vec2 uv) { return texture(bubble_tex, uv).b; }

void fragment() {
	vec2 f = flow;
	float dist = length(VERTEX);
	vec2 warp = vec2(texture(bubble_tex, f / vec2(11.0, 17.0)).g - 0.5, texture(bubble_tex, f.yx / vec2(19.0, 9.0) + 0.43).g - 0.5);
	float wob = warp.x * 1.3 + (fil(f / vec2(4.3, 7.1)) - 0.5) * 1.1;
	float au = abs(f.x) + wob * smoothstep(3.0, 11.0, bw);
	float c = wake_c(bw);
	float w = wake_w(bw);
	float back = max(bw - 7.7, 0.0);       // metres behind the stern

	// 1. the two side bands: thick at the bow, hugging the hull, then spreading into a V and breaking into lace
	float side = exp(-sq(sq((au - c) / w))) * (0.72 + 0.42 * smoothstep(-w, w, au - c));
	float side_d = side * smoothstep(-0.2, 1.2, bw) * (0.95 * exp(-bw / 17.0) + 0.66 * exp(-bw / 150.0));
	float line = exp(-sq((au - (c + w * 0.62)) / 0.38)) * smoothstep(3.0, 9.0, bw) * exp(-max(bw - 9.0, 0.0) / 17.0);
	// 2. the propeller lane: a bright jet leaving the transom, then a narrow turquoise track
	float cw = 0.34 + 0.95 * smoothstep(7.7, 19.0, bw) + 0.022 * back;      // keeps spreading behind
	float ac = abs(f.x + warp.y * 0.7);
	float centre = exp(-sq(sq(ac / cw))) * smoothstep(7.4, 8.4, bw);
	float jet = exp(-sq(ac / (0.34 + back * 0.025))) * smoothstep(7.4, 8.0, bw) * exp(-back / 8.0);

	float die_c = exp(-age / 28.0) * (1.0 - smoothstep(LIFE_END - 8.0, LIFE_END - 1.0, age));
	float die = exp(-age / 28.0) * (1.0 - smoothstep(LIFE_END - 8.0, LIFE_END - 1.0, age)) * (1.0 - smoothstep(95.0, 170.0, bw));
	float white = max(max(side_d, line * 0.95), max(centre * 0.46 * exp(-back / 180.0), jet * 1.15)) * power * die;

	// thin bright crests that leave the transom and run out to the side bands
	float av = abs(f.x) + warp.x * 0.35;
	float vline = exp(-sq((av - back * 0.45) / (0.20 + back * 0.016))) * smoothstep(7.8, 9.0, bw) * (1.0 - smoothstep(18.0, 27.0, bw));
	white = max(white, vline * 0.9 * power * die);

	// the near-white heart of the wake: solid at the transom, then torn apart while it widens
	float heart = exp(-sq(ac / (cw * 0.7))) * smoothstep(7.4, 8.4, bw) * exp(-back / 55.0) * power * die_c;

	// soft froth: a continuous body near the hull that thins into translucent lace further back (no hard thresholds = no grain)
	vec2 q = f + warp * 0.25;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	float t1 = wave_time * 0.006;
	vec3 big = texture(bubble_tex, q / vec2(9.0, 13.0) + vec2(t1, 0.0)).rgb;
	vec3 med = texture(bubble_tex, rot * q / 5.7 - vec2(t1 * 1.7, 0.0)).rgb;
	vec3 sml = texture(bubble_tex, q.yx / 2.9 + vec2(0.31, t1 * 2.3)).rgb;
	float cloud = big.g * 0.55 + med.g * 0.30 + sml.b * 0.15;
	float walls = clamp(max(big.r * 0.85, med.r) * 0.8 + sml.r * 0.35, 0.0, 1.0);
	float dense = exp(-back / 11.0);
	float cover = smoothstep(0.04, 0.95, white * 1.2 + (cloud - 0.5) * 0.85 * smoothstep(0.0, 0.25, white));
	float body = smoothstep(0.30, 0.78, cloud + white * 0.35) * 0.75 + 0.25;
	float net = clamp(walls * (0.85 + cloud * 0.9) + smoothstep(0.55, 0.85, cloud) * 0.25 + 0.08, 0.0, 1.0);
	float foam = cover * mix(net, max(body, net), dense);
	foam = clamp(foam + smoothstep(0.75, 1.15, white) * 0.35, 0.0, 1.0);
	heart *= mix(1.0, smoothstep(0.34, 0.66, cloud + walls * 0.3), smoothstep(5.0, 40.0, back));
	foam = max(foam, heart);
	float mid = cloud;
	float fine = sml.b;
	float net1 = walls;

	float aer = max(centre * 1.35 * exp(-back / 140.0), side * 0.34 * exp(-bw / 22.0) * smoothstep(0.5, 3.0, bw));
	aer = clamp(aer * (0.55 + mid * 0.9), 0.0, 1.0) * min(power * 1.3, 1.0) * die;

	vec3 water = mix(vec3(0.012, 0.13, 0.27), vec3(0.13, 0.55, 0.66), aer * clamp(0.25 + net1 * 0.9, 0.0, 1.0));
	vec3 col = mix(water, mix(vec3(0.70, 0.82, 0.90), vec3(0.97, 0.98, 1.0), smoothstep(0.15, 0.8, fine)), foam);

	col = mix(col, vec3(0.97, 0.985, 0.99), clamp(heart * 1.15, 0.0, 1.0));

	vec3 sf = ocean_slope_foam(rest, wave_time, wave_amp, dist, 1);
	float e = 0.03;
	vec2 bu = q / vec2(7.0, 8.0);
	float h0 = fil(bu);
	vec2 bump = vec2(fil(bu + vec2(e, 0.0)) - h0, fil(bu + vec2(0.0, e)) - h0) * (1.0 - smoothstep(25.0, 110.0, dist)) * (0.15 + white * 0.4);
	vec3 n = normalize(vec3(-sf.x - v_wk.x - bump.x * 1.3, 1.0, -sf.y - v_wk.y - bump.y * 1.3));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = col;
	EMISSION = col * (foam * 0.10 + heart * 0.08);
	ROUGHNESS = mix(0.09, 0.85, foam);
	SPECULAR = 0.4;
	ALPHA = clamp(max(foam * mix(0.82, 0.97, min(white, 1.0)), max(aer * 0.72, heart * 0.97)), 0.0, 1.0) * (1.0 - smoothstep(0.88, 1.0, abs(UV.x)));
}
