// Shared foliage light (forest and city trees). Cheap: no extra textures.
//  - both faces of a leaf card get the SAME crown normal (the flipped back face was black)
//  - leaves let light through (BACKLIGHT), the inside / bottom of the crown is darker, every tree has its own shade
varying vec3 v_n;      // view-space crown normal
varying float v_ao;    // 0 = deep inside the crown, 1 = outer leaves
varying flat float v_var;

// returns the view-space crown normal in xyz and the AO in w (varyings can only be written in vertex())
vec4 foliage_vertex(vec3 v, float height, inout vec3 normal, mat4 modelview, float leaf) {
	float h = max(height, 0.001);
	vec3 from_core = vec3(v.x, (v.y - h * 0.6) * 0.8, v.z);
	vec3 crown = normalize(from_core + vec3(0.0, h * 0.06, 0.0));
	vec3 n = normalize(mix(normal, crown, mix(0.35, 0.8, leaf)));
	float out_k = clamp(length(from_core) / h * 2.6, 0.0, 1.0);
	float ao = mix(1.0, mix(0.45, 1.1, out_k) * mix(0.8, 1.1, clamp(v.y / h, 0.0, 1.0)), leaf);
	return vec4(normalize((modelview * vec4(n, 0.0)).xyz), ao);
}

float foliage_shade(vec3 origin) {
	return fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
}

vec3 foliage_albedo(vec3 a, float leaf) {
	vec3 shade = mix(vec3(0.82, 0.92, 0.80), vec3(1.14, 1.06, 0.84), v_var);   // cool green .. dry yellow green
	return a * mix(vec3(1.0), shade, leaf) * v_ao;
}
