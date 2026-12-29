shader_type spatial;
// Water thrown out of the sea by the boat. The flight of every drop is simulated in C++ (addons/rivalstreet_water);
// this only draws it. Instance origin = position, COLOR = velocity, INSTANCE_CUSTOM = age 0..1, mist, size, life.
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

global uniform vec3 sky_sun_dir;

varying float v_age;
varying float v_mist;
varying float v_seed;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 vel = COLOR.rgb;
	v_age = INSTANCE_CUSTOM.x;
	v_mist = INSTANCE_CUSTOM.y;
	v_seed = fract(INSTANCE_CUSTOM.z * 91.7 + INSTANCE_CUSTOM.w * 37.3);
	float size = INSTANCE_CUSTOM.z;
	vec3 to_cam = CAMERA_POSITION_WORLD - centre;
	if (v_mist > 0.5) {
		float s = size * (0.6 + 1.8 * v_age);
		VERTEX = (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * s;
	} else {
		// a drop is drawn as a streak along its flight (motion blur)
		float sp = length(vel);
		vec3 dir = sp > 0.001 ? vel / sp : vec3(0.0, 1.0, 0.0);
		vec3 side = cross(dir, to_cam);
		float sl = length(side);
		side = sl > 0.001 ? side / sl : vec3(1.0, 0.0, 0.0);
		VERTEX = side * VERTEX.x * size + dir * VERTEX.y * (size + min(sp * 0.024, 0.36));
	}
}

float h21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float drop_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	vec3 sd = sky_sun_dir;
	float day = mix(0.16, 1.0, smoothstep(-0.1, 0.3, sd.y / max(length(sd), 0.001)));
	vec3 col = vec3(0.80, 0.88, 0.92) * day;
	float a;
	if (v_mist > 0.5) {
		// a torn cloud of fine droplets, not a round puff
		float n = drop_noise(UV * 7.0 + v_seed * 40.0) * 0.65 + drop_noise(UV * 19.0 - v_seed * 23.0) * 0.35;
		a = smoothstep(1.0, 0.15, r) * smoothstep(0.30, 0.80, n) * 0.55 * (1.0 - v_age) * smoothstep(0.0, 0.1, v_age);
	} else {
		a = (1.0 - smoothstep(0.35, 1.0, r)) * 0.88 * (1.0 - v_age * v_age);
		col += vec3(0.22) * day * (1.0 - smoothstep(0.0, 0.55, length(c - vec2(-0.2, 0.3))));   // glint
	}
	ALBEDO = col;
	ALPHA = a;
}
