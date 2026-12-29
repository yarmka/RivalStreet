shader_type spatial;
render_mode cull_back;
// 5 glass tower, 6 apartments with balconies, 7 shop fronts, 8 containers.
// UV = metres along the wall / above the ground. UV2.x = style: 0 roof, 1 ribbon glass, 2 punched windows, 3 metal cladding, 4 plain.
global uniform float city_night;
global uniform sampler2D lamp_light : filter_linear, repeat_disable;
global uniform vec4 lamp_rect;
varying vec2 v_xz;
varying flat float style;
varying flat float var_k;   // every building gets its own window size

float hs(vec2 p) { p = fract(p * vec2(0.1031, 0.1030)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x); }

void vertex() {
	style = UV2.x;
	v_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	var_k = 0.8 + 0.5 * fract(COLOR.r * 37.3 + COLOR.g * 91.7);
}

void fragment() {
	vec3 col = COLOR.rgb;
	float rough = 0.85;
	float metal = 0.0;
	vec3 glow = vec3(0.0);
	float near_k = 1.0 - smoothstep(150.0, 900.0, length(VERTEX));
	if (style < 0.5) {
		vec2 q = fract(UV / 6.0);
		col *= 1.0 - 0.12 * (step(q.x, 0.02) + step(q.y, 0.02)) * near_k;
		col *= 0.93 + 0.1 * hs(floor(UV / 6.0));
	} else if (style < 2.5) {
		bool ribbon = style < 1.5;
		vec2 cell = (ribbon ? vec2(3.0, 4.2) : vec2(3.6, 3.6)) * vec2(var_k, mix(1.0, var_k, 0.4));
		vec2 q = fract(UV / cell);
		vec2 id = floor(UV / cell);
		float win = ribbon ? step(0.05, q.x) * step(0.28, q.y) * step(q.y, 0.9) : step(0.2, q.x) * step(q.x, 0.8) * step(0.3, q.y) * step(q.y, 0.82);
		vec3 glass = vec3(0.04, 0.09, 0.14) * (0.8 + 0.5 * hs(id));
		col = mix(mix(col, glass, ribbon ? 0.45 : 0.28), mix(col, glass, win), near_k);   // far: flat average, no shimmer
		rough = mix(0.6, mix(0.85, 0.12, win), near_k);
		metal = 0.3 * win * near_k;
		glow = vec3(1.0, 0.78, 0.45) * win * step(0.62, hs(id + 7.0)) * city_night * 1.6 * near_k;
		col *= UV.y < 0.8 ? 0.6 : 1.0;
	} else if (style > 7.5) {   // containers: a dark gap every 2.65 m and ribbed steel
		col *= 1.0 - 0.5 * step(fract(UV.y / 2.65), 0.07) * near_k;
		col *= 1.0 - 0.12 * step(0.5, fract(UV.x / 0.6)) * near_k;
		rough = 0.6;
		metal = 0.2;
	} else if (style > 6.5) {
		float cell = floor(UV.x / 6.0);
		vec2 q = vec2(fract(UV.x / 6.0), UV.y);
		float glass = step(0.06, q.x) * step(q.x, 0.94) * step(UV.y, 2.9);
		float band = step(3.0, UV.y) * step(UV.y, 4.0) * step(0.04, q.x) * step(q.x, 0.96);
		float h = hs(vec2(cell, floor(COLOR.r * 97.0)));
		vec3 sign_col = 0.1 + 0.28 * clamp(abs(fract(h + vec3(0.0, 0.67, 0.33)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
		col = mix(col, vec3(0.05, 0.08, 0.1), glass * near_k);
		col = mix(col, sign_col, band * near_k);
		rough = mix(0.8, 0.15, glass * near_k);
		glow = (vec3(1.0, 0.82, 0.55) * glass * 0.8 + sign_col * band * 1.4) * city_night * near_k;
	} else if (style > 5.5) {
		vec2 q = fract(UV / vec2(4.0 * var_k, 3.2));
		float win = step(0.18, q.x) * step(q.x, 0.82) * step(0.38, q.y) * step(q.y, 0.9);
		float slab = step(q.y, 0.1);
		col = mix(col, mix(col, vec3(0.05, 0.09, 0.13), 0.3), 1.0 - near_k);
		col = mix(col, vec3(0.05, 0.09, 0.13), win * near_k);
		col *= 1.0 + 0.3 * slab * near_k - 0.25 * step(0.1, q.y) * step(q.y, 0.28) * near_k;
		rough = mix(0.85, 0.2, win * near_k);
		glow = vec3(1.0, 0.75, 0.42) * win * step(0.55, hs(floor(UV / vec2(4.0, 3.2)))) * city_night * 1.5 * near_k;
	} else if (style > 4.5) {
		vec2 cell = vec2(1.8 * var_k, 3.6);
		vec2 q = fract(UV / cell);
		float frame = max(step(q.x, 0.07), step(q.y, 0.12)) * near_k;
		col = mix(col * (0.85 + 0.35 * hs(floor(UV / cell)) * near_k), vec3(0.45, 0.47, 0.5), frame);
		rough = mix(0.12, 0.5, frame);
		metal = 0.55 * (1.0 - frame);
		glow = vec3(0.85, 0.9, 1.0) * step(0.7, hs(floor(UV / cell) + 3.0)) * (1.0 - frame) * city_night * 0.9;
	} else if (style < 3.5) {
		col *= 1.0 - 0.14 * step(0.5, fract(UV.x / 1.2)) * near_k;
		float door = step(abs(fract(UV.x / 30.0) - 0.5), 0.3) * step(UV.y, 9.0);
		col = mix(col, vec3(0.14, 0.17, 0.2) * (1.0 - 0.3 * step(0.8, fract(UV.y / 1.5))), door);
		float high = step(abs(UV.y - 12.0), 0.9) * step(0.15, fract(UV.x / 4.0));
		col = mix(col, vec3(0.05, 0.1, 0.15), high);
		glow = vec3(1.0, 0.8, 0.5) * high * city_night;
		metal = 0.25;
		rough = 0.55;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	float lp = texture(lamp_light, (v_xz - lamp_rect.xy) * lamp_rect.zw).r * city_night * (1.0 - smoothstep(2.0, 10.0, UV.y));
	EMISSION = glow + col * vec3(1.0, 0.70, 0.32) * lp * 1.4;
}
