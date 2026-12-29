shader_type spatial;
render_mode cull_back;
// Streets are painted here (section 1): white markings only (solid edge lines, dashed centre line, zebra crossing + stop line at every
// junction, nothing crossing a junction), the sidewalk uses the paver texture, and the entrances of the special places are plain asphalt.
// The maths of the street plan (HZ / VX / river / bank roads / CITY_X / CITY_Z) is repeated in world/city2/NewCity.gd: change both together.
uniform sampler2D grass_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D asphalt_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D sand_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D rock_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D paving_tex : source_color, repeat_enable, filter_linear_mipmap;
const float S = 0.75;
const float CITY_X = 489.0;
const float CITY_Z = 339.0;
const float HZ[6] = float[6](-325.0, -200.0, -65.0, 75.0, 205.0, 325.0);
const float VX[6] = float[6](-475.0, -350.0, -230.0, 230.0, 350.0, 475.0);
// entrances of the special places, plan units [x0, z0, x1, z1]: garage, parking (north + south), marina road
const vec4 ENT[4] = vec4[4](
	vec4(-424.0, 165.0, -400.0, 197.5),
	vec4(396.0, 212.5, 428.0, 226.3),
	vec4(396.0, 303.7, 428.0, 317.5),
	vec4(142.0, 332.5, 158.0, 362.0));
// section 2: lot floors (R = concrete slab, G = forecourt asphalt), 2 plan units per pixel
uniform sampler2D lot_mask : hint_default_black, repeat_disable, filter_nearest;
global uniform float city_night;
global uniform sampler2D lamp_light;
global uniform vec4 lamp_rect;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

// 1 inside [a, b] (soft edges one pixel wide)
float strip(float v, float a, float b) {
	float f = max(fwidth(v), 0.002);
	return smoothstep(a - f, a + f, v) * (1.0 - smoothstep(b - f, b + f, v));
}

// White markings of one street. across = signed distance from its centre line, j = distance along the street to the nearest crossing
// street, along = position along the street (for the dashes). Everything is computed without branches (fwidth needs that).
float markings(float across, float j, float along) {
	float aa = abs(across);
	float away = smoothstep(16.0, 17.0, j);                              // outside the junction + crosswalk + stop-line zone
	float edge = strip(aa, 6.3, 6.9) * away;                             // continuous edge lines
	float dash = strip(aa, 0.0, 0.3) * step(0.5, fract(along / 16.0)) * away;   // dashed centre line
	float zebra = strip(j, 8.8, 12.8) * step(aa, 6.0) * step(0.5, fract(across / 1.8));   // bars along the direction of travel
	float stop = strip(j, 13.6, 14.6) * step(aa, 6.0);                   // stop line before the crosswalk
	return clamp(edge + dash + zebra + stop, 0.0, 1.0);
}

void fragment() {
	vec2 q = wpos.xz / S;               // plan units
	float h = wpos.y;
	float rx = sin(q.y * 0.008) * 110.0;
	float rd = abs(q.x - rx);
	// nearest horizontal / vertical street centre line (distance + signed offset)
	float dz = 1e9; float dx = 1e9; float az = 0.0; float ax = 0.0;
	for (int i = 0; i < 6; i++) {
		float oz = q.y - HZ[i];
		float ox = q.x - VX[i];
		if (abs(oz) < dz) { dz = abs(oz); az = oz; }
		if (abs(ox) < dx) { dx = abs(ox); ax = ox; }
	}
	// the river bank roads (x = river_x +- 88) are slanted: use the perpendicular distance
	float sl = cos(q.y * 0.008) * 0.88;
	float kk = inversesqrt(1.0 + sl * sl);
	float rb = rd - 88.0;
	float db = abs(rb) * kk;
	float in_x = step(abs(q.x), CITY_X);
	float in_z = step(abs(q.y), CITY_Z);
	float hz_d = mix(1e9, dz, in_x);
	float vx_d = mix(1e9, dx, in_z);
	float br_d = mix(1e9, db, in_z);
	float w = min(hz_d, min(vx_d, br_d));
	vec2 uv = wpos.xz * 0.12;
	vec3 grass = texture(grass_tex, uv).rgb;
	vec3 sand = texture(sand_tex, wpos.xz * 0.08).rgb;
	vec3 rock = texture(rock_tex, wpos.xz * 0.06).rgb;
	vec3 col = grass * vec3(0.9, 1.0, 0.85);
	float beach = 1.0 - smoothstep(0.5, 2.2, h);
	col = mix(col, sand, beach);
	float high = smoothstep(26.0, 36.0, h);
	col = mix(col, rock, high);
	// river banks: stone
	float bank = 1.0 - smoothstep(60.0, 66.0, rd);
	col = mix(col, vec3(0.62, 0.6, 0.55), bank * step(0.0, h));
	float street = step(64.0, rd) * (1.0 - smoothstep(15.0, 15.6, w));
	float curb = 1.0 - smoothstep(14.0, 15.0, w);
	float walk = 1.0 - smoothstep(13.0, 14.0, w);
	float asph = 1.0 - smoothstep(7.2, 7.8, w);
	// entrances of the special places: plain asphalt right through the sidewalk, no markings
	float ent = 0.0;
	for (int i = 0; i < 4; i++) {
		vec4 r = ENT[i];
		ent = max(ent, step(r.x, q.x) * step(q.x, r.z) * step(r.y, q.y) * step(q.y, r.w));
	}
	vec3 paving = texture(paving_tex, wpos.xz * vec2(0.8, 0.6)).rgb * vec3(1.12, 1.1, 1.06);
	vec3 asphalt_col = texture(asphalt_tex, wpos.xz * 0.2).rgb * 0.8;
	vec2 lot = texture(lot_mask, (q + vec2(600.0, 450.0)) / vec2(1200.0, 900.0)).rg;
	col = mix(col, paving, lot.r);
	col = mix(col, asphalt_col, lot.g);
	col = mix(col, vec3(0.45, 0.45, 0.43), curb * street);
	col = mix(col, paving, walk * street);
	float ent_m = ent * step(64.0, rd);
	col = mix(col, asphalt_col, max(asph * street, ent_m));
	// white markings: horizontal streets, vertical streets, bank roads (each sees the nearest crossing street)
	float jh = min(dx, abs(rb));                 // along a horizontal street: vertical streets and the two bank roads cross it
	float mh = markings(az, jh, q.x) * (1.0 - smoothstep(7.3, 7.6, hz_d));
	float mv = markings(ax, dz, q.y) * (1.0 - smoothstep(7.3, 7.6, vx_d));
	float mb = markings(rb * kk, dz, q.y) * (1.0 - smoothstep(7.3, 7.6, br_d));
	float lines = max(mh, max(mv, mb)) * step(64.0, rd) * (1.0 - ent_m);
	col = mix(col, vec3(0.93, 0.93, 0.9), lines);
	ALBEDO = col;
	// baked street-lamp light on the ground (world/LampFx.gd): warm pools at night, no real light needed.
	// Only inside the baked rectangle (outside it the texture would repeat).
	vec2 lu = (wpos.xz - lamp_rect.xy) * lamp_rect.zw;
	float inside_rect = step(0.0, lu.x) * step(lu.x, 1.0) * step(0.0, lu.y) * step(lu.y, 1.0);
	float lp = texture(lamp_light, lu).r * inside_rect;
	EMISSION = col * vec3(1.0, 0.72, 0.30) * lp * city_night * 2.4;
	ROUGHNESS = 0.95;
}
