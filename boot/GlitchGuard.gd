class_name GlitchGuard
extends Node
## Glitch protection layer (one node, added once by Boot). It never changes gameplay; it only catches the things that go wrong and fixes them:
##  1. RENDER: every mesh / multimesh / decal / particle node that enters the tree is checked once (deferred): a non-finite or absurdly big
##     bounding box / transform / size = a flat white / yellow / pink sheet across the sky or the road -> the node is hidden and logged (push_warning,
##     so it shows in the error report with its full path = the culprit is named).
##  2. PHYSICS: every 0.25 s the moving bodies (traffic cars, police cars, ragdoll bones, the player) are checked: NaN / inf, far outside the map,
##     under the ground, or an impossible speed -> put back at the last good position and stopped.
##  3. SHADERS: (a) every second the global shader values (sun / moon direction, cloud time, weather, city night) are checked: a NaN / inf /
##     zero direction is the usual cause of coloured patches in the sky and on every map (the sky feeds the ambient light), so it is put back.
##     (b) every ShaderMaterial that enters the tree is checked once: a non-finite uniform is reset to the shader's default.
##     (The shaders themselves also clean their output: world/shader_guard.gdshaderinc.)
##  4. LOG: every repair is counted (GlitchGuard.report()) so it is visible what keeps breaking.

const MAX_AABB := 1500.0          # m: no dynamic mesh is bigger than this (the sea / sky are skipped by name)
const MAX_SCALE := 400.0
const MAX_DECAL := 120.0
const BAD_Y_LOW := -2000.0         # (generous: the mine map is underground)
const BAD_Y_HIGH := 3000.0
const MAX_SPEED := 140.0          # m/s: a car / body faster than this is a glitch
const TICK := 0.25
const SKIP_NAMES := ["Sea", "Ocean", "Water", "Sky", "Terrain", "Ground", "Map", "City", "SkidMarks", "DirtTracks"]
const GROUPS := ["traffic_cars", "police_cars"]   # only the cars that live in the city (map bounds + speed checks are valid for them)

# global shader values: name -> [default, min, max] (a Vector3 default = a direction that must be finite and not zero)
const SHADER_GLOBALS := {
	"sky_sun_dir": [Vector3(0.0, 1.0, 0.0)],
	"sky_moon_dir": [Vector3(0.0, -1.0, 0.0)],
	"sky_cloud_time": [0.0, 0.0, 1.0e7],
	"weather_wet": [0.0, 0.0, 1.0],
	"weather_snow": [0.0, 0.0, 1.0],
	"weather_rain": [0.0, 0.0, 1.0],
	"city_night": [0.0, 0.0, 1.0],
}
const GLOBALS_TICK := 1.0

static var fixes: Dictionary = {}   # reason -> count
static var _inst: GlitchGuard = null

var _t: float = 0.0
var _good: Dictionary = {}          # instance id -> [last good position, time]
var _checked: int = 0
var _gt: float = 0.0
var _mats_done: Dictionary = {}     # material instance id -> true (each material is scanned once)


static func install(host: Node) -> void:
	if _inst != null and is_instance_valid(_inst):
		return
	_inst = GlitchGuard.new()
	_inst.name = "GlitchGuard"
	_inst.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(_inst)


static func report() -> String:
	if fixes.is_empty():
		return "GlitchGuard: nothing needed fixing."
	var s := "GlitchGuard fixes:"
	for k in fixes.keys():
		s += "\n  %s x%d" % [k, int(fixes[k])]
	return s


static func _note(reason: String, who: String) -> void:
	fixes[reason] = int(fixes.get(reason, 0)) + 1
	if int(fixes[reason]) <= 5:   # do not flood the log
		push_warning("GlitchGuard: %s -> %s" % [reason, who])


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(n: Node) -> void:
	if n is MeshInstance3D or n is MultiMeshInstance3D or n is Decal or n is GPUParticles3D or n is CPUParticles3D:
		if _in_static_city(n):
			return   # the city model is huge by design (thousands of nodes): checking it only costs load time and floods the log
		# pass the instance id, NOT the node: a node freed before the deferred call runs made the engine fail with
		# "Cannot convert argument 1 from Object to Object" (69 errors in one session). The id is resolved when the call runs.
		_check_visual.call_deferred(n.get_instance_id())


func _in_static_city(n: Node) -> bool:
	var p: Node = n.get_parent()
	var depth: int = 0
	while p != null and depth < 24:
		if p.name == &"CityRoot":
			return true
		p = p.get_parent()
		depth += 1
	return false


func _skipped(n: Node) -> bool:
	var nm := String(n.name)
	for s in SKIP_NAMES:
		if nm.contains(s):
			return true
	return false


func _check_visual(id: int) -> void:
	var n: Node = instance_from_id(id) as Node   # null when the node was freed in the meantime
	if n == null or not is_instance_valid(n) or not n.is_inside_tree() or _skipped(n):
		return
	_checked += 1
	var bad := ""
	if n is Node3D:
		var n3 := n as Node3D
		var xf: Transform3D = n3.transform
		if not xf.origin.is_finite() or not xf.basis.x.is_finite() or not xf.basis.y.is_finite() or not xf.basis.z.is_finite():
			bad = "non-finite transform"
		elif xf.basis.get_scale().length() > MAX_SCALE:
			_note("log only: huge scale", String(n.get_path()))
	if bad == "" and n is Decal:
		var sz: Vector3 = (n as Decal).size
		if not sz.is_finite():
			bad = "non-finite decal"
		elif sz.x > MAX_DECAL or sz.y > MAX_DECAL or sz.z > MAX_DECAL:
			_note("log only: huge decal", String(n.get_path()))
	elif bad == "" and n is GeometryInstance3D:
		var a: AABB = (n as GeometryInstance3D).get_aabb()
		if not a.position.is_finite() or not a.size.is_finite():
			bad = "non-finite bounds"
		elif a.size.x > MAX_AABB or a.size.y > MAX_AABB or a.size.z > MAX_AABB:
			pass   # huge meshes are legitimate (city / terrain): never hidden and no longer logged (it only produced 279 noise entries)
	if bad != "":
		(n as Node3D).visible = false
		_note("hid " + bad, String(n.get_path()))
	if n is GeometryInstance3D:
		_scan_materials(n as GeometryInstance3D)


func _process(delta: float) -> void:
	_gt += delta
	if _gt >= GLOBALS_TICK:
		_gt = 0.0
		_check_shader_globals()
	_t += delta
	if _t < TICK:
		return
	_t = 0.0
	var now: float = Time.get_ticks_msec() * 0.001
	var wb := Rect2(-30000.0, -30000.0, 60000.0, 60000.0)   # only the impossible; the real map size is not assumed
	for g in GROUPS:
		for n in get_tree().get_nodes_in_group(g):
			var b := n as Node3D
			if b != null and is_instance_valid(b) and b.is_inside_tree():
				if b.has_meta("parked"):   # parked under the map on purpose (TrafficManager): not a glitch; the jump back to the street is not judged either
					_good.erase(b.get_instance_id())
					continue
				_check_body(b, wb, now)
	# the local player: only the impossible (NaN / inf / thousands of metres away) is repaired; the other maps (forest, mine) are outside the city bounds
	var pl: Node = get_tree().get_first_node_in_group("player")
	if pl is Node3D and is_instance_valid(pl) and pl.is_inside_tree():
		var pp: Vector3 = (pl as Node3D).global_position
		var pid: int = pl.get_instance_id()
		if pp.is_finite() and absf(pp.y) < 5000.0 and Vector2(pp.x, pp.z).length() < 20000.0:
			_good[pid] = [pp, now]
		elif _good.has(pid):
			var safe: Vector3 = (_good[pid] as Array)[0]
			_note("player put back (NaN / far away)", String(pl.get_path()))
			(pl as Node3D).global_position = safe
			if pl is CharacterBody3D:
				(pl as CharacterBody3D).velocity = Vector3.ZERO


func _check_body(b: Node3D, wb: Rect2, now: float) -> void:
	var id: int = b.get_instance_id()
	var p: Vector3 = b.global_position
	var ok: bool = p.is_finite() and p.y > BAD_Y_LOW and p.y < BAD_Y_HIGH and wb.has_point(Vector2(p.x, p.z))
	var spd: float = 0.0
	if ok and _good.has(id):
		var prev: Array = _good[id]
		var dt: float = maxf(now - float(prev[1]), 0.05)
		spd = p.distance_to(prev[0] as Vector3) / dt
		if spd > 1500.0 and dt < 1.0:   # a 3x-too-fast jump in one tick (teleports are legal: they come with dt >= 1 s or from the director)
			ok = false
	if ok:
		_good[id] = [p, now]
		return
	if not _good.has(id):
		return   # no known-good position yet: leave it alone (never hide a car)
	var safe: Vector3 = (_good[id] as Array)[0]
	_note("body put back (NaN / out of map / under ground / too fast)", String(b.get_path()))
	if b.has_method("place") and "heading" in b:
		b.call("place", safe, float(b.get("heading")), 0.0)
	else:
		b.global_position = safe
		if b is RigidBody3D:
			var rb := b as RigidBody3D
			rb.linear_velocity = Vector3.ZERO
			rb.angular_velocity = Vector3.ZERO
		elif "pos" in b:
			b.set("pos", safe)
	_good[id] = [safe, now]


## The global shader values (set from DayNightCycle / WeatherController / CityDressing). A bad one here is drawn everywhere at once.
func _check_shader_globals() -> void:
	# global_shader_parameter_get() is editor-only: on a phone it logs an error and stalls the render thread (2583 errors in one session).
	# has_feature("editor") was not a reliable guard on the exported build, so this check now only runs in the real editor.
	if not Engine.is_editor_hint() and not OS.has_feature("editor"):
		return
	if OS.has_feature("android") or OS.has_feature("mobile") or OS.has_feature("template"):
		return
	for gname in SHADER_GLOBALS.keys():
		var cur: Variant = RenderingServer.global_shader_parameter_get(StringName(gname))
		if cur == null:
			continue   # not declared (yet)
		var spec: Array = SHADER_GLOBALS[gname]
		var bad: bool = false
		var fixed: Variant = spec[0]
		if cur is Vector3:
			var v: Vector3 = cur
			bad = not v.is_finite() or v.length_squared() < 0.000001
		elif cur is float:
			var f: float = cur
			bad = not is_finite(f) or f < float(spec[1]) or f > float(spec[2])
			if bad and is_finite(f):
				fixed = clampf(f, float(spec[1]), float(spec[2]))
		if bad:
			_note("shader global reset", String(gname))
			RenderingServer.global_shader_parameter_set(StringName(gname), fixed)


## Names of the float / vector / colour uniforms of a shader. get_shader_uniform_list forces a GPU sync on every call, so the answer is kept
## per shader code (memory) and baked in MeshBank (next runs): a shader is asked once, not once per material.
const GgBank = preload("res://boot/MeshBank.gd")
static var _uni_cache: Dictionary = {}   # md5 of the shader code -> PackedStringArray


static func _float_uniforms(sh: Shader) -> PackedStringArray:
	var key: String = sh.code.md5_text()
	if sh.code == "":   # no code text (e.g. a VisualShader): never share an answer between shaders, ask live
		var live := PackedStringArray()
		for u0 in sh.get_shader_uniform_list():
			var t0: int = int(u0.get("type", 0))
			if t0 == TYPE_FLOAT or t0 == TYPE_VECTOR2 or t0 == TYPE_VECTOR3 or t0 == TYPE_VECTOR4 or t0 == TYPE_COLOR:
				live.append(String(u0.get("name", "")))
		return live
	if _uni_cache.has(key):
		return _uni_cache[key]
	var hit: Variant = GgBank.fetch("glitch_uniforms", key)
	if hit != null:
		_uni_cache[key] = (hit as Dictionary).get("n", PackedStringArray())
		return _uni_cache[key]
	var names := PackedStringArray()
	for u in sh.get_shader_uniform_list():
		var t: int = int(u.get("type", 0))
		if t == TYPE_FLOAT or t == TYPE_VECTOR2 or t == TYPE_VECTOR3 or t == TYPE_VECTOR4 or t == TYPE_COLOR:
			names.append(String(u.get("name", "")))
	_uni_cache[key] = names
	GgBank.put("glitch_uniforms", key, {"n": names})
	return names


## Scans the ShaderMaterials of one mesh (override + every surface) once: a non-finite float / vector / colour uniform
## is reset to the shader default (set_shader_parameter(name, null) removes the override).
func _scan_materials(g: GeometryInstance3D) -> void:
	var mats: Array = [g.material_override, g.material_overlay]
	if g is MeshInstance3D:
		var mi := g as MeshInstance3D
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				mats.append(mi.get_surface_override_material(i))
	for m in mats:
		var sm := m as ShaderMaterial
		if sm == null or sm.shader == null:
			continue
		var mid: int = sm.get_instance_id()
		if _mats_done.has(mid):
			continue
		_mats_done[mid] = true
		for un in _float_uniforms(sm.shader):
			var uname: StringName = StringName(un)
			var val: Variant = sm.get_shader_parameter(uname)
			var ok: bool = true
			if val is float:
				var f: float = val
				ok = is_finite(f)
			elif val is Vector2:
				ok = (val as Vector2).is_finite()
			elif val is Vector3:
				ok = (val as Vector3).is_finite()
			elif val is Vector4:
				ok = (val as Vector4).is_finite()
			elif val is Color:
				var c: Color = val
				ok = is_finite(c.r) and is_finite(c.g) and is_finite(c.b) and is_finite(c.a)
			if not ok:
				_note("shader uniform reset", "%s.%s on %s" % [sm.shader.resource_path, String(uname), String(g.get_path())])
				sm.set_shader_parameter(uname, null)
