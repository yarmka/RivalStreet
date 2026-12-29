class_name PoliceLod
extends Node
## Police LOD (light cops): only the FULL_MAX nearest cops in view keep the heavy Player body (skeleton, animation tree, modifiers, weapon,
## footsteps). Every other cop in view is drawn as a tiny mannequin (about 60 triangles, no skeleton, no animation): ONE draw call for all
## patrol cops and ONE for all SWAT. His real body stays hidden and asleep (PoliceCop.set_light), so bullets, hit boxes, shooting and AI are unchanged.
## assign() = who is full / light (called from PoliceDirector._cull_tick, 5 times a second); sync() = places the mannequins (every frame).

const FULL_MAX: int = 3            # heavy bodies in view at once (at least 2 when the game lags)
const FULL_DIST: float = 24.0      # m: a heavy body only this close to the camera ...
const FULL_KEEP: float = 8.0       # ... and a cop that is already heavy keeps it this much longer (no flicker at the border)
const MAX_LIGHT: int = 48
const NEAR_FULL: float = 16.0      # m: a cop in view this close to the camera is ALWAYS the full body (never the simple mannequin) ...
const NEAR_FULL_MAX: int = 6       # ... up to this many at once

const SWAT_SHIRT := Color(0.05, 0.05, 0.06)

var _mm_patrol: MultiMesh
var _mm_swat: MultiMesh
var _t: float = 0.0


func _ready() -> void:
	_mm_patrol = _make(_build(PoliceOutfit.BLUE, PoliceOutfit.BLACK, PoliceOutfit.SKIN))
	_mm_swat = _make(_build(SWAT_SHIRT, SWAT_SHIRT, Color(0.12, 0.12, 0.13)))


func _make(mesh: ArrayMesh) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = MAX_LIGHT
	mm.visible_instance_count = 0
	mm.custom_aabb = AABB(Vector3(-6000.0, -1000.0, -6000.0), Vector3(12000.0, 2000.0, 12000.0))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.top_level = true
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mm


## Decides who is heavy (light = false) and who is a mannequin (light = true). Cops off screen are always light (nothing is drawn for them).
func assign(cops: Array, cam: Camera3D, scale: float) -> void:
	if cam == null:
		return
	var cp: Vector3 = cam.global_position
	var seen: Array = []
	for c in cops:
		if not is_instance_valid(c) or not c.alive or c.parked:
			continue
		if c.exiting or c.mount_car != null:
			c.set_light(false)
			continue
		if c._offscreen:
			c.set_light(true)
			continue
		seen.append([c.global_position.distance_to(cp), c])
	seen.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var slots: int = maxi(3, int(round(float(FULL_MAX) * clampf(scale, 0.0, 1.0))))
	var i: int = 0
	var near: int = 0
	for e in seen:
		var c: PoliceCop = e[1]
		var d: float = float(e[0])
		var keep: float = FULL_KEEP if not c._light else 0.0
		# heavy body: always when very close, otherwise only the few nearest inside FULL_DIST; everyone else is a mannequin
		var full: bool = (d < NEAR_FULL and near < NEAR_FULL_MAX) or (i < slots and d < FULL_DIST + keep)
		if full and d < NEAR_FULL:
			near += 1
		c.set_light(not full)
		i += 1


## Every frame: the mannequins of all light cops that are in view.
func sync(cops: Array, delta: float) -> void:
	_t += delta
	var np: int = 0
	var ns: int = 0
	for c in cops:
		if not is_instance_valid(c) or not c.draws_light():
			continue
		var xf: Transform3D = c.light_xform(_t)
		if c.swat:
			if ns < MAX_LIGHT:
				_mm_swat.set_instance_transform(ns, xf)
				ns += 1
		elif np < MAX_LIGHT:
			_mm_patrol.set_instance_transform(np, xf)
			np += 1
	_mm_patrol.visible_instance_count = np
	_mm_swat.visible_instance_count = ns


# ───────────── the mannequin (built once, shared) ─────────────

static func _build(shirt: Color, pants: Color, skin: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.19, 0.0, -0.10), Vector3(-0.02, 0.88, 0.10), pants)    # legs
	_box(st, Vector3(0.02, 0.0, -0.10), Vector3(0.19, 0.88, 0.10), pants)
	_box(st, Vector3(-0.22, 0.88, -0.12), Vector3(0.22, 1.50, 0.12), shirt)    # torso
	_box(st, Vector3(-0.33, 0.98, -0.07), Vector3(-0.22, 1.48, 0.07), shirt)   # arms
	_box(st, Vector3(0.22, 0.98, -0.07), Vector3(0.33, 1.48, 0.07), shirt)
	_box(st, Vector3(-0.33, 0.86, -0.07), Vector3(-0.22, 0.98, 0.07), skin)    # hands
	_box(st, Vector3(0.22, 0.86, -0.07), Vector3(0.33, 0.98, 0.07), skin)
	_box(st, Vector3(-0.10, 1.52, -0.10), Vector3(0.10, 1.76, 0.10), skin)     # head
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	return mesh


static func _box(st: SurfaceTool, mn: Vector3, mx: Vector3, col: Color) -> void:
	var x0: float = mn.x
	var y0: float = mn.y
	var z0: float = mn.z
	var x1: float = mx.x
	var y1: float = mx.y
	var z1: float = mx.z
	var faces: Array = [
		[Vector3.RIGHT, [Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x1, y0, z1)]],
		[Vector3.LEFT, [Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x0, y1, z0), Vector3(x0, y0, z0)]],
		[Vector3.UP, [Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0)]],
		[Vector3.BACK, [Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3(x0, y0, z1)]],
		[Vector3.FORWARD, [Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y0, z0)]],
	]
	for f in faces:
		var n: Vector3 = f[0]
		var v: Array = f[1]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(n)
			st.add_vertex(v[k])
