// GDExtension binding of rs_water_sim.h -> class "RSWakeSim" (RefCounted).
// Uses the raw C interface of Godot (godot/core/extension/gdextension_interface.json), only the few calls declared below,
// and no libc: it cross compiles to Android arm64 with plain clang (see build.sh).
#include "rs_water_sim.h"

extern "C" {
void *memcpy(void *d, const void *s, rs_size n) { char *a = (char *)d; const char *b = (const char *)s; while (n--) *a++ = *b++; return d; }
void *memmove(void *d, const void *s, rs_size n) {
	char *a = (char *)d; const char *b = (const char *)s;
	if (a < b) { while (n--) *a++ = *b++; } else { a += n; b += n; while (n--) *--a = *--b; }
	return d;
}
void *memset(void *d, int c, rs_size n) { char *a = (char *)d; while (n--) *a++ = (char)c; return d; }
}

// ---------------------------------------------------------------- the part of the Godot C interface that is used
typedef void *ObjectPtr;
typedef void *StringNamePtr;
typedef void *TypePtr;
typedef void *VariantPtr;
typedef long long GdInt;
typedef unsigned char GdBool;
typedef void (*InterfaceFn)();
typedef InterfaceFn (*GetProcAddress)(const char *);

enum { T_NIL = 0, T_BOOL = 1, T_INT = 2, T_FLOAT = 3, T_PACKED_BYTE = 29, T_PACKED_FLOAT32 = 32 };

struct CallError { int error; int argument; int expected; };
struct PropertyInfo { int type; StringNamePtr name; StringNamePtr class_name; unsigned hint; void *hint_string; unsigned usage; };
struct MethodInfo {
	StringNamePtr name;
	void *userdata;
	void (*call)(void *, void *, const VariantPtr *, GdInt, VariantPtr, CallError *);
	void (*ptrcall)(void *, void *, const TypePtr *, TypePtr);
	unsigned flags;
	GdBool has_return;
	PropertyInfo *return_info;
	int return_meta;
	unsigned argc;
	PropertyInfo *args_info;
	int *args_meta;
	unsigned default_argc;
	VariantPtr *default_args;
};
struct ClassInfo4 {
	GdBool is_virtual, is_abstract, is_exposed, is_runtime;
	const void *icon_path;
	void *set, *get, *get_list, *free_list, *can_revert, *get_revert, *validate, *notification, *to_string, *reference, *unreference;
	ObjectPtr (*create)(void *, GdBool);
	void (*destroy)(void *, void *);
	void *recreate, *get_virtual, *get_virtual_data, *call_virtual;
	void *userdata;
};
struct Init {
	int minimum_level;
	void *userdata;
	void (*initialize)(void *, int);
	void (*deinitialize)(void *, int);
};

typedef void (*PtrConstructor)(TypePtr, const TypePtr *);
typedef void (*PtrDestructor)(TypePtr);
typedef void (*PtrMethod)(TypePtr, const TypePtr *, TypePtr, int);
typedef void (*FromTypeFn)(VariantPtr, TypePtr);
typedef void (*ToTypeFn)(TypePtr, VariantPtr);

static void (*gd_sname)(void *, const char *, GdBool);
static void (*gd_string)(void *, const char *);
static void (*gd_register_class)(void *, StringNamePtr, StringNamePtr, const ClassInfo4 *);
static void (*gd_register_method)(void *, StringNamePtr, const MethodInfo *);
static ObjectPtr (*gd_construct)(StringNamePtr);
static void (*gd_set_instance)(ObjectPtr, StringNamePtr, void *);
static void *(*gd_alloc)(rs_size);
static void (*gd_free)(void *);
static FromTypeFn (*gd_from_type)(int);
static ToTypeFn (*gd_to_type)(int);
static PtrConstructor (*gd_ctor)(int, int);
static PtrDestructor (*gd_dtor)(int);
static PtrMethod (*gd_method)(int, StringNamePtr, GdInt);
static unsigned char *(*gd_bytes)(TypePtr, GdInt);
static float *(*gd_floats)(TypePtr, GdInt);
static const float *(*gd_floats_const)(const void *, GdInt);
static int (*gd_variant_type)(const void *);

static void *g_library;
static void *sn_class, *sn_parent, *sn_empty;     // StringName = one pointer
static void *s_empty;                             // String = one pointer
static FromTypeFn v_from_int, v_from_float, v_from_bytes, v_from_floats;
static ToTypeFn v_to_int, v_to_float, v_to_floats;

struct alignas(8) Packed { unsigned char opaque[16]; };   // PackedXArray on 64 bit

struct Instance {
	rs::Sim sim;
	Packed field, spray;
};

static void packed_new(Packed *p, int type) { gd_ctor(type, 0)(p, nullptr); }
static void packed_free(Packed *p, int type) { gd_dtor(type)(p); }
static void packed_resize(Packed *p, int type, GdInt size) {
	void *sn = nullptr;
	gd_sname(&sn, "resize", 0);
	PtrMethod resize = gd_method(type, &sn, 848867239);
	GdInt result = 0;
	const TypePtr args[1] = { &size };
	if (resize) resize(p, args, &result, 1);
	gd_dtor(21 /* StringName */)(&sn);
}

// ---------------------------------------------------------------- methods
enum Method { M_SETUP, M_STEP, M_PUBLISH, M_FIELD, M_SPRAY, M_SPRAY_COUNT, M_ORIGIN_X, M_ORIGIN_Z, M_HEIGHT, M_RESET, M_COUNT };

struct Def { const char *name; int ret; int argc; int args[3]; const char *arg_names[3]; };
static const Def DEFS[M_COUNT] = {
	{ "setup", T_INT, 3, { T_INT, T_FLOAT, T_INT }, { "size", "cell", "spray_cap" } },
	{ "step", T_NIL, 1, { T_PACKED_FLOAT32 }, { "input" } },
	{ "publish", T_NIL, 0, {}, {} },
	{ "field", T_PACKED_BYTE, 0, {}, {} },
	{ "spray", T_PACKED_FLOAT32, 0, {}, {} },
	{ "spray_count", T_INT, 0, {}, {} },
	{ "origin_x", T_FLOAT, 0, {}, {} },
	{ "origin_z", T_FLOAT, 0, {}, {} },
	{ "height", T_FLOAT, 2, { T_FLOAT, T_FLOAT }, { "x", "z" } },
	{ "reset", T_NIL, 0, {}, {} },
};

static int do_setup(Instance *in, GdInt size, double cell, GdInt cap) {
	if (!in->sim.setup((int)size, (float)cell, (int)cap, gd_alloc, gd_free)) return 0;
	const int bytes = (int)size * (int)size * 8;
	const int floats = (int)cap * rs::SPRAY_STRIDE;
	packed_resize(&in->field, T_PACKED_BYTE, bytes);
	packed_resize(&in->spray, T_PACKED_FLOAT32, floats);
	return 1;
}

static void do_step(Instance *in, const void *array, int count_hint) {
	// the array holds its own length in front: BoatWake.gd builds it with exactly IN_PTS + points * PT_STRIDE floats
	(void)count_hint;
	const float *data = gd_floats_const(array, 0);
	if (!data) return;
	const int np = (int)data[rs::IN_NPTS];
	if (np < 0 || np > rs::MAX_PTS) return;
	in->sim.step(data, rs::IN_PTS + np * rs::PT_STRIDE);
}

static void do_publish(Instance *in) {
	rs::Sim &s = in->sim;
	if (s.n == 0) return;
	s.publish();
	unsigned char *b = gd_bytes(&in->field, 0);
	if (b) memcpy(b, s.tex, (rs_size)s.n * s.n * 8);
	if (s.spray_cap > 0) {
		float *f = gd_floats(&in->spray, 0);
		if (f) memcpy(f, s.spray, (rs_size)s.spray_cap * rs::SPRAY_STRIDE * sizeof(float));
	}
}

static double scalar_float(Instance *in, int m, double a, double b) {
	if (m == M_ORIGIN_X) return in->sim.front_x;
	if (m == M_ORIGIN_Z) return in->sim.front_z;
	return in->sim.height((float)a, (float)b);
}

static void ptrcall(void *userdata, void *instance, const TypePtr *args, TypePtr ret) {
	const int m = (int)(rs_size)userdata;
	Instance *in = (Instance *)instance;
	switch (m) {
		case M_SETUP: *(GdInt *)ret = do_setup(in, *(const GdInt *)args[0], *(const double *)args[1], *(const GdInt *)args[2]); break;
		case M_STEP: do_step(in, args[0], 0); break;
		case M_PUBLISH: do_publish(in); break;
		case M_FIELD: case M_SPRAY: {
			const int type = m == M_FIELD ? T_PACKED_BYTE : T_PACKED_FLOAT32;
			const TypePtr src[1] = { m == M_FIELD ? (TypePtr)&in->field : (TypePtr)&in->spray };
			gd_dtor(type)(ret);
			gd_ctor(type, 1)(ret, src);
		} break;
		case M_SPRAY_COUNT: *(GdInt *)ret = in->sim.spray_live; break;
		case M_ORIGIN_X: case M_ORIGIN_Z: *(double *)ret = scalar_float(in, m, 0, 0); break;
		case M_HEIGHT: *(double *)ret = scalar_float(in, m, *(const double *)args[0], *(const double *)args[1]); break;
		case M_RESET: in->sim.reset(); break;
	}
}

static bool read_float(const VariantPtr v, double *out) {
	const int t = gd_variant_type(v);
	if (t == T_FLOAT) { v_to_float(out, v); return true; }
	if (t == T_INT) { GdInt i = 0; v_to_int(&i, v); *out = (double)i; return true; }
	return false;
}

static void call(void *userdata, void *instance, const VariantPtr *args, GdInt argc, VariantPtr ret, CallError *error) {
	const int m = (int)(rs_size)userdata;
	Instance *in = (Instance *)instance;
	const Def &d = DEFS[m];
	if (argc != d.argc) {
		error->error = argc < d.argc ? 4 /* too few */ : 3 /* too many */;
		error->expected = d.argc;
		return;
	}
	for (int i = 0; i < d.argc; i++) {
		const int t = gd_variant_type(args[i]);
		if (t != d.args[i] && !(d.args[i] == T_FLOAT && t == T_INT)) {
			error->error = 2;   // invalid argument
			error->argument = i;
			error->expected = d.args[i];
			return;
		}
	}
	error->error = 0;
	switch (m) {
		case M_SETUP: {
			GdInt size = 0, cap = 0; double cell = 0;
			v_to_int(&size, args[0]); read_float(args[1], &cell); v_to_int(&cap, args[2]);
			GdInt r = do_setup(in, size, cell, cap);
			v_from_int(ret, &r);
		} break;
		case M_STEP: {
			Packed tmp;
			v_to_floats(&tmp, args[0]);
			do_step(in, &tmp, 0);
			packed_free(&tmp, T_PACKED_FLOAT32);
		} break;
		case M_PUBLISH: do_publish(in); break;
		case M_FIELD: v_from_bytes(ret, &in->field); break;
		case M_SPRAY: v_from_floats(ret, &in->spray); break;
		case M_SPRAY_COUNT: { GdInt r = in->sim.spray_live; v_from_int(ret, &r); } break;
		case M_ORIGIN_X: case M_ORIGIN_Z: { double r = scalar_float(in, m, 0, 0); v_from_float(ret, &r); } break;
		case M_HEIGHT: {
			double x = 0, z = 0;
			read_float(args[0], &x); read_float(args[1], &z);
			double r = scalar_float(in, m, x, z);
			v_from_float(ret, &r);
		} break;
		case M_RESET: in->sim.reset(); break;
	}
}

// ---------------------------------------------------------------- class
static ObjectPtr create_instance(void *, GdBool) {
	ObjectPtr obj = gd_construct(&sn_parent);
	Instance *in = (Instance *)gd_alloc(sizeof(Instance));
	memset(in, 0, sizeof(Instance));
	in->sim = rs::Sim();
	packed_new(&in->field, T_PACKED_BYTE);
	packed_new(&in->spray, T_PACKED_FLOAT32);
	gd_set_instance(obj, &sn_class, in);
	return obj;
}

static void free_instance(void *, void *instance) {
	Instance *in = (Instance *)instance;
	if (!in) return;
	in->sim.release();
	packed_free(&in->field, T_PACKED_BYTE);
	packed_free(&in->spray, T_PACKED_FLOAT32);
	gd_free(in);
}

static void property(PropertyInfo *p, int type, const char *name, void **storage) {
	gd_sname(storage, name, 0);
	p->type = type;
	p->name = storage;
	p->class_name = &sn_empty;
	p->hint = 0;
	p->hint_string = &s_empty;
	p->usage = 6;   // default
}

static void initialize(void *, int level) {
	if (level != 2 /* scene */) return;
	gd_sname(&sn_class, "RSWakeSim", 0);
	gd_sname(&sn_parent, "RefCounted", 0);
	gd_sname(&sn_empty, "", 0);
	gd_string(&s_empty, "");
	ClassInfo4 info;
	memset(&info, 0, sizeof(info));
	info.is_exposed = 1;
	info.create = create_instance;
	info.destroy = free_instance;
	gd_register_class(g_library, &sn_class, &sn_parent, &info);
	for (int m = 0; m < M_COUNT; m++) {
		const Def &d = DEFS[m];
		void *names[5] = {};
		PropertyInfo ret_info, arg_info[3];
		int meta[3] = { 0, 0, 0 };
		MethodInfo mi;
		memset(&mi, 0, sizeof(mi));
		gd_sname(&names[0], d.name, 0);
		mi.name = &names[0];
		mi.userdata = (void *)(rs_size)m;
		mi.call = call;
		mi.ptrcall = ptrcall;
		mi.flags = 1;
		mi.has_return = d.ret != T_NIL;
		if (mi.has_return) {
			property(&ret_info, d.ret, "", &names[1]);
			mi.return_info = &ret_info;
		}
		mi.argc = (unsigned)d.argc;
		for (int i = 0; i < d.argc; i++) property(&arg_info[i], d.args[i], d.arg_names[i], &names[2 + i]);
		if (d.argc > 0) { mi.args_info = arg_info; mi.args_meta = meta; }
		gd_register_method(g_library, &sn_class, &mi);
		for (int i = 0; i < 5; i++) if (i == 0 || (i == 1 && mi.has_return) || (i >= 2 && i - 2 < d.argc)) gd_dtor(21)(&names[i]);
	}
}

static void deinitialize(void *, int) {}

#define LOAD(var, name) var = (decltype(var))get(name); if (!var) return 0;

extern "C" __attribute__((visibility("default"))) GdBool rs_water_init(GetProcAddress get, void *library, Init *out) {
	g_library = library;
	LOAD(gd_sname, "string_name_new_with_latin1_chars")
	LOAD(gd_string, "string_new_with_utf8_chars")
	LOAD(gd_register_class, "classdb_register_extension_class4")
	LOAD(gd_register_method, "classdb_register_extension_class_method")
	LOAD(gd_construct, "classdb_construct_object2")
	LOAD(gd_set_instance, "object_set_instance")
	LOAD(gd_alloc, "mem_alloc")
	LOAD(gd_free, "mem_free")
	LOAD(gd_from_type, "get_variant_from_type_constructor")
	LOAD(gd_to_type, "get_variant_to_type_constructor")
	LOAD(gd_ctor, "variant_get_ptr_constructor")
	LOAD(gd_dtor, "variant_get_ptr_destructor")
	LOAD(gd_method, "variant_get_ptr_builtin_method")
	LOAD(gd_bytes, "packed_byte_array_operator_index")
	LOAD(gd_floats, "packed_float32_array_operator_index")
	LOAD(gd_floats_const, "packed_float32_array_operator_index_const")
	LOAD(gd_variant_type, "variant_get_type")
	v_from_int = gd_from_type(T_INT);
	v_from_float = gd_from_type(T_FLOAT);
	v_from_bytes = gd_from_type(T_PACKED_BYTE);
	v_from_floats = gd_from_type(T_PACKED_FLOAT32);
	v_to_int = gd_to_type(T_INT);
	v_to_float = gd_to_type(T_FLOAT);
	v_to_floats = gd_to_type(T_PACKED_FLOAT32);
	out->minimum_level = 2;
	out->userdata = nullptr;
	out->initialize = initialize;
	out->deinitialize = deinitialize;
	return 1;
}
