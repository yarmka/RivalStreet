extends Node3D
## The FPV drone of ANOTHER player (multiplayer, made by world/LanNet.gd from _drone_state): only the picture and the sound of
## vehicles/Drone.gd, no physics and no camera. LanNet calls net_set() ~20 times a second with the owner's position + lean; this node
## moves smoothly towards it. It is freed by LanNet when the owner's drone is gone (_drone_gone), he leaves, or no update comes for 3 s.

const MODEL := "res://vehicles/drone/fpv_drone.glb"
const MODEL_SCALE := 2.0                # same as FpvDrone.MODEL_SCALE
const SND_IDLE := "res://audio/sfx/drone/drone_idle.ogg"
const SND_FAST := "res://audio/sfx/drone/drone_fast.ogg"
const PROP_R := 0.2
const PROP_POS := [Vector3(-0.40, 0.17, -0.44), Vector3(0.40, 0.17, -0.44), Vector3(-0.40, 0.17, 0.44), Vector3(0.40, 0.17, 0.44)]
const STALE_SECONDS := 3.0

var _ni := NetInterp.new()             # timestamped poses, drawn slightly in the past
var _speed: float = 0.0
var _last_ms: int = 0
var _tilt: Node3D
var _discs: Array[MeshInstance3D] = []
var _snd_idle: AudioStreamPlayer3D
var _snd_fast: AudioStreamPlayer3D


func _ready() -> void:
	name = "DronePuppet"
	_last_ms = Time.get_ticks_msec()
	_tilt = Node3D.new()
	add_child(_tilt)
	var model: Node3D = null
	if ResourceLoader.exists(MODEL):
		var ps := ResourceTrace.load_res(MODEL) as PackedScene
		if ps != null:
			model = ps.instantiate() as Node3D
	if model == null:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 0.08, 0.4)
		mi.mesh = bm
		model = mi
	model.scale = Vector3.ONE * MODEL_SCALE
	_tilt.add_child(model)
	# the rotors are always drawn as the soft blur disc (a far drone: no single blade can be seen anyway)
	var disc_mat := StandardMaterial3D.new()
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_mat.albedo_color = Color(0.75, 0.8, 0.85, 0.30)
	disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = PROP_R
	disc_mesh.bottom_radius = PROP_R
	disc_mesh.height = 0.004
	disc_mesh.radial_segments = 24
	disc_mesh.rings = 1
	for p in PROP_POS:
		var disc := MeshInstance3D.new()
		disc.mesh = disc_mesh
		disc.material_override = disc_mat
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		disc.position = p
		_tilt.add_child(disc)
		_discs.append(disc)
	_snd_idle = _make_player(SND_IDLE, 7.0, 260.0)
	_snd_fast = _make_player(SND_FAST, 9.0, 300.0)


## Called by LanNet for every received state: sender time, position, orientation of the drone body, velocity.
func net_set(ts: float, pos: Vector3, q: Quaternion, vel: Vector3) -> void:
	var first := not _ni.has_data()
	_ni.push(ts, Transform3D(Basis(q), pos), vel)
	_speed = vel.length()
	_last_ms = Time.get_ticks_msec()
	if first:
		global_position = pos
		_tilt.global_basis = Basis(q)


func _process(delta: float) -> void:
	if (Time.get_ticks_msec() - _last_ms) > int(STALE_SECONDS * 1000.0):
		queue_free()
		return
	if _ni.has_data():
		var xf := _ni.sample()
		global_position = xf.origin
		_tilt.global_basis = xf.basis
	# idle <-> fast cross-fade from the speed
	var k: float = clampf(_speed / 18.0, 0.0, 1.0)
	if _snd_idle != null:
		_snd_idle.volume_db = linear_to_db(maxf(1.0 - k * 0.7, 0.05))
		_snd_idle.pitch_scale = 1.0 + k * 0.15
	if _snd_fast != null:
		_snd_fast.volume_db = linear_to_db(maxf(k, 0.001)) - 3.0
		_snd_fast.pitch_scale = 0.9 + k * 0.3


func _make_player(path: String, unit: float, maxd: float) -> AudioStreamPlayer3D:
	if not ResourceLoader.exists(path):
		return null
	var st := ResourceTrace.load_res(path) as AudioStream
	if st == null:
		return null
	if st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = true
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = &"SFX" if AudioServer.get_bus_index("SFX") != -1 else &"Master"
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = unit
	p.max_distance = maxd
	p.max_polyphony = 1
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	p.volume_db = -80.0
	add_child(p)
	p.play(randf() * maxf(st.get_length(), 0.1))
	return p
