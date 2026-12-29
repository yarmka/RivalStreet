// RivalStreet - boat water simulation (C++, no libc / libm / STL so it builds for Android without the NDK).
//
// Waves : linear water-wave theory solved exactly in Fourier space every step (w^2 = g k tanh(k depth)), so a moving hull
//         makes a real Kelvin wake (diverging + transverse waves, correct wavelengths for its speed) without any painted shape.
// Hull  : the buoyancy forces of the game physics are applied to the surface as a pressure field.
// Prop  : actuator-disc momentum theory turns the thrust (N) into the speed of the jet behind the propeller.
// Foam  : surface foam + submerged bubbles, born in the jet / at the hull / where waves break, carried by the water.
// Spray : ballistic drops and mist with air drag, landing back into foam.
#pragma once

typedef decltype(sizeof(0)) rs_size;

namespace rs {

constexpr float PI = 3.14159265358979f;
constexpr float TAU = 6.28318530717959f;
constexpr float GRAV = 9.81f;
constexpr float RHO = 1025.0f;          // sea water, kg/m3
constexpr float PROP_AREA = 0.113f;     // m2, disc of a 38 cm propeller
constexpr float HULL_GAIN = 2.0f;       // the 0.5 m grid smooths the sharp pressure of a planing hull; this gives it back

static inline float fsqrt(float x) { return __builtin_sqrtf(x); }
static inline float ffloor(float x) { return __builtin_floorf(x); }
static inline float fabsf_(float x) { return __builtin_fabsf(x); }
static inline float fmin_(float a, float b) { return a < b ? a : b; }
static inline float fmax_(float a, float b) { return a > b ? a : b; }
static inline float clampf(float x, float a, float b) { return x < a ? a : (x > b ? b : x); }
static inline float lerpf(float a, float b, float t) { return a + (b - a) * t; }

static inline float fsin(float x) {
	x -= TAU * ffloor(x / TAU + 0.5f);              // -PI .. PI
	if (x > PI * 0.5f) x = PI - x;
	else if (x < -PI * 0.5f) x = -PI - x;           // -PI/2 .. PI/2
	const float x2 = x * x;
	return x * (1.0f + x2 * (-1.6666667e-1f + x2 * (8.3333333e-3f + x2 * (-1.9841270e-4f + x2 * (2.7557319e-6f - x2 * 2.5052108e-8f)))));
}
static inline float fcos(float x) { return fsin(x + PI * 0.5f); }

static inline float fexp(float x) {
	if (x < -80.0f) return 0.0f;
	if (x > 80.0f) x = 80.0f;
	const float k = ffloor(x * 1.44269504f + 0.5f);
	const float r = x - k * 0.69314718f;
	const float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * (0.0083333333f + r * 0.0013888889f)))));
	union { float f; unsigned u; } v;
	v.u = (unsigned)((int)k + 127) << 23;
	return p * v.f;
}

struct Rng {
	unsigned s = 2463534242u;
	float next() { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return (float)(s >> 8) * (1.0f / 16777216.0f); }
	float range(float a, float b) { return a + (b - a) * next(); }
	float sym(float a) { return range(-a, a); }
};

struct Vec3 { float x, y, z; };
static inline Vec3 add(Vec3 a, Vec3 b) { return { a.x + b.x, a.y + b.y, a.z + b.z }; }
static inline Vec3 sub(Vec3 a, Vec3 b) { return { a.x - b.x, a.y - b.y, a.z - b.z }; }
static inline Vec3 mul(Vec3 a, float s) { return { a.x * s, a.y * s, a.z * s }; }
static inline Vec3 cross(Vec3 a, Vec3 b) { return { a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }

static inline unsigned short to_half(float f) {
	union { float f; unsigned u; } v;
	v.f = f;
	const unsigned sign = (v.u >> 16) & 0x8000u;
	int e = (int)((v.u >> 23) & 0xffu) - 127 + 15;
	unsigned m = v.u & 0x7fffffu;
	if (e <= 0) return (unsigned short)sign;
	if (e >= 31) return (unsigned short)(sign | 0x7bffu);
	return (unsigned short)(sign | ((unsigned)e << 10) | (m >> 13));
}

// Layout of the input array of step() - must match vehicles/boat/BoatWake.gd.
enum Input {
	IN_DT, IN_STEPS,
	IN_ORIGIN = 2, IN_RIGHT = 5, IN_UP = 8, IN_BACK = 11, IN_VEL = 14, IN_ANG = 17, IN_COM = 20,
	IN_THRUST = 23, IN_PROP_IMM, IN_PROP = 25, IN_DIR = 28,
	IN_WET = 31, IN_SEA_Y, IN_DEPTH, IN_WIND_X, IN_WIND_Z,
	IN_NPTS = 36, IN_PTS = 37,          // then per hull point: x, y, z, water height, buoyancy force (N)
	PT_STRIDE = 5, MAX_PTS = 32,
};

constexpr int SPRAY_STRIDE = 20;        // MultiMesh buffer: 3x4 transform + colour + custom

struct Particle { Vec3 p, v; float age, life, size; int mist; };

struct Sim {
	typedef void *(*AllocFn)(rs_size);
	typedef void (*FreeFn)(void *);

	int n = 0, mask = 0, log2n = 0;
	float cell = 0.5f;
	int ox = 0, oz = 0;                 // world cell index of texel (0,0): the grid is world anchored
	bool fresh = true;
	float depth = 0.0f;
	float clock = 0.0f;

	float *h = nullptr, *phi = nullptr, *press = nullptr;
	float *re = nullptr, *im = nullptr, *cre = nullptr, *cim = nullptr;
	float *wc = nullptr, *wsh = nullptr, *wsp = nullptr;         // per k: cos(w dt), sin(w dt) w/g, sin(w dt) g/w
	float *foam = nullptr, *aer = nullptr, *tmp_a = nullptr, *tmp_b = nullptr;
	float *jx = nullptr, *jz = nullptr;                          // velocity of the churned water (m/s)
	float *sponge = nullptr;                                     // 1D edge window
	float *tw_re = nullptr, *tw_im = nullptr;
	int *rev = nullptr;

	// front buffers: written by publish() on the main thread only
	float *front_h = nullptr;
	float front_x = 0.0f, front_z = 0.0f;
	unsigned short *tex = nullptr;                               // n*n RGBA half: height, foam, bubbles, 1
	float *spray = nullptr;                                      // spray_cap * SPRAY_STRIDE
	int spray_live = 0;

	float *out_h = nullptr, *out_foam = nullptr, *out_aer = nullptr;   // back buffers of the last step
	Particle *parts = nullptr;
	int spray_cap = 0, live = 0;
	Rng rng;
	float bow_pen = -1.0f, slam_cool = 0.0f;
	float acc[8] = { 0 };

	AllocFn alloc_fn = nullptr;
	FreeFn free_fn = nullptr;

	template <typename T> T *make(int count) {
		T *p = (T *)alloc_fn((rs_size)count * sizeof(T));
		if (p) for (int i = 0; i < count; i++) p[i] = T{};
		return p;
	}
	template <typename T> void drop(T *&p) { if (p) free_fn(p); p = nullptr; }

	void release() {
		drop(h); drop(phi); drop(press); drop(re); drop(im); drop(cre); drop(cim); drop(wc); drop(wsh); drop(wsp);
		drop(foam); drop(aer); drop(tmp_a); drop(tmp_b); drop(jx); drop(jz); drop(sponge); drop(tw_re); drop(tw_im); drop(rev);
		drop(front_h); drop(tex); drop(spray); drop(out_h); drop(out_foam); drop(out_aer); drop(parts);
		n = 0;
	}

	bool setup(int size, float cell_m, int cap, AllocFn a, FreeFn f) {
		release();
		alloc_fn = a; free_fn = f;
		if (size < 32 || size > 512 || (size & (size - 1)) != 0 || cell_m <= 0.05f || cap < 0 || cap > 8000) return false;
		n = size; mask = n - 1; cell = cell_m; spray_cap = cap;
		log2n = 0; while ((1 << log2n) < n) log2n++;
		const int c = n * n;
		h = make<float>(c); phi = make<float>(c); press = make<float>(c);
		re = make<float>(c); im = make<float>(c); cre = make<float>(n); cim = make<float>(n);
		wc = make<float>(c); wsh = make<float>(c); wsp = make<float>(c);
		foam = make<float>(c); aer = make<float>(c); tmp_a = make<float>(c); tmp_b = make<float>(c);
		jx = make<float>(c); jz = make<float>(c); sponge = make<float>(n);
		tw_re = make<float>(n / 2); tw_im = make<float>(n / 2); rev = make<int>(n);
		front_h = make<float>(c); tex = make<unsigned short>(c * 4);
		spray = make<float>(cap * SPRAY_STRIDE + 1); out_h = make<float>(c); out_foam = make<float>(c); out_aer = make<float>(c);
		parts = make<Particle>(cap + 1);
		for (int i = 0; i < n / 2; i++) { tw_re[i] = fcos(TAU * (float)i / (float)n); tw_im[i] = fsin(TAU * (float)i / (float)n); }
		for (int i = 0; i < n; i++) {
			int r = 0;
			for (int b = 0; b < log2n; b++) r |= ((i >> b) & 1) << (log2n - 1 - b);
			rev[i] = r;
		}
		const int border = n / 8;
		for (int i = 0; i < n; i++) {
			const int e = i < n - 1 - i ? i : n - 1 - i;
			const float t = e >= border ? 1.0f : (float)e / (float)border;
			sponge[i] = 1.0f - 0.22f * (1.0f - t) * (1.0f - t);
		}
		reset();
		return true;
	}

	void reset() {
		if (n == 0) return;
		const int c = n * n;
		for (int i = 0; i < c; i++) { h[i] = phi[i] = press[i] = foam[i] = aer[i] = jx[i] = jz[i] = front_h[i] = out_h[i] = out_foam[i] = out_aer[i] = 0.0f; }
		for (int i = 0; i < spray_cap * SPRAY_STRIDE; i++) spray[i] = 0.0f;
		live = 0; spray_live = 0; fresh = true; depth = 0.0f; bow_pen = -1.0f;
	}

	// ------------------------------------------------------------------ FFT
	void fft1(float *r, float *i, float sign) const {
		for (int k = 0; k < n; k++) {
			const int j = rev[k];
			if (j > k) { float t = r[k]; r[k] = r[j]; r[j] = t; t = i[k]; i[k] = i[j]; i[j] = t; }
		}
		for (int len = 2; len <= n; len <<= 1) {
			const int half = len >> 1, step = n / len;
			for (int s = 0; s < n; s += len) {
				float *ar = r + s, *ai = i + s, *br = r + s + half, *bi = i + s + half;
				for (int k = 0; k < half; k++) {
					const float cr = tw_re[k * step], ci = tw_im[k * step] * sign;
					const float vr = br[k] * cr - bi[k] * ci, vi = br[k] * ci + bi[k] * cr;
					br[k] = ar[k] - vr; bi[k] = ai[k] - vi;
					ar[k] += vr; ai[k] += vi;
				}
			}
		}
	}

	void transpose(float *m) const {
		const int B = 16;
		for (int by = 0; by < n; by += B)
			for (int bx = by; bx < n; bx += B)
				for (int y = by; y < by + B; y++)
					for (int x = (bx == by ? y + 1 : bx); x < bx + B; x++) {
						const float t = m[y * n + x]; m[y * n + x] = m[x * n + y]; m[x * n + y] = t;
					}
	}

	void fft2(float sign) {
		for (int y = 0; y < n; y++) fft1(re + y * n, im + y * n, sign);
		transpose(re); transpose(im);
		for (int y = 0; y < n; y++) fft1(re + y * n, im + y * n, sign);
		transpose(re); transpose(im);
	}

	float wavenumber(int i) const { const int f = i <= n / 2 ? i : i - n; return TAU * (float)f / ((float)n * cell); }

	void build_dispersion(float d, float dt) {
		depth = d;
		for (int y = 0; y < n; y++)
			for (int x = 0; x < n; x++) {
				const int i = y * n + x;
				const float kx = wavenumber(x), kz = wavenumber(y);
				const float k = fsqrt(kx * kx + kz * kz);
				if (k <= 0.0f) { wc[i] = 0.0f; wsh[i] = 0.0f; wsp[i] = 0.0f; continue; }
				const float e = fexp(-2.0f * k * d);
				const float w = fsqrt(GRAV * k * ((1.0f - e) / (1.0f + e)));
				// viscosity + turbulence damps the short waves first; a touch of overall decay keeps the far wake tidy
				const float damp = fexp(-(0.018f * k * k + 0.035f) * dt);
				wc[i] = fcos(w * dt) * damp;
				wsh[i] = fsin(w * dt) * w / GRAV * damp;
				wsp[i] = fsin(w * dt) * GRAV / w * damp;
			}
	}

	// one exact step of the linear free surface: h and phi travel together as the real and imaginary part of one FFT
	void wave_step() {
		const int c = n * n;
		for (int i = 0; i < c; i++) { re[i] = h[i]; im[i] = phi[i]; }
		fft2(-1.0f);
		for (int y = 0; y < n; y++) {
			const int my = (n - y) & mask;
			for (int x = 0; x < n; x++) {
				const int i = y * n + x, j = my * n + ((n - x) & mask);
				if (j < i) continue;
				const float ar = re[i], ai = im[i], br = re[j], bi = -im[j];
				const float hr = 0.5f * (ar + br), hi = 0.5f * (ai + bi);
				const float pr = 0.5f * (ai - bi), pi = -0.5f * (ar - br);
				const float C = wc[i], Sh = wsh[i], Sp = wsp[i];
				const float nhr = C * hr + Sh * pr, nhi = C * hi + Sh * pi;
				const float npr = C * pr - Sp * hr, npi = C * pi - Sp * hi;
				re[i] = nhr - npi; im[i] = nhi + npr;
				re[j] = nhr + npi; im[j] = -nhi + npr;
			}
		}
		fft2(1.0f);
		const float inv = 1.0f / (float)c;
		for (int y = 0; y < n; y++) {
			const float sy = sponge[y];
			for (int x = 0; x < n; x++) {
				const int i = y * n + x;
				const float s = sy * sponge[x] * inv;
				h[i] = clampf(re[i] * s, -1.6f, 1.6f);
				phi[i] = clampf(im[i] * s, -12.0f, 12.0f);
			}
		}
	}

	// ------------------------------------------------------------------ grid helpers
	// Adds a gaussian blob. `total` is the integral of what is added (value * m2) when `normalised`, else the peak value.
	void splat(float *f, float wx, float wz, float sigma, float amount, bool normalised) {
		const float fx = wx / cell - (float)ox, fz = wz / cell - (float)oz;
		const float s = sigma / cell;
		const int r = (int)(s * 2.6f) + 1;
		const int cx = (int)ffloor(fx + 0.5f), cz = (int)ffloor(fz + 0.5f);
		if (cx - r < 1 || cz - r < 1 || cx + r >= n - 1 || cz + r >= n - 1) return;
		const float peak = normalised ? amount / (TAU * sigma * sigma) : amount;
		const float k = 0.5f / (s * s);
		for (int y = cz - r; y <= cz + r; y++)
			for (int x = cx - r; x <= cx + r; x++) {
				const float dx = (float)x - fx, dz = (float)y - fz;
				f[y * n + x] += peak * fexp(-(dx * dx + dz * dz) * k);
			}
	}

	float sample_grid(const float *f, float gx, float gz) const {
		gx = clampf(gx, 0.0f, (float)(n - 2)); gz = clampf(gz, 0.0f, (float)(n - 2));
		const int x = (int)gx, z = (int)gz;
		const float tx = gx - (float)x, tz = gz - (float)z;
		const float *p = f + z * n + x;
		return lerpf(lerpf(p[0], p[1], tx), lerpf(p[n], p[n + 1], tx), tz);
	}

	void scroll(float *f, int dx, int dz) {
		const int c = n * n;
		for (int y = 0; y < n; y++) {
			const int sy = y + dz;
			for (int x = 0; x < n; x++) {
				const int sx = x + dx;
				tmp_a[y * n + x] = (sx >= 0 && sy >= 0 && sx < n && sy < n) ? f[sy * n + sx] : 0.0f;
			}
		}
		for (int i = 0; i < c; i++) f[i] = tmp_a[i];
	}

	// true when the grid was (re)started: first step or the boat was moved far away
	bool recentre(Vec3 origin, Vec3 vel) {
		// the wake trails behind: keep more of the grid behind the boat than in front of it
		const float sp = fsqrt(vel.x * vel.x + vel.z * vel.z);
		const float back = sp > 1.0f ? fmin_(sp / 8.0f, 1.0f) * (float)n * cell * 0.24f : 0.0f;
		const float ux = sp > 1.0f ? vel.x / sp : 0.0f, uz = sp > 1.0f ? vel.z / sp : 0.0f;
		const int tx = (int)ffloor((origin.x - ux * back) / cell) - n / 2;
		const int tz = (int)ffloor((origin.z - uz * back) / cell) - n / 2;
		const int dx = tx - ox, dz = tz - oz;
		const int adx = dx < 0 ? -dx : dx, adz = dz < 0 ? -dz : dz;
		if (fresh || adx > n / 2 || adz > n / 2) {
			reset();
			fresh = false;
			ox = tx; oz = tz;
			return true;
		}
		if (adx < 12 && adz < 12) return false;
		scroll(h, dx, dz); scroll(phi, dx, dz); scroll(foam, dx, dz); scroll(aer, dx, dz); scroll(jx, dx, dz); scroll(jz, dx, dz);
		ox = tx; oz = tz;
		return false;
	}

	// ------------------------------------------------------------------ spray
	void emit(Vec3 p, Vec3 v, float size, float life, int mist) {
		if (live >= spray_cap) return;
		parts[live++] = { p, v, 0.0f, life, size, mist };
	}

	int take(int slot, float rate, float dt) {
		acc[slot] += rate * dt;
		const int k = (int)acc[slot];
		acc[slot] -= (float)k;
		return k;
	}

	void move_spray(float dt, float surf, Vec3 wind) {
		for (int i = 0; i < live;) {
			Particle &q = parts[i];
			q.age += dt;
			const Vec3 rel = sub(q.v, wind);
			const float sp = fsqrt(rel.x * rel.x + rel.y * rel.y + rel.z * rel.z);
			const float drag = q.mist ? 0.55f : 0.035f;
			const float keep = 1.0f / (1.0f + drag * sp * dt);
			q.v = add(wind, mul(rel, keep));
			q.v.y -= (q.mist ? 3.2f : GRAV) * dt;
			q.p = add(q.p, mul(q.v, dt));
			const bool landed = q.v.y < 0.0f && q.p.y < surf - 0.04f;
			if (landed && !q.mist) {
				splat(foam, q.p.x, q.p.z, cell * 0.7f, fmin_(q.size * 1.6f, 0.14f), false);
				splat(phi, q.p.x, q.p.z, cell * 0.9f, -fmin_(-q.v.y * q.size * 0.12f, 0.08f), false);
			}
			if (landed || q.age >= q.life) { parts[i] = parts[--live]; continue; }
			i++;
		}
	}

	// ------------------------------------------------------------------ one simulation step
	void step(const float *in, int count) {
		if (n == 0 || count < IN_PTS) return;
		const float dt = clampf(in[IN_DT], 0.008f, 0.05f);
		int steps = (int)in[IN_STEPS];
		steps = steps < 1 ? 1 : (steps > 3 ? 3 : steps);
		for (int s = 0; s < steps; s++) step_once(in, count, dt);
	}

	static Vec3 v3(const float *in, int at) { return { in[at], in[at + 1], in[at + 2] }; }

	void step_once(const float *in, int count, float dt) {
		clock += dt;
		const Vec3 org = v3(in, IN_ORIGIN), right = v3(in, IN_RIGHT), up = v3(in, IN_UP), back = v3(in, IN_BACK);
		const Vec3 vel = v3(in, IN_VEL), ang = v3(in, IN_ANG), com = v3(in, IN_COM);
		const Vec3 prop = v3(in, IN_PROP), dir = v3(in, IN_DIR);
		const float thrust = in[IN_THRUST], imm = clampf(in[IN_PROP_IMM], 0.0f, 1.0f), wet = clampf(in[IN_WET], 0.0f, 1.0f);
		const float sea_y = in[IN_SEA_Y];
		const Vec3 wind = { in[IN_WIND_X], 0.0f, in[IN_WIND_Z] };
		const float speed = fsqrt(vel.x * vel.x + vel.z * vel.z);
		int np = (int)in[IN_NPTS];
		np = np < 0 ? 0 : (np > MAX_PTS ? MAX_PTS : np);
		if (IN_PTS + np * PT_STRIDE > count) np = (count - IN_PTS) / PT_STRIDE;

		const bool started = recentre(org, vel);
		const float want_depth = clampf(in[IN_DEPTH], 0.8f, 40.0f);
		if (depth <= 0.0f || fabsf_(want_depth - depth) > depth * 0.25f) build_dispersion(want_depth, dt);

		auto world = [&](float lx, float ly, float lz) -> Vec3 { return add(org, add(mul(right, lx), add(mul(up, ly), mul(back, lz)))); };
		const Vec3 fwd = mul(back, -1.0f);

		// ---- hull pressure from the real buoyancy forces
		const int c = n * n;
		for (int i = 0; i < c; i++) press[i] = 0.0f;
		float surf = 0.0f;
		int ns = 0;
		for (int i = 0; i < np; i++) {
			const float *p = in + IN_PTS + i * PT_STRIDE;
			surf += p[3]; ns++;
			const float f = clampf(p[4], 0.0f, 9000.0f);
			if (f > 0.0f) splat(press, p[0], p[2], 0.72f, f, true);           // N/m2
		}
		surf = ns > 0 ? surf / (float)ns : sea_y;
		const float to_h = HULL_GAIN / (RHO * GRAV);
		if (started) for (int i = 0; i < c; i++) h[i] = -press[i] * to_h;     // start at rest: no spawn ripple
		const float pk = dt / RHO * HULL_GAIN;
		for (int i = 0; i < c; i++) phi[i] -= press[i] * pk;

		// ---- propeller: thrust -> jet speed (momentum theory: T = rho A (V + dv/2) dv)
		const float adv = fabsf_(vel.x * dir.x + vel.z * dir.z);
		const float t_abs = fabsf_(thrust);
		const float dv = imm > 0.0f ? fsqrt(adv * adv + 2.0f * t_abs / (RHO * PROP_AREA)) - adv : 0.0f;
		const float push_sign = thrust >= 0.0f ? 1.0f : -1.0f;
		float dlen = fsqrt(dir.x * dir.x + dir.z * dir.z);
		const Vec3 jd = dlen > 0.01f ? Vec3{ -dir.x / dlen * push_sign, 0.0f, -dir.z / dlen * push_sign } : Vec3{ back.x, 0.0f, back.z };
		const Vec3 js = { -jd.z, 0.0f, jd.x };
		if (dv > 0.5f) {
			const float reach = 1.5f + dv * 0.32f;
			const int blobs = 9;
			for (int i = 0; i < blobs; i++) {
				const float u = ((float)i + rng.next()) / (float)blobs;
				const float d = 0.3f + u * reach;
				const float spread = 0.22f + 0.16f * d;
				// two swirls turning against each other: the lane comes out streaked, not as one solid bar
				const float side = rng.sym(spread) + fsin(clock * 7.3f + (float)i) * spread * 0.55f;
				const float x = prop.x + jd.x * d + js.x * side;
				const float z = prop.z + jd.z * d + js.z * side;
				const float strength = dv * (1.0f - 0.65f * u) * imm;
				splat(phi, x, z, 0.55f, rng.sym(1.0f) * strength * 0.55f * dt, false);        // turbulent boil
				splat(h, x, z, 0.6f, (0.10f + rng.sym(0.30f)) * strength * 0.11f * dt, false);
				const float patch = rng.next();
				splat(foam, x, z, 0.26f + rng.next() * 0.34f, (strength + 0.7f * speed * (1.0f - 0.65f * u) * imm) *          // the faster the boat, the more the water is torn up
						(0.55f * patch * patch + 0.75f * (1.0f - u) * (1.0f - u)) * dt, false);
				splat(aer, x, z, 0.55f + d * 0.07f, strength * 0.62f * dt, false);
				const float a = clampf(strength * 3.0f * dt, 0.0f, 0.5f);
				const float gx = x / cell - (float)ox, gz = z / cell - (float)oz;
				const int ix = (int)ffloor(gx + 0.5f), iz = (int)ffloor(gz + 0.5f);
				for (int yy = iz - 2; yy <= iz + 2; yy++)
					for (int xx = ix - 2; xx <= ix + 2; xx++) {
						if (xx < 0 || yy < 0 || xx >= n || yy >= n) continue;
						const int k = yy * n + xx;
						const float swirl = fsin(clock * 5.1f + (float)(i * 2)) * dv * 0.16f;
						const float out = (side >= 0.0f ? 1.0f : -1.0f) * dv * 0.11f + swirl;      // the jet opens out as it slows
						jx[k] = lerpf(jx[k], jd.x * dv * 0.34f + js.x * out, a);
						jz[k] = lerpf(jz[k], jd.z * dv * 0.34f + js.z * out, a);
					}
			}
		}

		// ---- hull moving through the water: foam along the waterline
		if (wet > 0.05f && speed > 1.2f) {
			const float amt = clampf((speed - 1.2f) / 9.0f, 0.0f, 1.0f) * dt;
			for (int i = 0; i < 7; i++) {
				const float lz = -3.2f + (float)i * 1.15f;
				const float half = lz < -1.5f ? lerpf(0.35f, 1.15f, (lz + 3.2f) / 1.7f) : 1.28f;
				for (int s = -1; s <= 1; s += 2) {
					const Vec3 p = world((float)s * (half + 0.12f), 0.3f, lz + rng.sym(0.55f));
					splat(foam, p.x, p.z, 0.34f, amt * (i < 3 ? 1.8f : 1.0f) * rng.range(0.4f, 1.3f), false);
					splat(aer, p.x, p.z, 0.6f, amt * 0.8f, false);
				}
			}
			const Vec3 t = world(rng.sym(0.8f), 0.2f, 4.0f);
			splat(foam, t.x, t.z, 0.6f, amt * 1.5f, false);
			splat(aer, t.x, t.z, 0.9f, amt * 2.0f, false);
		}

		wave_step();

		// ---- foam and bubbles ride the water, spread, and die
		const float inv_cell = 1.0f / cell;
		for (int y = 0; y < n; y++)
			for (int x = 0; x < n; x++) {
				const int i = y * n + x;
				float ux = jx[i], uz = jz[i];
				if (x > 0 && y > 0 && x < n - 1 && y < n - 1) {
					ux += clampf((phi[i + 1] - phi[i - 1]) * 0.5f * inv_cell, -2.5f, 2.5f);
					uz += clampf((phi[i + n] - phi[i - n]) * 0.5f * inv_cell, -2.5f, 2.5f);
				}
				if (fabsf_(ux) + fabsf_(uz) > 0.03f) {
					const float gx = (float)x - ux * dt * inv_cell, gz = (float)y - uz * dt * inv_cell;
					tmp_a[i] = sample_grid(foam, gx, gz);
					tmp_b[i] = sample_grid(aer, gx, gz);
				} else {
					tmp_a[i] = foam[i];
					tmp_b[i] = aer[i];
				}
			}
		const float decay_f = fexp(-dt / 5.0f), decay_a = fexp(-dt / 12.0f), decay_j = fexp(-dt / 1.6f);
		const float dif_f = fmin_(0.05f * dt * inv_cell * inv_cell, 0.2f), dif_a = fmin_(0.55f * dt * inv_cell * inv_cell, 0.22f);
		for (int y = 0; y < n; y++) {
			const float sy = sponge[y];
			for (int x = 0; x < n; x++) {
				const int i = y * n + x;
				float f = tmp_a[i], a = tmp_b[i];
				const float s = sy * sponge[x];
				if (x > 0 && y > 0 && x < n - 1 && y < n - 1) {
					f += dif_f * (tmp_a[i - 1] + tmp_a[i + 1] + tmp_a[i - n] + tmp_a[i + n] - 4.0f * f);
					a += dif_a * (tmp_b[i - 1] + tmp_b[i + 1] + tmp_b[i - n] + tmp_b[i + n] - 4.0f * a);
					const float sx = (h[i + 1] - h[i - 1]) * 0.5f * inv_cell, sz = (h[i + n] - h[i - n]) * 0.5f * inv_cell;
					const float steep = sx * sx + sz * sz;
					if (steep > 0.06f) f += fmin_(steep - 0.06f, 0.4f) * 5.0f * dt;          // breaking crest
				}
				foam[i] = clampf(f * decay_f * s - 0.012f * dt, 0.0f, 1.0f);
				aer[i] = clampf(a * decay_a * s - 0.006f * dt, 0.0f, 1.25f);
				jx[i] *= decay_j * s;
				jz[i] *= decay_j * s;
			}
		}

		// ---- spray
		move_spray(dt, surf, wind);
		// sheets thrown off both chines by a hull running fast
		if (wet > 0.04f && speed > 4.0f) {
			const float v = speed - 4.0f;
			for (int s = -1; s <= 1; s += 2) {
				const int k = take(s < 0 ? 0 : 1, fmin_(v * 75.0f, 620.0f) * fmin_(wet * 2.5f, 1.0f), dt);
				for (int i = 0; i < k; i++) {
					const float along = rng.next();
					const float lz = -2.7f + along * along * 3.4f;
					const float half = lz < -1.5f ? lerpf(0.55f, 1.2f, (lz + 2.7f) / 1.2f) : 1.3f;
					Vec3 p = world((float)s * half, 0.25f, lz);
					if (p.y - surf > 0.75f) continue;                                          // the chine is out of the water
					p.y = fmax_(p.y, surf + 0.03f);
					const Vec3 out = mul(right, (float)s);
					Vec3 sv = add(mul(vel, rng.range(0.45f, 0.72f)), mul(out, speed * rng.range(0.16f, 0.40f)));
					sv.y = speed * rng.range(0.07f, 0.27f) * (1.0f - 0.45f * along);
					sv = add(sv, { rng.sym(0.6f), rng.sym(0.4f), rng.sym(0.6f) });
					const bool mist = rng.next() < 0.07f;
					emit(add(p, { rng.sym(0.12f), rng.sym(0.08f), rng.sym(0.12f) }), sv,
							mist ? rng.range(0.28f, 0.62f) : rng.range(0.025f, 0.075f), mist ? rng.range(0.5f, 1.2f) : rng.range(0.5f, 1.4f), mist ? 1 : 0);
				}
			}
		}
		// water torn up by the propeller (rooster tail): strongest when the drive runs near the surface
		if (dv > 1.0f) {
			const float prop_depth = surf - prop.y;
			const float near_surface = clampf(1.15f - fmax_(prop_depth, 0.0f) * 1.3f, 0.15f, 1.0f);
			const int k = take(2, dv * 75.0f * near_surface * imm, dt);
			for (int i = 0; i < k; i++) {
				const float d = rng.range(0.25f, 1.4f);
				Vec3 p = { prop.x + jd.x * d + js.x * rng.sym(0.3f), surf + rng.range(0.0f, 0.2f), prop.z + jd.z * d + js.z * rng.sym(0.3f) };
				const float fast = clampf(speed / 10.0f, 0.0f, 1.0f);
				Vec3 sv = add(mul(vel, 0.4f), mul(jd, dv * rng.range(0.10f, 0.34f)));
				sv.y = (1.0f + dv * rng.range(0.10f, 0.36f) * (0.45f + 0.55f * fast)) * near_surface;
				sv = add(sv, add(mul(js, rng.sym(0.9f)), { rng.sym(0.35f), rng.sym(0.6f), rng.sym(0.35f) }));
				const bool mist = rng.next() < 0.08f;
				emit(p, sv, mist ? rng.range(0.35f, 0.8f) : rng.range(0.028f, 0.085f), rng.range(0.55f, 1.5f), mist ? 1 : 0);
			}
		}
		// the bow slamming down onto the water
		{
			const Vec3 nose = world(0.0f, 0.35f, -3.1f);
			const Vec3 pv = add(vel, cross(ang, sub(nose, com)));
			const float pen = surf - nose.y;
			slam_cool -= dt;
			if (pen > 0.0f && bow_pen <= 0.0f && slam_cool <= 0.0f && pv.y < -0.9f && speed > 2.0f) {
				slam_cool = 0.45f;
				const float hit = fmin_(-pv.y + speed * 0.12f, 6.0f);
				const int k = (int)fmin_(hit * hit * 20.0f, 520.0f);
				for (int i = 0; i < k; i++) {
					const float s = (i & 1) ? 1.0f : -1.0f;
					const float lz = rng.range(-3.4f, -1.8f);
					Vec3 p = world(s * rng.range(0.25f, 1.0f), 0.3f, lz);
					p.y = surf + 0.05f;
					Vec3 sv = add(mul(vel, rng.range(0.5f, 0.95f)), add(mul(right, s * hit * rng.range(0.25f, 1.0f)), mul(fwd, rng.sym(1.2f))));
					sv.y = hit * rng.range(0.3f, 1.15f);
					const bool mist = i % 11 == 0;
					emit(p, sv, mist ? rng.range(0.45f, 1.0f) : rng.range(0.03f, 0.10f), rng.range(0.6f, 1.6f), mist ? 1 : 0);
				}
				for (int s = -1; s <= 1; s += 2) {
					const Vec3 p = world((float)s * 1.1f, 0.3f, -2.4f);
					splat(foam, p.x, p.z, 0.8f, fmin_(hit * 0.2f, 0.9f), false);
					splat(phi, p.x, p.z, 0.8f, hit * 0.22f, false);
				}
			}
			bow_pen = pen;
		}

		// ---- what is drawn: at rest the hull's own dent is inside the hull, so it is taken out (radiated waves stay)
		const float moving = clampf(speed / 4.0f, 0.0f, 1.0f);
		const float unpress = (1.0f - moving) * to_h;
		for (int i = 0; i < c; i++) { out_h[i] = h[i] + press[i] * unpress; out_foam[i] = foam[i]; out_aer[i] = aer[i]; }
		mask_hull(org, right, back);
	}

	// no water and no foam inside the boat
	void mask_hull(Vec3 org, Vec3 right, Vec3 back) {
		const float rl = fsqrt(right.x * right.x + right.z * right.z), bl = fsqrt(back.x * back.x + back.z * back.z);
		if (rl < 0.2f || bl < 0.2f) return;
		const int r = (int)(4.5f / cell) + 1;
		const int cx = (int)(org.x / cell) - ox, cz = (int)(org.z / cell) - oz;
		for (int y = cz - r; y <= cz + r; y++)
			for (int x = cx - r; x <= cx + r; x++) {
				if (x < 0 || y < 0 || x >= n || y >= n) continue;
				const float dx = (float)(x + ox) * cell - org.x, dz = (float)(y + oz) * cell - org.z;
				const float lx = (dx * right.x + dz * right.z) / rl, lz = (dx * back.x + dz * back.z) / bl;
				const float half = lz < -1.5f ? lerpf(0.15f, 1.05f, clampf((lz + 3.5f) / 2.0f, 0.0f, 1.0f)) : 1.05f;
				if (fabsf_(lx) < half && lz > -3.5f && lz < 3.5f) {
					const int i = y * n + x;
					out_h[i] = fmin_(out_h[i], 0.02f);
					out_foam[i] = 0.0f;
				}
			}
	}

	// ------------------------------------------------------------------ main thread only
	void publish() {
		if (n == 0) return;
		const int c = n * n;
		front_x = (float)ox * cell;
		front_z = (float)oz * cell;
		const unsigned short one = to_half(1.0f);
		for (int i = 0; i < c; i++) {
			front_h[i] = out_h[i];
			tex[i * 4 + 0] = to_half(out_h[i]);
			tex[i * 4 + 1] = to_half(fmin_(out_foam[i], 1.0f));
			tex[i * 4 + 2] = to_half(fmin_(out_aer[i], 1.0f));
			tex[i * 4 + 3] = one;
		}
		spray_live = live;
		for (int i = 0; i < live; i++) {
			const Particle &q = parts[i];
			float *o = spray + i * SPRAY_STRIDE;
			// position in the instance transform (full precision on phones), velocity in the colour, the rest in custom
			o[0] = 1.0f; o[1] = 0.0f; o[2] = 0.0f; o[3] = q.p.x;
			o[4] = 0.0f; o[5] = 1.0f; o[6] = 0.0f; o[7] = q.p.y;
			o[8] = 0.0f; o[9] = 0.0f; o[10] = 1.0f; o[11] = q.p.z;
			o[12] = q.v.x; o[13] = q.v.y; o[14] = q.v.z; o[15] = 1.0f;
			o[16] = q.age / q.life; o[17] = (float)q.mist; o[18] = q.size; o[19] = q.life;
		}
		for (int i = live * SPRAY_STRIDE; i < spray_cap * SPRAY_STRIDE; i++) spray[i] = 0.0f;
	}

	float height(float wx, float wz) const {
		if (n == 0) return 0.0f;
		// texel centres: texel i covers world (front + i * cell), the same mapping as the shader
		const float gx = (wx - front_x) / cell, gz = (wz - front_z) / cell;
		if (!(gx >= 0.0f && gz >= 0.0f && gx <= (float)(n - 2) && gz <= (float)(n - 2))) return 0.0f;
		return sample_grid(front_h, gx, gz);
	}
};

} // namespace rs
