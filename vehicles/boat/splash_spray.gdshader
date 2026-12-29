shader_type spatial;
// Thrown water: every droplet flies on its own ballistic path, computed here (the CPU only writes it once at birth).
// INSTANCE_CUSTOM = start position + birth time, COLOR = start velocity + (size in cm * 100 + life).
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, world_vertex_coords, shadows_disabled;

global uniform vec3 sky_sun_dir;
uniform sampler2D drop_tex : filter_linear_mipmap, repeat_disable;
uniform float clock = 0.0;
uniform float sea_y = 0.0;

varying float alpha;
varying float puff;

void vertex() {
	float size = floor(COLOR.a / 100.0) * 0.01;
	float life = mod(COLOR.a, 100.0);
	float age = clock - INSTANCE_CUSTOM.w;
	alpha = 0.0;
	puff = step(0.4, size);
	if (life <= 0.0 || age < 0.0 || age > life) {
		VERTEX = vec3(0.0, -10000.0, 0.0);
	} else {
		float k = mix(0.35, 1.9, puff);                  // air drag: mist stops fast, drops fly on
		float g = mix(9.8, 2.4, puff);
		float e = exp(-k * age);
		vec3 v0 = COLOR.rgb;
		vec3 p = INSTANCE_CUSTOM.xyz + v0 * (1.0 - e) / k;
		p.y -= g * (age - (1.0 - e) / k) / k;
		vec3 vel = v0 * e - vec3(0.0, g * (1.0 - e) / k, 0.0);
		vec3 quad = VERTEX;
		float t = age / life;
		if (puff > 0.5) {
			float s = size * (0.6 + 1.6 * t);
			VERTEX = p + (INV_VIEW_MATRIX[0].xyz * quad.x + INV_VIEW_MATRIX[1].xyz * quad.y) * s;
			alpha = 0.55 * (1.0 - t) * smoothstep(0.0, 0.08, t);
		} else {
			vec3 dir = vel / max(length(vel), 0.001);
			vec3 side = cross(dir, CAMERA_POSITION_WORLD - p);
			side /= max(length(side), 0.001);
			float len = size * (1.0 + min(length(vel) * 0.28, 3.0));     // motion streak
			VERTEX = p + side * quad.x * size + dir * quad.y * len;
			alpha = 0.95 * (1.0 - t * t);
		}
		alpha *= smoothstep(sea_y - 0.45, sea_y - 0.05, p.y);
	}
}

void fragment() {
	float a;
	if (puff > 0.5) {
		a = texture(drop_tex, UV).a;                     // cloud of many tiny droplets
	} else {
		a = 1.0 - smoothstep(0.35, 1.0, length(UV * 2.0 - 1.0));
	}
	float day = mix(0.22, 1.0, smoothstep(-0.1, 0.25, normalize(sky_sun_dir + vec3(0.0, 1e-4, 0.0)).y));
	ALBEDO = vec3(0.94, 0.97, 1.0) * day;
	ALPHA = a * alpha;
}
