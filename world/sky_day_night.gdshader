shader_type sky;
// Realistic day / night sky: Rayleigh-style gradient (deep zenith, pale hazy horizon), scattering phase (the sky is
// darkest 90 degrees away from the sun), a Mie aureole around the sun, a sunrise / sunset band that sits on the sun's
// side of the horizon (plus the pink "belt of Venus" opposite it), a textured moon, magnitude-graded
// stars and a faint Milky Way. Driven by world/DayNightCycle.gd.
//
// The clouds are NOT drawn here: they are real 3D volumes (world/CloudField.gd + world/cloud_volume.gdshader).
// The things that change every frame (sun / moon direction, time) are GLOBAL uniforms (project.godot [shader_globals]); changing them does
// not force the sky's radiance map (the ambient light) to be rebuilt. Only the slowly changing palette uses normal uniforms.

global uniform vec3 sky_sun_dir;
global uniform vec3 sky_moon_dir;
global uniform float sky_cloud_time;

uniform vec3 top_color : source_color = vec3(0.08, 0.25, 0.60);
uniform vec3 horizon_color : source_color = vec3(0.55, 0.70, 0.86);
uniform vec3 ground_color : source_color = vec3(0.20, 0.24, 0.20);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
uniform vec3 glow_color : source_color = vec3(1.0, 0.45, 0.18);
uniform float sun_strength = 1.0;
uniform float night_k = 0.0;
uniform float dusk_k = 0.0;
uniform float overcast = 0.0;
uniform float moon_illum = 1.0; // 0 = new moon, 1 = full moon (halo strength)
uniform sampler2D skyline_tex : filter_linear, repeat_enable; // 256 x 1: R = angle of the roofline above the horizon (0..1 = 0..1.2 rad), G = how near the buildings are (1 = near). Built from the city layout by DayNightCycle.gd
uniform float fx_quality = 2.0;  // 0 low, 1 medium, 2 high (graphics setting "sky_fx"): sun glint in the reflection map
uniform float mist = 0.0;          // 0..1 real fog (WeatherController): the whole sky turns into a luminous haze
uniform vec3 mist_color : source_color = vec3(0.66, 0.69, 0.72);
uniform float skyline_on = 0.0;  // 1 = the city skyline is reflected in the ambient / reflection map (never drawn in the visible sky: the real buildings are there)
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

const mat2 ROT = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));

// fractal noise; every octave is rotated so the clouds do not line up with the grid
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise2(p);
		p = ROT * p * 2.03 + vec2(17.0, 3.0);
		a *= 0.5;
	}
	return v / 0.875;
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// ---- ideas taken from godot-simple-sky (analytic = no loops, no extra texture reads: costs a few ALU ops) ----
// Henyey-Greenstein phase (mu = cosine of the angle to the sun). Two lobes = a tight forward glow + a soft back-scatter.
float hg_phase(float mu, float g) {
	float g2 = g * g;
	return (1.0 - g2) / pow(max(1.0 + g2 - 2.0 * g * mu, 0.001), 1.5);
}

// 1 toward the sun's side of the horizon, 0 away from it (same as az in sky(), needed earlier for the ozone tint)
float az_pre(vec3 dir, vec3 sdir) {
	return clamp(dot(normalize(dir.xz + vec2(0.0001)), normalize(sdir.xz + vec2(0.0001))) * 0.5 + 0.5, 0.0, 1.0);
}

// ---- glitch protection (same helpers as world/shader_guard.gdshaderinc, inlined because DayNightCycle.gd builds this Shader from its source text) ----
// A NaN / inf colour in the sky is drawn as flat green / pink patches, and because the sky also feeds the radiance map (the ambient
// light of every map) the patches then appear on the ground, the trees and the water too. Every comparison with NaN is false, so
// these checks also work where the driver optimises isnan() away.
vec3 sg_dir(vec3 v, vec3 fallback) {
	float l2 = dot(v, v);
	if (l2 > 1e-10 && l2 < 1e18) {
		return v * inversesqrt(l2);
	}
	return fallback;
}

vec3 sg_col(vec3 c, vec3 fallback, float hi) {
	bool ok = c.r > -1e18 && c.r < 1e18 && c.g > -1e18 && c.g < 1e18 && c.b > -1e18 && c.b < 1e18;
	if (!ok) {
		return fallback;
	}
	return clamp(c, vec3(0.0), vec3(hi));
}

void sky() {
	vec3 dir = sg_dir(EYEDIR, vec3(0.0, 1.0, 0.0));
	vec3 sdir = sg_dir(sky_sun_dir, vec3(0.0, 1.0, 0.0));

	vec3 mdir = sg_dir(sky_moon_dir, vec3(0.0, -1.0, 0.0));
	float h = dir.y;
	float mu = dot(dir, sdir);
	float hc = clamp(h, 0.0, 1.0);
	float sun_vis = 1.0 - smoothstep(0.15, 0.55, overcast); // rain / overcast: no sun disc, no aureole

	// Rayleigh-like gradient: deep zenith, pale horizon
	float t = pow(1.0 - hc, 2.8); // a wide pale, hazy band: the deep blue stays high up instead of covering the whole sky
	vec3 col = mix(top_color, horizon_color, t);

	// scattering phase: brighter toward and away from the sun, darkest 90 degrees from it
	float phase = 0.86 + 0.28 * mu * mu;
	col *= mix(phase, 1.0, night_k);

	// Mie aureole around the sun (Henyey-Greenstein)
	float hg = hg_phase(mu, 0.78) * 0.8 + hg_phase(mu, 0.45) * 0.35;   // narrow glow + wide soft halo
	col += sun_color * hg * 0.010 * sun_strength * sun_vis * smoothstep(-0.12, 0.05, h + 0.05);

	// horizon aerosol haze (marine-layer look): a thin bright whitish band right at the horizon, stronger when the sun is up
	float haze_band = exp(-max(h, 0.0) / 0.045) * clamp(sdir.y * 2.0 + 0.2, 0.0, 1.0) * (1.0 - night_k);
	col = mix(col, mix(horizon_color, vec3(0.90, 0.94, 0.98), 0.55) * clamp(sun_strength, 0.4, 1.0), haze_band * 0.30);

	// ozone absorption: at twilight the sky high up on the far side of the sun goes a deeper blue-violet
	float ozone = dusk_k * (1.0 - az_pre(dir, sdir)) * smoothstep(0.10, 0.60, h) * (1.0 - overcast);
	col *= mix(vec3(1.0), vec3(0.86, 0.90, 1.06), clamp(ozone * 0.6, 0.0, 0.6));

	// sunrise / sunset band, strongest on the sun's side of the horizon, a faint pink belt on the opposite side
	vec2 hd = normalize(dir.xz + vec2(0.0001));
	vec2 sd2 = normalize(sdir.xz + vec2(0.0001));
	float az = clamp(dot(hd, sd2) * 0.5 + 0.5, 0.0, 1.0); // 1 toward the sun, 0 away from it
	float band = exp(-pow(max(h, 0.0) / 0.22, 1.5));
	float sun_side = 0.12 + 0.88 * pow(az, 3.0);
	float belt = pow(1.0 - az, 3.0) * exp(-pow(max(h, 0.0) / 0.14, 1.5));
	// two-tone twilight: orange-gold right at the horizon, rose / magenta higher up, then the blue (like a real sunset)
	vec3 glow_hi = mix(glow_color, vec3(0.78, 0.38, 0.52), 0.55);
	float band_hi = exp(-pow(max(h, 0.0) / 0.42, 1.3));
	col = mix(col, glow_hi, clamp(dusk_k * band_hi * sun_side * 0.38, 0.0, 0.45) * (1.0 - overcast * 0.6));
	col = mix(col, glow_color, clamp(dusk_k * band * sun_side * 0.80, 0.0, 0.85) * (1.0 - overcast * 0.6));
	col = mix(col, vec3(0.62, 0.42, 0.55), dusk_k * belt * 0.22 * (1.0 - overcast));

	// the city's light pollution: a dim warm dome over the horizon at night, much stronger when cloud reflects it back
	col += vec3(0.20, 0.11, 0.05) * exp(-max(h, 0.0) / 0.14) * night_k * (0.05 + 0.08 * overcast);   // the city glow reflected by the cloud ceiling is much weaker now: the clouds do not shine

	if (h < 0.0) {
		col = mix(horizon_color, ground_color, smoothstep(0.0, 0.35, -h));
	}

	// city skyline: only in the radiance map (what the car paint / glass reflects and what lights the surroundings). The visible sky
	// does not get it: the real buildings stand there. It is a baked picture of the city's roofline, so a car shows buildings in its
	// body even where there are none around it.
	if (AT_CUBEMAP_PASS && skyline_on > 0.5 && h > -0.12) {
		float saz = atan(dir.z, dir.x + 0.00001) / 6.2831853 + 0.5;
		vec4 sk = textureLod(skyline_tex, vec2(saz, 0.5), 0.0);
		float top_ang = sk.r * 1.2;
		float elev = asin(clamp(dir.y, -1.0, 1.0));
		float bm = (1.0 - smoothstep(top_ang - 0.025, top_ang + 0.012, elev)) * step(0.004, sk.r) * smoothstep(-0.12, -0.02, h);
		// walls: the sun-facing side is bright glass / concrete, the other side is in shade; far buildings fade into the haze
		vec2 wall_n = -normalize(dir.xz + vec2(0.0001));
		float facing = clamp(dot(wall_n, normalize(sdir.xz + vec2(0.0001))) * 0.5 + 0.5, 0.0, 1.0);
		float sun_up_k = smoothstep(-0.05, 0.25, sdir.y);
		vec3 base_b = mix(vec3(0.20, 0.23, 0.28), vec3(0.34, 0.37, 0.42), hash21(vec2(floor(saz * 256.0), 3.0)));
		vec3 lit_b = base_b * (0.30 + 1.15 * facing * sun_up_k) * mix(vec3(1.0), sun_color, 0.55 * sun_up_k);
		lit_b = mix(lit_b, horizon_color * 0.8, (1.0 - sk.g) * 0.55);
		lit_b *= mix(1.0, 0.55, smoothstep(0.0, 0.9, elev / max(top_ang, 0.02)) * 0.6);   // a little darker toward the roof
		float win = step(0.55, fract(elev * 70.0)) * step(0.45, fract(saz * 1400.0));    // window grid
		lit_b += vec3(1.0, 0.78, 0.45) * win * night_k * 0.35 * hash21(floor(vec2(saz * 1400.0, elev * 70.0)));
		lit_b += vec3(0.9, 0.95, 1.0) * win * sun_up_k * facing * 0.10;                    // sun glinting on the glass
		col = mix(col, lit_b, bm * 0.92);
	}

	// stars: three layers (a few bright ones, many medium, lots of faint ones) with different colours and twinkling.
	// Only in the visible pass (not in the radiance cube used for lighting): cheaper, and the 3D clouds are drawn over them.
	if (!AT_CUBEMAP_PASS && h > 0.0 && night_k > 0.01) {
		float svis = night_k * smoothstep(0.0, 0.16, h) * (1.0 - overcast);
		vec3 stars = vec3(0.0);
		float px = length(fwidth(dir));   // one screen pixel: a smaller star would flicker / jump when the camera turns
		for (int layer = 0; layer < 3; layer++) {
			float fl = float(layer);
			vec3 p = dir * (90.0 + fl * 80.0) + fl * 19.7;
			vec3 ip = floor(p);
			float r = hash31(ip + fl * 3.1);
			float chance = 0.040 - fl * 0.010;           // layer 0 is the sparsest
			if (r < chance) {
				vec3 spos = vec3(hash31(ip + 1.7), hash31(ip + 5.3), hash31(ip + 9.1)) * 0.5 + 0.25;
				float d = length(fract(p) - spos);
				float k = r / chance;                       // 0..1, random per star
				float size = 0.13 + 0.12 * k;
				float wide = clamp(px * (90.0 + fl * 80.0) * 1.3, size, 0.25);
				float core = (1.0 - smoothstep(0.0, wide, d)) * (size / wide);
				float bright = (0.30 + 1.9 * pow(1.0 - k, 4.0)) * (1.0 - fl * 0.22);
				float tw = 0.94 + 0.06 * sin(sky_cloud_time * (1.5 + 3.0 * k) + k * 80.0);
				vec3 tint = mix(vec3(1.0, 0.80, 0.62), vec3(0.72, 0.82, 1.0), fract(k * 7.31));
				stars += tint * core * core * bright * tw;
			}
		}
		col += stars * svis * 1.5;
		// faint Milky Way band
		float b = abs(dot(dir, normalize(vec3(0.32, 0.78, 0.53))));
		float mw = exp(-b * b * 34.0) * (0.35 + 0.65 * noise2(dir.xz * 9.0 / (h + 0.4) + vec2(4.0, 1.0)));
		col += vec3(0.42, 0.48, 0.65) * mw * 0.02 * svis;
	}

	// the sun itself in the radiance map (small and bright): glossy paint and glass reflect a real glint of the sun. Medium / high quality only.
	if (AT_CUBEMAP_PASS && fx_quality > 0.5) {
		float sr_c = acos(clamp(mu, -1.0, 1.0));
		float glint = exp(-sr_c * 70.0) * 5.0 + exp(-sr_c * 14.0) * 0.5;
		col += sun_color * glint * sun_strength * sun_vis * smoothstep(-0.02, 0.04, h) * (1.0 - overcast);
	}

	// hard discs only in the visible sky (not in the radiance cube used for lighting)
	if (!AT_CUBEMAP_PASS) {
		// the sun: a small, very bright disc with limb darkening, a tight bloom and a wide soft halo (the glow is what the eye sees
		// as the sun's size). The colour goes up to 32 (HDR) so the film tone mapper / glow burn it out to pure white in the middle.
		float sr = acos(clamp(mu, -1.0, 1.0));              // angular distance from the sun's centre (radians)
		float SUN_R = 0.0085;                                // ~0.5 degree radius (a real sun is 0.27, a little bigger reads better on a phone)
		float inside = 1.0 - smoothstep(SUN_R * 0.88, SUN_R, sr);
		float limb = sqrt(max(1.0 - (sr / SUN_R) * (sr / SUN_R), 0.0));
		vec3 sun_disc = mix(sun_color, vec3(1.0, 0.97, 0.90), 0.55) * 26.0 * (0.55 + 0.45 * limb);
		float horizon_vis = sun_strength * smoothstep(-0.03, 0.02, h + 0.02) * sun_vis;
		float bloom = exp(-sr * 38.0) * 0.55 + exp(-sr * 9.0) * 0.16 + exp(-sr * 2.6) * 0.035;
		col += sun_color * bloom * horizon_vis * (1.0 + 0.8 * dusk_k);
		col = mix(col, sun_disc, inside * horizon_vis * step(-0.02, h));

		float md = dot(dir, mdir);
		// moon: soft halo (follows the lit fraction) + a disc with maria and craters; the lit part is the side that faces
		// the sun, so the phase (new / crescent / quarter / gibbous / full) comes from the angle between sun and moon.
		col += vec3(0.50, 0.58, 0.85) * pow(max(md, 0.0), 120.0) * 0.16 * moon_illum * night_k * (1.0 - overcast * 0.7);
		if (md > 0.99 && h > -0.02) {
			vec3 mx = cross(mdir, vec3(0.0, 1.0, 0.0)); // screen-right as seen from the ground
			if (dot(mx, mx) < 0.0001) {
				mx = cross(mdir, vec3(0.0, 0.0, 1.0)); // moon straight overhead: cross() with up is zero -> normalize() gave NaN = a coloured blot
			}
			mx = sg_dir(mx, vec3(1.0, 0.0, 0.0));
			vec3 my = cross(mx, mdir);                                // screen-up
			float mr = mix(0.040, 0.028, smoothstep(0.0, 0.45, h));   // the moon looks bigger low over the horizon
			vec2 muv = vec2(dot(dir, mx), dot(dir, my)) / mr;
			float rr = length(muv);
			if (rr < 1.0) {
				float nz = sqrt(max(1.0 - rr * rr, 0.0));
				vec3 L = vec3(dot(sdir, mx), dot(sdir, my), dot(sdir, mdir));
				float ndl = dot(vec3(muv, -nz), L);
				float lit = smoothstep(-0.02, 0.22, ndl);
				float maria = 0.62 + 0.38 * fbm(muv * 2.6 + vec2(5.3, 1.7));
				float crater = 0.92 + 0.08 * noise2(muv * 11.0);
				vec3 mcol = vec3(0.88, 0.88, 0.84) * maria * crater * mix(0.78, 1.0, nz) * lit;
				mcol += vec3(0.025, 0.033, 0.050) * (1.0 - lit); // earthshine on the dark part
				float edge = 1.0 - smoothstep(0.93, 1.0, rr);
				float ma = edge * mix(0.45, 1.0, night_k) * (1.0 - overcast * 0.85) * mix(0.12, 1.0, smoothstep(0.0, 0.18, ndl));
				col = mix(col, mcol * mix(1.1, 2.0, night_k), ma);
			}
		}
	}

	// real fog: the haze swallows the sun, moon, stars and clouds. Thickest at the horizon, a little thinner straight up.
	if (mist > 0.001) {
		float m_k = clamp(mist * mix(1.0, 0.82, hc) * 1.15, 0.0, 1.0);
		vec3 mc = mist_color * mix(1.0, 0.88, hc);
		col = mix(col, mc, m_k);
	}

	COLOR = sg_col(col, horizon_color, 32.0); // last line of defence: never let a NaN / inf reach the screen or the radiance map
}
