shader_type spatial;
render_mode cull_back;
// UV.x = kind: 0 grass, 1 concrete, 2 asphalt, 3 paint. COLOR = base colour (grass: tint of the terrain grass photo).
uniform sampler2DArray albedo_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float ground_y = 18.0;
uniform float far_bias = 0.0;   // hilly ground: the distant terrain is coarser, pull roads over it
varying vec3 wp;
varying flat float kind;

float hs(vec2 p) { p = fract(p * vec2(0.1031, 0.1030)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x); }
float vn(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hs(i), hs(i + vec2(1, 0)), f.x), mix(hs(i + vec2(0, 1)), hs(i + vec2(1, 1)), f.x), f.y);
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	kind = UV.x;
	// the layers are only centimetres apart: give each one a small depth bias so they never flicker far away
	float layer = clamp((wp.y - ground_y) / 0.04, 0.0, 10.0);
	// pull the vertex a hair towards the camera (same spot on screen, nearer depth; works in every renderer)
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 1.0 - layer * 0.0005 - far_bias * smoothstep(70.0, 450.0, length(vp.xyz));
	POSITION = PROJECTION_MATRIX * vp;
}

void fragment() {
	vec2 p = wp.xz;
	float near_k = 1.0 - smoothstep(60.0, 400.0, length(VERTEX));
	float big = vn(p * 0.012);
	vec3 col = COLOR.rgb;
	float rough = 0.9;
	if (kind < 0.5) {
		vec3 g = texture(albedo_arr, vec3(p / 3.0, 0.0)).rgb;
		col *= mix(vec3(0.127, 0.163, 0.031), g, near_k) * (0.82 + 0.38 * big);
	} else if (kind < 1.5) {
		col *= 0.9 + 0.16 * big + (vn(p * 3.0) - 0.5) * 0.18 * near_k;
		vec2 q = abs(fract(vec2(p.x * 0.67 + p.y * 0.74, p.x * 0.74 - p.y * 0.67) / 7.5) - 0.5);
		col *= 1.0 - 0.18 * step(0.493, max(q.x, q.y)) * near_k;                        // slab joints
	} else if (kind < 2.5) {
		col *= 0.85 + 0.3 * big + (vn(p * 6.0) - 0.5) * 0.45 * near_k;
		rough = 0.82;
	} else {
		col *= 0.88 + 0.2 * vn(p * 1.7);
		rough = 0.7;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.2;
}
