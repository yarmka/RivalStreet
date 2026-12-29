shader_type spatial;
// لمبة مكسورة: عدسة مطفية مشققة وفيها فتحات سوداء
render_mode cull_disabled;

uniform vec3 lens : source_color = vec3(0.45, 0.47, 0.50);

varying vec3 op;

void vertex() {
	op = VERTEX;
}

vec3 hash3(vec3 p) {
	p = vec3(dot(p, vec3(127.1, 311.7, 74.7)), dot(p, vec3(269.5, 183.3, 246.1)), dot(p, vec3(113.5, 271.9, 124.6)));
	return fract(sin(p) * 43758.5453);
}

void fragment() {
	vec3 p = op * 38.0;
	vec3 cell = floor(p);
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			for (int z = -1; z <= 1; z++) {
				vec3 c = cell + vec3(float(x), float(y), float(z));
				vec3 r = hash3(c);
				float d = distance(p, c + r);
				if (d < d1) {
					d2 = d1;
					d1 = d;
					id = r.x;
				} else if (d < d2) {
					d2 = d;
				}
			}
		}
	}
	float crack = 1.0 - smoothstep(0.02, 0.09, d2 - d1);
	float hole = step(0.62, id);
	ALBEDO = mix(mix(lens * 0.45, vec3(0.015), hole), vec3(0.85), crack * 0.8);
	ROUGHNESS = mix(0.18, 0.8, max(hole, crack));
	METALLIC = 0.2;
}
