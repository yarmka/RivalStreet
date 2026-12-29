shader_type spatial;
// Background crowd: ONE MultiMesh, ~100-250 walkers. All movement is done here on the GPU:
// per instance custom data = (speed m/s, time the current segment started, segment length m, height change over the segment).
// The CPU only writes a new segment when a walker reaches the end of the old one (world/npc/CrowdField.gd).
// Vertex colour: R = part (0 skin, .25 hair, .5 top, .75 trousers, 1 shoes), G = limb (0 body, .2 left leg, .4 right leg, .6 left arm, .8 right arm).

global uniform float city_night;
uniform float t = 0.0;
uniform float density = 1.0;       // 0..1: share of the walkers that exist (they are collapsed to a point otherwise)
uniform float near_hide = 7.0;     // closer than this: dissolved (the real citizens take over)
uniform float near_full = 13.0;
uniform float far_full = 105.0;
uniform float far_hide = 135.0;

varying float v_h;
varying float v_part;

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
const vec3 SHIRT[8] = vec3[8](vec3(0.75, 0.15, 0.12), vec3(0.15, 0.35, 0.70), vec3(0.88, 0.88, 0.85), vec3(0.14, 0.14, 0.16),
		vec3(0.20, 0.50, 0.30), vec3(0.85, 0.70, 0.20), vec3(0.45, 0.30, 0.55), vec3(0.55, 0.55, 0.58));
const vec3 PANTS[5] = vec3[5](vec3(0.12, 0.14, 0.22), vec3(0.10, 0.10, 0.11), vec3(0.45, 0.38, 0.28), vec3(0.25, 0.30, 0.40), vec3(0.60, 0.58, 0.52));
const vec3 SKIN[4] = vec3[4](vec3(0.87, 0.69, 0.55), vec3(0.72, 0.53, 0.40), vec3(0.55, 0.38, 0.27), vec3(0.93, 0.78, 0.65));
const vec3 HAIR[5] = vec3[5](vec3(0.08, 0.06, 0.05), vec3(0.25, 0.16, 0.09), vec3(0.45, 0.30, 0.15), vec3(0.60, 0.58, 0.55), vec3(0.04, 0.04, 0.05));

float hash11(float x) {
	return fract(sin(x * 127.1 + 311.7) * 43758.5453);
}

void vertex() {
	float h = hash11(float(INSTANCE_ID) + 1.0);
	v_h = h;
	v_part = COLOR.r;
	vec4 cd = INSTANCE_CUSTOM;
	float seg = max(cd.z, 0.01);
	float along = clamp((t - cd.y) * cd.x, 0.0, seg);
	float phase = t * cd.x * 4.19 + h * 6.2832;   // one leg cycle per 1.5 m, continuous over the segments
	float sw = sin(phase);
	vec3 v = VERTEX;
	float limb = COLOR.g;
	if (limb > 0.1) {
		float ang = 0.0;
		if (limb < 0.3) {
			ang = sw * 0.6;
		} else if (limb < 0.5) {
			ang = -sw * 0.6;
		} else if (limb < 0.7) {
			ang = -sw * 0.48;
		} else {
			ang = sw * 0.48;
		}
		float pivot = limb < 0.5 ? 0.92 : 1.42;
		float c = cos(ang);
		float s = sin(ang);
		float yy = v.y - pivot;
		float ny = pivot + yy * c - v.z * s;
		float nz = yy * s + v.z * c;
		v.y = ny;
		v.z = nz;
	}
	v.y += abs(sw) * 0.025;
	v *= 0.92 + h * 0.18;                         // height 1.61 - 1.93 m
	v.z += along;                                 // the instance is turned to face its direction of travel
	v.y += cd.w * (along / seg);
	float dens = density * (1.0 - 0.8 * city_night);   // fewer people out at night
	VERTEX = v * step(h, dens);
}

void fragment() {
	float d = length(VERTEX);
	float f = smoothstep(near_hide, near_full, d) * (1.0 - smoothstep(far_full, far_hide, d));
	int xi = int(mod(FRAGCOORD.x, 4.0));
	int yi = int(mod(FRAGCOORD.y, 4.0));
	if (f < (BAYER[yi * 4 + xi] + 0.5) / 16.0) {
		discard;
	}
	vec3 col;
	if (v_part < 0.1) {
		col = SKIN[min(int(hash11(v_h * 91.7) * 4.0), 3)];
	} else if (v_part < 0.4) {
		col = HAIR[min(int(hash11(v_h * 37.3) * 5.0), 4)];
	} else if (v_part < 0.65) {
		col = SHIRT[min(int(hash11(v_h * 53.9) * 8.0), 7)];
	} else if (v_part < 0.9) {
		col = PANTS[min(int(hash11(v_h * 17.1) * 5.0), 4)];
	} else {
		col = vec3(0.08);
	}
	ALBEDO = col;
	ROUGHNESS = 0.95;
}
