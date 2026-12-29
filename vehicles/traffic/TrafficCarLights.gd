class_name TrafficCarLights
extends RefCounted
## Lamps of the NPC traffic cars, taken from the car model itself (its "Optics" mesh = the real head / tail lamp lenses).
## The mesh is cut once per car type into 4 surfaces (front-left, front-right, rear-left, rear-right); every car gets its own 4 materials.
## All the NPC models share ONE lamp atlas (red tail lenses, amber signal lenses, clear head lamp lenses, white reverse lenses on one texture).
## The lens shader (LENS_SHADER) tells the colour classes apart BY THE TEXTURE ITSELF (hue / saturation), so only the right part of the real lens lights up:
##  * BAKED: the glow is only emission on the lens (no light node) - free for any number of cars, visible from far away; the screen glow (bloom) is always on.
##  * Rear: only the RED lens glows (dim at night, full while braking / standing at a stop line); the white reverse lens and the amber lens stay dark.
##  * Front: only the CLEAR lens (reflector + bulb pattern of the texture) glows warm white at night; the amber lens never glows white.
##  * Turn signal: ONLY the amber lens on the side of the turn flashes (1.5 Hz) and does it independently of the brake light; the driver sets car.turn_signal (-1 right, +1 left, 2 hazard, 0 none).
##  * REAL: the 2 traffic cars nearest to the player (< REAL_DIST m, night) borrow a pool of real lights (2 head spots + 2 tail omnis)
##    that are re-parented to the car, so near the player the lamps really light the road and the cars around.

const FL := 0
const FR := 1
const RL := 2
const RR := 3
const BLINK_HZ: float = 1.5
const REAL_DIST: float = 32.0
const REAL_COUNT: int = 2
const HeadProfile = preload("res://vehicles/fx/HeadlightProfile.gd")   # procedural low-beam pattern

const C_TAIL := Color(1.0, 0.05, 0.03)
const C_HEAD := Color(1.0, 0.93, 0.78)
const C_AMBER := Color(1.0, 0.52, 0.04)

## Lens material: the lamp atlas texture is sampled RAW (sRGB values, no source_color) so the colour class of a texel is read from its hue.
## head = clear / white texels, tail = red texels, amber = orange texels. The texture pattern (reflector bowl, LED / lens ribs) modulates the glow, so the real lens
## lights up and not a flat block. Lit surface (not unshaded): the glass keeps its gloss, the glow is added through EMISSION.
const LENS_SHADER := """
shader_type spatial;
%s
uniform sampler2D lens_tex : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec3 head_col : source_color = vec3(1.0, 0.93, 0.78);
uniform vec3 tail_col : source_color = vec3(1.0, 0.05, 0.03);
uniform vec3 amber_col : source_color = vec3(1.0, 0.52, 0.04);
uniform float head_i = 0.0;
uniform float tail_i = 0.0;
uniform float amber_i = 0.0;
void fragment() {
	vec3 s = texture(lens_tex, UV).rgb;
	float mx = max(s.r, max(s.g, s.b));
	float mn = min(s.r, min(s.g, s.b));
	float sat = (mx - mn) / max(mx, 0.0001);
	float gr = s.g / max(s.r, 0.0001);
	float colored = smoothstep(0.38, 0.62, sat) * smoothstep(0.08, 0.22, mx);
	float red_m = colored * (1.0 - smoothstep(0.18, 0.28, gr));
	float amb_m = colored * smoothstep(0.18, 0.28, gr) * (1.0 - smoothstep(0.82, 0.95, gr));
	float wht_m = (1.0 - colored) * smoothstep(0.30, 0.65, mx);
	vec3 em = head_col * head_i * wht_m * mix(0.55, 1.0, smoothstep(0.35, 0.90, mx));
	em += tail_col * tail_i * red_m * mix(0.55, 1.0, smoothstep(0.15, 0.70, s.r));
	em += amber_col * amber_i * amb_m * mix(0.60, 1.0, smoothstep(0.30, 0.90, s.r));
	vec3 lin = mix(pow((s + vec3(0.055)) / 1.055, vec3(2.4)), s / 12.92, step(s, vec3(0.04045)));
	ALBEDO = lin;
	METALLIC = 0.0;
	ROUGHNESS = 0.08;
	SPECULAR = 0.7;
	EMISSION = em;
}
"""
static var _shaders: Dictionary = {}           # double sided (bool) -> Shader


static func _lens_shader(double_sided: bool) -> Shader:
	if not _shaders.has(double_sided):
		var sh := Shader.new()
		sh.code = LENS_SHADER % ("render_mode cull_disabled;" if double_sided else "")
		_shaders[double_sided] = sh
	return _shaders[double_sided]


static var _split_cache: Dictionary = {}     # car id -> ArrayMesh (4 surfaces) or null
static var _night_frame: int = -1
static var _night_v: float = 0.0
static var _night_known: bool = false          # false in scenes that have no city_night global (garage): the lamps are then drawn at full strength

var _mi: MeshInstance3D = null
var _mats: Array[ShaderMaterial] = []
var _vals: Array[Vector3] = [Vector3(-1, -1, -1), Vector3(-1, -1, -1), Vector3(-1, -1, -1), Vector3(-1, -1, -1)]   # last (head, tail, amber) emission per lamp, to skip redundant writes
var _acc: float = 0.0
var _phase: float = 0.0
var _off: bool = false
var real_slot: int = -1                        # which pool slot this car holds (-1 = none)


static var cycle_night := -1.0   # -1 = no day / night cycle here


static func night() -> float:
	var f: int = Engine.get_physics_frames()
	if f != _night_frame:
		_night_frame = f
		# written by whoever sets the city_night shader global; reading the global back is editor-only and stalls the render thread on a phone
		_night_known = cycle_night >= 0.0
		_night_v = maxf(cycle_night, 0.0)
	return _night_v


## 0..1 strength of the "seen in the dark" effects of a lamp (halo sprite, light shaft): faint by day, full at night, always full where there is no day / night (garage).
static func dark_k(day_floor: float) -> float:
	var n: float = night()
	return lerpf(day_floor, 1.0, clampf(n, 0.0, 1.0)) if _night_known else 1.0


## Builds the lamp materials of this car. Safe to call on any car: no Optics mesh = no lamps.
static func attach(model: Node3D, car_id: String) -> TrafficCarLights:
	if model == null:
		return null
	var mi: MeshInstance3D = null
	for n in model.find_children("*Optics*", "MeshInstance3D", true, false):
		mi = n as MeshInstance3D
		break
	if mi == null or mi.mesh == null:
		return null
	if not _split_cache.has(car_id):
		_split_cache[car_id] = _split(mi, model)
	var sm: ArrayMesh = _split_cache[car_id]
	if sm == null:
		return null
	var l := TrafficCarLights.new()
	l._mi = mi
	var src: BaseMaterial3D = mi.mesh.surface_get_material(0) as BaseMaterial3D
	var tex: Texture2D = src.albedo_texture if src != null else null
	var dbl: bool = src != null and src.cull_mode == BaseMaterial3D.CULL_DISABLED
	mi.mesh = sm
	for i in 4:
		var m := ShaderMaterial.new()
		m.shader = _lens_shader(dbl)
		if tex != null:
			m.set_shader_parameter("lens_tex", tex)
		l._mats.append(m)
		mi.set_surface_override_material(i, m)
	return l


## Cuts the Optics mesh by the centre of every triangle: front / rear (z sign) x left / right (x sign), in the model's own space.
static func _split(mi: MeshInstance3D, root: Node3D) -> ArrayMesh:
	var xf := Transform3D.IDENTITY
	var n: Node = mi
	while n != null and n != root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	var arr: Array = mi.mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	if v.is_empty():
		return null
	var idx := PackedInt32Array()
	if arr[Mesh.ARRAY_INDEX] != null and (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() > 0:
		idx = arr[Mesh.ARRAY_INDEX]
	else:
		idx.resize(v.size())
		for i in v.size():
			idx[i] = i
	var groups: Array = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	for t in range(0, idx.size() - 2, 3):
		var a: int = idx[t]
		var b: int = idx[t + 1]
		var c: int = idx[t + 2]
		var cen: Vector3 = xf * ((v[a] + v[b] + v[c]) / 3.0)
		var g: int = (2 if cen.z > 0.0 else 0) + (1 if cen.x > 0.0 else 0)
		var gl: PackedInt32Array = groups[g]
		gl.append(a)
		gl.append(b)
		gl.append(c)
		groups[g] = gl
	var out := ArrayMesh.new()
	for g in 4:   # always 4 surfaces (an empty group gets one degenerate triangle) so surface i = lamp i for every car
		var gi: PackedInt32Array = groups[g]
		if gi.is_empty():
			gi = PackedInt32Array([0, 0, 0])
		var a2: Array = arr.duplicate()
		a2[Mesh.ARRAY_INDEX] = gi
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
	return out


func _lamp(i: int, head: float, tail: float, amber: float) -> void:
	var v := Vector3(snappedf(head, 0.05), snappedf(tail, 0.05), snappedf(amber, 0.05))
	if _vals[i] == v:
		return
	_vals[i] = v
	var m: ShaderMaterial = _mats[i]
	m.set_shader_parameter("head_i", v.x)
	m.set_shader_parameter("tail_i", v.y)
	m.set_shader_parameter("amber_i", v.z)


## Called by the car every step while it is visible (lod 0 / 1). The lamps are re-evaluated at ~12 Hz.
func tick(car: TrafficCar, dt: float) -> void:
	_acc += dt
	if _acc < 0.08:
		return
	_phase = fposmod(_phase + _acc, 1.0 / BLINK_HZ * 2.0)
	_acc = 0.0
	if car.dead or car.wrecked:
		for i in 4:
			_lamp(i, 0.0, 0.0, 0.0)
		return
	var nt: float = night()
	var dusk: float = smoothstep(0.08, 0.35, nt)   # the lamps fade in with the evening instead of switching on at one frame
	var braking: bool = car.target_speed < car.speed - 0.35 or (car.speed < 0.4 and not car.driver_killed)
	var blink_on: bool = _phase < (1.0 / BLINK_HZ)
	for i in 4:
		var rear: bool = i >= RL
		var left: bool = (i == FL or i == RL)
		var sig: bool = car.turn_signal == 2 or (car.turn_signal > 0 and left) or (car.turn_signal < 0 and not left)
		var amber: float = 6.0 if (sig and blink_on) else 0.0
		var head: float = 0.0
		var tail: float = 0.0
		if rear:
			if braking:
				tail = 4.5
			else:
				tail = 1.3 * dusk
		else:
			head = 4.5 * dusk
		_lamp(i, head, tail, amber)


# ---------------------------------------------------------------- real light pool (2 cars nearest to the player)
static var _pool_root: Node3D = null
static var _spots: Array[SpotLight3D] = []
static var _omnis: Array[OmniLight3D] = []
static var _holders: Array = []     # TrafficCar per slot (or null)


static func _ensure_pool(host: Node) -> void:
	if _pool_root != null and is_instance_valid(_pool_root):
		var ok: bool = true
		for sp0 in _spots:
			if not is_instance_valid(sp0):
				ok = false
		for om0 in _omnis:
			if not is_instance_valid(om0):
				ok = false
		if ok:
			return
		_pool_root.queue_free()   # a car that held the lights was freed with them: build a new pool
	_pool_root = Node3D.new()
	_pool_root.name = "TrafficLightPool"
	host.add_child(_pool_root)
	_spots.clear()
	_omnis.clear()
	_holders.clear()
	for i in REAL_COUNT:
		var sp := SpotLight3D.new()
		sp.spot_range = 30.0
		sp.spot_angle = 38.0
		sp.spot_attenuation = 0.8
		sp.light_projector = HeadProfile.low_beam()   # same low-beam pattern as the player's cars (cut-off line)
		sp.light_energy = 2.4 * HeadProfile.LIGHT_GAIN
		sp.light_color = C_HEAD
		sp.shadow_enabled = false
		sp.visible = false
		_pool_root.add_child(sp)
		_spots.append(sp)
		var om := OmniLight3D.new()
		om.omni_range = 5.5
		om.light_energy = 0.9
		om.light_color = C_TAIL
		om.shadow_enabled = false
		om.visible = false
		_pool_root.add_child(om)
		_omnis.append(om)
		_holders.append(null)


static func _release(slot: int) -> void:
	var car: Variant = _holders[slot]
	_holders[slot] = null
	_spots[slot].visible = false
	_omnis[slot].visible = false
	if _spots[slot].get_parent() != _pool_root:
		_spots[slot].reparent(_pool_root, false)
		_omnis[slot].reparent(_pool_root, false)
	if car != null and is_instance_valid(car) and (car as TrafficCar).lights != null:
		((car as TrafficCar).lights as TrafficCarLights).real_slot = -1


## Every ~0.25 s from the traffic manager: the nearest cars within REAL_DIST (at night) get the real lights, the others give them back.
static func pool_update(host: Node, player_xz: Vector2, cars: Array) -> void:
	if night() < 0.2 or player_xz.x == INF:
		if _pool_root != null and is_instance_valid(_pool_root):
			for s in _holders.size():
				if _holders[s] != null and is_instance_valid(_spots[s]) and is_instance_valid(_omnis[s]):
					_release(s)
		return
	_ensure_pool(host)
	var near: Array = []
	for d in cars:
		var c: TrafficCar = (d as TrafficDriver).car
		if c == null or c.lod != 0 or c.dead or c.wrecked or c.lights == null:
			continue
		var dist: float = Vector2(c.pos.x, c.pos.z).distance_to(player_xz)
		if dist < REAL_DIST:
			near.append([dist, c])
	near.sort_custom(func(a, b): return a[0] < b[0])
	var want: Array = []
	for k in mini(near.size(), REAL_COUNT):
		want.append(near[k][1])
	for s in REAL_COUNT:   # give back slots whose car is no longer wanted
		var h: Variant = _holders[s]
		if h != null and (not is_instance_valid(h) or not want.has(h)):
			_release(s)
	for c in want:
		var has_slot: bool = false
		for s in REAL_COUNT:
			if _holders[s] == c:
				has_slot = true
		if has_slot:
			continue
		for s in REAL_COUNT:
			if _holders[s] == null:
				_assign(s, c as TrafficCar)
				break
	for s in REAL_COUNT:   # tail light follows the brakes
		var h2: Variant = _holders[s]
		if h2 != null and is_instance_valid(h2):
			var cc: TrafficCar = h2 as TrafficCar
			_omnis[s].light_energy = 2.0 if (cc.target_speed < cc.speed - 0.35 or cc.speed < 0.4) else 0.9


static func _assign(slot: int, car: TrafficCar) -> void:
	var sz: Vector3 = car.model.info["size"]
	var ctr: Vector3 = car.model.box_center()
	_holders[slot] = car
	var sp: SpotLight3D = _spots[slot]
	var om: OmniLight3D = _omnis[slot]
	sp.reparent(car, false)
	om.reparent(car, false)
	sp.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, ctr.y - sz.y * 0.5 + 0.7, ctr.z - sz.z * 0.5 + 0.1))   # looks along -Z (the car's front)
	sp.rotate_x(deg_to_rad(-4.0))
	om.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, ctr.y - sz.y * 0.5 + 0.8, ctr.z + sz.z * 0.5 + 0.35))
	sp.visible = true
	om.visible = true
	(car.lights as TrafficCarLights).real_slot = slot
