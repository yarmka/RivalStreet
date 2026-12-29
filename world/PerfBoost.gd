class_name PerfBoost
extends Node
## Quiet performance boost for things the game builds in code (installed by FrameGovernor). Every number follows the quality preset:
##  - lights (Omni / Spot) fade out with distance (no per-pixel lighting from far lamps / explosions / muzzle flashes)
##  - particles get an amount cap and a maximum view distance
##  - small meshes created by code stop drawing far away (visibility range, no fade = no extra alpha pass)
## Nothing already configured is changed (a light that already fades, a mesh that already has a range are skipped).
## New nodes are queued and handled a few per frame, so a burst of spawns never causes a hitch.

const GS = preload("res://ui/GameSettings.gd")
const LIGHT_BEGIN: Array[float] = [14.0, 20.0, 30.0, 45.0, 65.0]
const LIGHT_LEN: Array[float] = [6.0, 8.0, 10.0, 15.0, 20.0]
const PARTICLE_MAX: Array[int] = [16, 32, 64, 128, 256]
const PARTICLE_RANGE: Array[float] = [35.0, 50.0, 80.0, 120.0, 180.0]
const MESH_RANGE: Array[float] = [45.0, 60.0, 90.0, 140.0, 200.0]
const MESH_MAX_SIZE: float = 2.5     # only small things (props, debris, pieces): never buildings / terrain / big cars
const CITY_MAX_SIZE: float = 30.0    # static city meshes up to this size also get a distance limit (bigger = landmarks, always drawn)
const PER_FRAME: int = 120

var _q: Array = []
var _preset: int = 2
var _sweep_t: float = 1.5


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().node_added.connect(_on_added)


func _on_added(n: Node) -> void:
	if n is Light3D or n is CPUParticles3D or n is GPUParticles3D or n is MeshInstance3D:
		_q.append(n)


func _process(_d: float) -> void:
	if _sweep_t > 0.0:   # one sweep of what already exists (the nodes built before this one was installed)
		_sweep_t -= _d
		if _sweep_t <= 0.0:
			for cls in ["Light3D", "CPUParticles3D", "GPUParticles3D", "MeshInstance3D"]:
				for n in get_tree().root.find_children("*", cls, true, false):
					_q.append(n)
	if _q.is_empty():
		return
	_preset = clampi(int(GS.get_value("preset")), 0, 4)
	var n_done: int = 0
	while n_done < PER_FRAME and not _q.is_empty():
		var item: Variant = _q.pop_back()
		n_done += 1
		if not is_instance_valid(item):   # freed while waiting in the queue: never cast it
			continue
		var n: Node = item as Node
		if n == null or not n.is_inside_tree():
			continue
		_apply(n)


func _apply(n: Node) -> void:
	if n is Light3D:
		var l := n as Light3D
		if l is DirectionalLight3D or l.distance_fade_enabled:
			return
		l.distance_fade_enabled = true
		l.distance_fade_begin = LIGHT_BEGIN[_preset]
		l.distance_fade_length = LIGHT_LEN[_preset]
		l.distance_fade_shadow = LIGHT_BEGIN[_preset] * 0.5
	elif n is CPUParticles3D:
		var p := n as CPUParticles3D
		if p.amount > PARTICLE_MAX[_preset]:
			p.amount = PARTICLE_MAX[_preset]
		if p.visibility_range_end <= 0.0:
			p.visibility_range_end = PARTICLE_RANGE[_preset]
	elif n is GPUParticles3D:
		var g := n as GPUParticles3D
		if g.amount > PARTICLE_MAX[_preset]:
			g.amount = PARTICLE_MAX[_preset]
		if g.visibility_range_end <= 0.0:
			g.visibility_range_end = PARTICLE_RANGE[_preset]
	elif n is MeshInstance3D:
		var m := n as MeshInstance3D
		if m.mesh == null or m.visibility_range_end > 0.0 or m.is_in_group("player") or m.layers == 0:
			return
		var size: float = m.mesh.get_aabb().get_longest_axis_size() * maxf(m.global_transform.basis.get_scale().x, 0.01)
		if size > MESH_MAX_SIZE:
			# medium static parts of the city (kiosks, small buildings, walls...): stop drawing them far away. The city is left
			# to the engine's frustum culling otherwise (PerformanceManager skips it), so nothing else ever hides them.
			# Only inside a map part marked "no_perf_culling", so cars / people / pieces the player moves are never touched.
			if size <= CITY_MAX_SIZE and _in_static_city(m):
				m.visibility_range_end = MESH_RANGE[_preset] * 1.5 + size * 8.0
				m.visibility_range_end_margin = 10.0
			return
		m.visibility_range_end = MESH_RANGE[_preset]


func _in_static_city(n: Node) -> bool:
	var p: Node = n.get_parent()
	var depth: int = 0
	while p != null and depth < 8:
		if p.has_meta("no_perf_culling"):
			return true
		p = p.get_parent()
		depth += 1
	return false
