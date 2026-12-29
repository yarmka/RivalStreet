shader_type spatial;
// قشط الدهان مكان الصدمة: أبيض (أساس الدهان) مع خطوط خدوش
render_mode blend_mix, depth_draw_never, cull_back;

uniform mat4 mesh_to_model;
uniform vec4 hits[16];   // xyz = مكان الصدمة داخل المجسم، w = نصف القطر (0 = فاضي)

varying vec3 mp;

void vertex() {
	mp = (mesh_to_model * vec4(VERTEX, 1.0)).xyz;
	VERTEX += NORMAL * 0.0015;
}

float hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y),
		f.z);
}

void fragment() {
	float a = 0.0;
	for (int i = 0; i < 16; i++) {
		if (hits[i].w > 0.0) {
			a = max(a, 1.0 - distance(mp, hits[i].xyz) / hits[i].w);
		}
	}
	if (a <= 0.0) {
		discard;
	}
	float patches = noise(mp * 28.0) * 0.65 + noise(mp * 90.0) * 0.35;
	float lines = noise(vec3(mp.x * 12.0, mp.y * 160.0, mp.z * 12.0));
	float chip = smoothstep(0.62, 0.74, a * 0.9 + patches * 0.55);
	float streak = step(0.66, lines) * smoothstep(0.0, 0.35, a);
	float cover = max(chip, streak * 0.85);
	if (cover < 0.05) {
		discard;
	}
	float dirt = step(0.80, noise(mp * 140.0));
	ALBEDO = mix(vec3(0.88, 0.88, 0.86), vec3(0.22, 0.22, 0.23), dirt);
	ROUGHNESS = 0.65;
	METALLIC = 0.05;
	ALPHA = cover * 0.96;
}
