shader_type spatial;
render_mode cull_back;
// splat: R = forest, G = farmland, B = rock. Rock also comes from the slope, snow from the height, sand near the sea.
// 13 photo textures (assets/terrain), each pixel samples only the TWO strongest ones; far away they fade to their average colour.
// layers: 0 grass, 1 mountain meadow, 2 layered cliff, 3 mossy rocky slope, 4 farm soil, 5 gravel mud, 6 forest floor,
// 7 river pebbles, 8 grey summit rock, 9 brown rock, 10 sand, 11 snow, 12 stony mountain foot
uniform sampler2D splat : filter_linear, repeat_disable;
uniform sampler2D pave : hint_default_black, filter_linear_mipmap, repeat_disable;   // city pavement
varying vec3 wp;
uniform highp sampler2D height_map : filter_nearest, repeat_disable;
uniform sampler2D normal_map : filter_linear_mipmap, repeat_disable;
uniform vec2 map_origin;
uniform float texel_m = 16.6;
uniform float map_blue : hint_range(0.0, 1.0) = 0.0;   // map view: dark blue ground (fades out when the camera is close)
uniform vec3 lod_cam;           // x, height above the ground, z (from TerrainLOD.gd)
varying vec2 map_uv;

float hs(vec2 p) { p = fract(p * vec2(0.1031, 0.1030)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x); }
float vn(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hs(i), hs(i + vec2(1, 0)), f.x), mix(hs(i + vec2(0, 1)), hs(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) { float a = 0.5; float s = 0.0; for (int i = 0; i < 3; i++) { s += a * vn(p); p = p * 2.07 + 9.1; a *= 0.5; } return s; }
uniform sampler2DArray albedo_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_arr : filter_linear_mipmap, repeat_enable;

const int N_LAYERS = 13;
// metres covered by one repeat of each texture
const float SIZE[13] = float[](3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0);
const vec3 TINT[13] = vec3[](vec3(0.90), vec3(0.78, 1.05, 1.0), vec3(0.78, 0.92, 1.1), vec3(1.1), vec3(0.95), vec3(0.95), vec3(0.70, 0.75, 0.70),
	vec3(0.85), vec3(0.90), vec3(0.82, 0.92, 1.08), vec3(1.55, 1.45, 1.25), vec3(1.6), vec3(1.0));
const vec3 AVG[13] = vec3[](
	vec3(0.1268, 0.1625, 0.0306),
	vec3(0.1725, 0.1226, 0.0255),
	vec3(0.2157, 0.0901, 0.0303),
	vec3(0.0729, 0.0587, 0.0265),
	vec3(0.2103, 0.1177, 0.0525),
	vec3(0.1533, 0.1077, 0.0612),
	vec3(0.2990, 0.1805, 0.0545),
	vec3(0.2355, 0.1976, 0.1562),
	vec3(0.3057, 0.2762, 0.2391),
	vec3(0.2362, 0.1462, 0.0818),
	vec3(0.1516, 0.1175, 0.0759),
	vec3(0.3865, 0.3860, 0.3962),
	vec3(0.1760, 0.1325, 0.0807));

// sculpted tiles (city editor): R = height difference, G = hole. 81 x 81 per tile of 16 texels, 5 nodes per texel.
uniform highp sampler2D detail_index : filter_nearest, repeat_disable;
uniform highp sampler2DArray detail : filter_nearest, repeat_disable;
uniform bool use_detail = false;

// painted ground (city editor): R = material id, G = cover. Same tiles as above.
uniform highp sampler2D paint_index : filter_nearest, repeat_disable;
uniform sampler2DArray paint_tiles : filter_nearest, repeat_disable;
uniform sampler2DArray paint_custom : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_paint = false;

// the material with the most weight around u and how much of the ground it covers
vec2 paint_at(vec2 u) {
	ivec2 t = ivec2(u / 16.0);
	int l = int(texelFetch(paint_index, t, 0).r + 0.5) - 1;
	if (l < 0) {
		return vec2(0.0);
	}
	vec2 q = (u - vec2(t) * 16.0) * 5.0;
	ivec2 i = min(ivec2(q), ivec2(79));
	vec2 f = clamp(q - vec2(i), 0.0, 1.0);
	float cover = 0.0;
	float best = 0.0;
	float id = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 o = ivec2(k & 1, k >> 1);
		vec2 v = texelFetch(paint_tiles, ivec3(i + o, l), 0).rg;
		vec2 bw = mix(1.0 - f, f, vec2(o));
		float c = bw.x * bw.y * v.g;
		cover += c;
		if (c > best) {
			best = c;
			id = floor(v.r * 255.0 + 0.5);
		}
	}
	return vec2(id, cover);
}

vec2 detail_at(vec2 u) {
	ivec2 t = ivec2(u / 16.0);
	int l = int(texelFetch(detail_index, t, 0).r + 0.5) - 1;
	if (l < 0) {
		return vec2(0.0);
	}
	vec2 q = (u - vec2(t) * 16.0) * 5.0;
	ivec2 i = min(ivec2(q), ivec2(79));
	vec2 f = q - vec2(i);
	vec2 a = texelFetch(detail, ivec3(i, l), 0).rg;
	vec2 b = texelFetch(detail, ivec3(i + ivec2(1, 0), l), 0).rg;
	vec2 c = texelFetch(detail, ivec3(i + ivec2(0, 1), l), 0).rg;
	vec2 d = texelFetch(detail, ivec3(i + ivec2(1, 1), l), 0).rg;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float height_at(vec2 xz) {
	ivec2 size = textureSize(height_map, 0);
	vec2 u = clamp((xz - map_origin) / texel_m, vec2(0.0), vec2(size) - 1.001);
	ivec2 i = ivec2(u);
	vec2 f = u - vec2(i);
	float a = texelFetch(height_map, i, 0).r;
	float b = texelFetch(height_map, i + ivec2(1, 0), 0).r;
	float c = texelFetch(height_map, i + ivec2(0, 1), 0).r;
	float d = texelFetch(height_map, i + ivec2(1, 1), 0).r;
	float out_h = mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
	return use_detail ? out_h + detail_at(u).r : out_h;
}

void vertex() {
	vec2 xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	float size = length(MODEL_MATRIX[0].xyz);
	// morph: odd vertices slide onto the parent's grid before the coarser patch takes over (RANGE_K = 3 in TerrainLOD.gd)
	float d = length(vec3(xz.x - lod_cam.x, lod_cam.y, xz.y - lod_cam.z));
	float m = smoothstep(size * 4.5, size * 5.85, d);
	vec2 odd = fract(VERTEX.xz * 4.0) * 2.0;   // 1 on every second vertex of the 8 grid
	xz -= odd * (size / 8.0) * m;
	float y = height_at(xz);
	wp = vec3(xz.x, y, xz.y);
	VERTEX = vec3((xz - MODEL_MATRIX[3].xz) / size, y - MODEL_MATRIX[3].y).xzy;
	map_uv = ((xz - map_origin) / texel_m + 0.5) / vec2(textureSize(height_map, 0));
}

// Anti-repeat (hex tiling): the ground is split into random triangles/hexagons, each one reads the texture from a different random
// place, and the three neighbours are cross-faded. The 3 m repeat never lines up in a grid.
vec2 hex_off(vec2 v) { return vec2(hs(v + 0.37), hs(v.yx + 71.13)); }

void hex_grid(vec2 uv, out vec3 w, out vec2 o1, out vec2 o2, out vec2 o3) {
	vec2 sk = mat2(vec2(1.0, 0.0), vec2(-0.57735027, 1.15470054)) * (uv * 1.6);
	vec2 i = floor(sk);
	vec2 f = fract(sk);
	float z = 1.0 - f.x - f.y;
	float up = step(z, 0.0);
	w = mix(vec3(z, f.y, f.x), vec3(-z, 1.0 - f.y, 1.0 - f.x), up);
	o1 = hex_off(i + vec2(up));
	o2 = hex_off(i + mix(vec2(0.0, 1.0), vec2(1.0, 0.0), up));
	o3 = hex_off(i + mix(vec2(1.0, 0.0), vec2(0.0, 1.0), up));
	w = w * w * w;            // narrow, soft joins
	w /= w.x + w.y + w.z;
}

// albedo: the contrast lost by mixing is put back around the layer's average colour
vec3 hex_col(vec2 uv, float l, vec2 gx, vec2 gy, vec3 avg) {
	vec3 w; vec2 o1; vec2 o2; vec2 o3;
	hex_grid(uv, w, o1, o2, o3);
	vec3 c = textureGrad(albedo_arr, vec3(uv + o1, l), gx, gy).rgb * w.x
		+ textureGrad(albedo_arr, vec3(uv + o2, l), gx, gy).rgb * w.y
		+ textureGrad(albedo_arr, vec3(uv + o3, l), gx, gy).rgb * w.z;
	return max(avg + (c - avg) * inversesqrt(dot(w, w)), vec3(0.0));
}

vec2 hex_nrm(vec2 uv, float l, vec2 gx, vec2 gy) {
	vec3 w; vec2 o1; vec2 o2; vec2 o3;
	hex_grid(uv, w, o1, o2, o3);
	vec2 t = textureGrad(normal_arr, vec3(uv + o1, l), gx, gy).rg * w.x
		+ textureGrad(normal_arr, vec3(uv + o2, l), gx, gy).rg * w.y
		+ textureGrad(normal_arr, vec3(uv + o3, l), gx, gy).rg * w.z;
	return (t * 2.0 - 1.0) * inversesqrt(dot(w, w));
}

// colour + world-space normal offset of one layer. Steep ground is projected from the side so the texture does not stretch.
void layer(int id, vec3 n, float side, vec3 dx, vec3 dy, float near_k, out vec3 col, out vec3 bump) {
	float s = 1.0 / SIZE[id];
	float l = float(id);
	col = vec3(0.0);
	bump = vec3(0.0);
	if (near_k <= 0.001) {
		col = AVG[id] * TINT[id];
		return;
	}
	if (side < 0.99) {
		vec2 uv = (wp.xz + vec2(vn(wp.xz * 0.21), vn(wp.xz * 0.21 + 19.3)) * 2.2) * s; // bent a little: hides the repeats
		col += hex_col(uv, l, dx.xz * s, dy.xz * s, AVG[id]) * (1.0 - side);
		vec2 t = hex_nrm(uv, l, dx.xz * s, dy.xz * s);
		bump += vec3(t.x, 0.0, -t.y) * (1.0 - side);
	}
	if (side > 0.01) {
		bool along_x = abs(n.z) > abs(n.x);
		vec2 uv = vec2(along_x ? wp.x : wp.z, -wp.y) * s;
		vec2 gx = vec2(along_x ? dx.x : dx.z, -dx.y) * s;
		vec2 gy = vec2(along_x ? dy.x : dy.z, -dy.y) * s;
		col += hex_col(uv, l, gx, gy, AVG[id]) * side;
		vec2 t = hex_nrm(uv, l, gx, gy);
		bump += (along_x ? vec3(t.x, t.y, 0.0) : vec3(0.0, t.y, t.x)) * side;
	}
	col = mix(AVG[id], col, near_k) * TINT[id];
}

// a later material covers the earlier ones by k (0..1)
void put(inout float w[13], int id, float k) {
	for (int i = 0; i < N_LAYERS; i++) {
		w[i] *= 1.0 - k;
	}
	w[id] += k;
}

void fragment() {
	vec4 sp = texture(splat, map_uv);
	vec2 p = wp.xz;
	float h = wp.y;
	vec2 nxz = texture(normal_map, map_uv).rg * 2.0 - 1.0;
	vec3 n = vec3(nxz.x, sqrt(max(1.0 - dot(nxz, nxz), 0.02)), nxz.y);
	if (use_detail && texelFetch(detail_index, ivec2((p - map_origin) / texel_m / 16.0), 0).r > 0.5) {
		if (detail_at((p - map_origin) / texel_m).g > 0.5) {
			discard;
		}
		float e = texel_m / 5.0;
		n = normalize(vec3(height_at(p - vec2(e, 0.0)) - height_at(p + vec2(e, 0.0)), 2.0 * e,
			height_at(p - vec2(0.0, e)) - height_at(p + vec2(0.0, e))));
	}
	float nm = fbm(p * 0.11);
	float nl = fbm(p * 0.012);
	float nh = fbm(p * 0.0017 + 31.7);
	float slope = 1.0 - n.y;
	float js = slope + (nm - 0.5) * 0.14 + (nl - 0.5) * 0.08;
	float jh = h / 0.6 + (nl - 0.5) * 160.0 + (nm - 0.5) * 50.0;

	float w[13];
	for (int i = 0; i < N_LAYERS; i++) {
		w[i] = 0.0;
	}
	w[0] = 1.0;                                                                  // grass plains
	put(w, 5, smoothstep(0.66, 0.80, nl) * 0.8);                                 // bare gravel patches
	put(w, 1, smoothstep(450.0, 900.0, jh));                                     // mountain meadow
	put(w, 4, smoothstep(0.3, 0.7, sp.g) * (1.0 - sp.r) * step(h, 210.0) * (0.25 + 0.5 * smoothstep(0.4, 0.7, nl)));       // farm soil
	put(w, 6, smoothstep(0.25, 0.75, sp.r + (nm - 0.5) * 0.5));                  // forest floor
	put(w, 3, smoothstep(0.14, 0.28, js));                                       // mossy rocky slopes
	put(w, 12, smoothstep(0.28, 0.40, js));                                      // stones and boulders under the rock
	float rock = clamp(smoothstep(0.38, 0.54, js) + sp.b * 0.45 * smoothstep(0.26, 0.44, slope), 0.0, 1.0);
	put(w, 9, rock);                                                             // brown rock
	put(w, 8, rock * smoothstep(1000.0, 1500.0, jh));                              // grey rock near the summits
	put(w, 2, smoothstep(0.62, 0.76, js) * (1.0 - smoothstep(850.0, 1300.0, jh))); // layered cliffs
	float low = smoothstep(4.5, 1.6, h + (nm - 0.5) * 1.6) * (1.0 - smoothstep(0.38, 0.54, js));
	put(w, 5, smoothstep(9.0, 3.5, h + (nl - 0.5) * 6.0) * 0.7 * (1.0 - rock));  // damp gravel above the shore
	put(w, 10, low);                                                             // beaches
	put(w, 7, low * smoothstep(0.46, 0.62, nh + (nm - 0.5) * 0.2));              // pebbly banks
	float snow = smoothstep(1650.0, 2000.0, jh) * smoothstep(0.68, 0.34, js);
	put(w, 11, snow);

	int a = 0;
	int b = 0;
	float wa = -1.0;
	float wb = -1.0;
	for (int i = 0; i < N_LAYERS; i++) {
		if (w[i] > wa) {
			b = a; wb = wa; a = i; wa = w[i];
		} else if (w[i] > wb) {
			b = i; wb = w[i];
		}
	}

	float dist = length(VERTEX);
	float near_k = 1.0 - smoothstep(90.0, 650.0, dist);   // far away: flat average colour, no repeating pattern
	float side = smoothstep(0.22, 0.45, slope);
	vec3 dx = dFdx(wp);
	vec3 dy = dFdy(wp);
	vec3 ca; vec3 na; vec3 cb; vec3 nb_;
	layer(a, n, side, dx, dy, near_k, ca, na);
	layer(b, n, side, dx, dy, near_k * (1.0 - smoothstep(140.0, 260.0, dist)), cb, nb_);
	float k = clamp(wb / max(wa + wb, 0.001), 0.0, 0.5);
	vec3 col = mix(ca, cb, k);
	vec3 bump = mix(na, nb_, k) * near_k;

	// large soft variation so no two hills look the same
	col *= 0.80 + 0.42 * nl;
	col *= mix(vec3(0.88, 0.92, 0.85), vec3(1.14, 1.08, 0.94), smoothstep(0.3, 0.7, nh));
	// far rock keeps some gullies and bands (the photo detail has faded out there)
	col *= 1.0 + (fbm(vec2((p.x + p.y) * 0.022, h * 0.045)) - 0.45) * 0.7 * rock * (1.0 - near_k) * (1.0 - snow);
	float wet = smoothstep(1.1, 0.0, h);
	col *= 1.0 - 0.40 * wet;

	// farm parcels on the plains: each field gets its own crop colour, with dark hedge lines between them
	float farm = smoothstep(0.35, 0.65, sp.g) * (1.0 - sp.r) * step(h, 210.0) * (1.0 - smoothstep(0.10, 0.20, slope)) * smoothstep(6.0, 10.0, h);
	if (farm > 0.01) {
		vec2 q = mat2(vec2(0.94, 0.34), vec2(-0.34, 0.94)) * wp.xz / vec2(140.0, 95.0);
		q.x += hs(vec2(floor(q.y), 3.0));
		float c = hs(floor(q));
		vec3 crop = c < 0.3 ? vec3(1.35, 1.2, 0.7) : (c < 0.55 ? vec3(0.75, 1.05, 0.7) : (c < 0.75 ? vec3(1.1, 0.85, 0.7) : vec3(1.0)));
		vec2 e = min(fract(q), 1.0 - fract(q)) * vec2(140.0, 95.0);
		float hedge = (1.0 - smoothstep(1.5, 3.0, min(e.x, e.y))) * (1.0 - smoothstep(900.0, 2500.0, dist));
		col = mix(col, col * crop * (1.0 - 0.45 * hedge), farm);
	}
	// air depth: far ground turns bluish, valleys a bit more than ridges
	float air = smoothstep(1200.0, 14000.0, dist) * mix(0.45, 0.25, smoothstep(50.0, 900.0, h));
	col = mix(col, vec3(0.13, 0.19, 0.28), air * (1.0 - map_blue));

	// dark blue map look: keeps the relief (light/dark of the ground) but in deep blue
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	vec3 deep = mix(vec3(0.01, 0.04, 0.16), vec3(0.04, 0.13, 0.42), clamp(lum * 2.2, 0.0, 1.0));
	col = mix(col, deep, map_blue);

	float paved = smoothstep(0.35, 0.65, texture(pave, map_uv).r);
	if (paved > 0.0) {
		vec3 slab = vec3(0.27, 0.262, 0.25) * (0.9 + 0.18 * vn(wp.xz * 0.05) + 0.1 * vn(wp.xz * 1.7));
		col = mix(col, slab, paved);
	}
	float painted = 0.0;
	if (use_paint) {
		vec2 pt = paint_at((p - map_origin) / texel_m);
		int m = int(pt.x);
		if (m > 0 && pt.y > 0.004) {
			painted = clamp(pt.y + (nm - 0.5) * 0.5 * pt.y * (1.0 - pt.y) * 4.0, 0.0, 1.0);   // ragged edges
			vec3 pc = vec3(0.0);
			vec3 pb = vec3(0.0);
			if (m <= 4) {   // grass, sand, brown rock, soil
				int ids[4] = int[](0, 10, 9, 4);
				layer(ids[m - 1], n, side, dx, dy, near_k, pc, pb);
				pc *= 0.9 + 0.2 * nl;
			} else if (m == 5) {
				pc = vec3(0.045) * (0.85 + 0.2 * vn(p * 0.07) + 0.25 * vn(p * 3.1) * near_k);
			} else if (m == 6) {
				pc = vec3(0.27, 0.262, 0.25) * (0.9 + 0.18 * vn(p * 0.05) + 0.1 * vn(p * 1.7));
				vec2 e = min(fract(p / 1.2), 1.0 - fract(p / 1.2)) * 1.2;
				pc *= 1.0 - 0.25 * (1.0 - smoothstep(0.01, 0.03, min(e.x, e.y))) * (1.0 - smoothstep(20.0, 60.0, dist));
			} else {
				pc = textureGrad(paint_custom, vec3(p / 4.0, float(m - 7)), dx.xz / 4.0, dy.xz / 4.0).rgb;
			}
			col = mix(col, pc, painted);
			bump = mix(bump, pb * near_k, painted);
		}
	}
	ALBEDO = col;
	ROUGHNESS = mix(mix(0.95, 0.75, snow), 0.45, wet);
	SPECULAR = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n + bump * 0.9), 0.0)).xyz);
}
