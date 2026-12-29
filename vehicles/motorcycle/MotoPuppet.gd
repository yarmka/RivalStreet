extends "res://vehicles/motorcycle/MotoSystem.gd"
## دراجة لاعب ثاني (أونلاين): نفس المجسم وتسلسلات الركوب والنزول ووضعية القيادة، تتحرك من حزم صاحبها فقط.
## p = الأفاتار حقه؛ جسمه يختفي وقت ما يطلع "الراكب البديل" مثل ما يصير عند صاحبها.

const TYPES := [TYPE_FLOAT, TYPE_INT, TYPE_BOOL, TYPE_VECTOR3, TYPE_QUATERNION, TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT,
	TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_INT, TYPE_VECTOR3, TYPE_FLOAT, TYPE_FLOAT,
	TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_FLOAT, TYPE_INT, TYPE_INT, TYPE_INT, TYPE_VECTOR3,
	TYPE_VECTOR3, TYPE_BOOL]
const STALE := 6.0           # ثواني بدون حزمة = تنشال

var _d: Array = []
var owner_peer := 0
var _got_serial := -1
var _ni := NetInterp.new()
var _shown := S.NONE
var _hid := false
var _horn3d: AudioStreamPlayer3D


func _ready() -> void:
	add_to_group("moto_puppets")   # بدون أزرار ولا مجموعة moto_system (ما هي دراجتي)


func _unhandled_key_input(_e: InputEvent) -> void:
	pass


func _process(_delta: float) -> void:
	pass


static func valid(d: Array) -> bool:
	if d.size() != TYPES.size():
		return false
	for i in TYPES.size():
		if typeof(d[i]) != TYPES[i]:
			return false
		if d[i] is float and not is_finite(d[i]):
			return false
		if (d[i] is Vector3 or d[i] is Quaternion) and not d[i].is_finite():
			return false
	return d[1] >= 0 and d[1] <= S.LIFT and (d[4] as Quaternion).length_squared() > 0.5


func is_honda() -> bool:
	return rig != null and not rig.ducati


func net_apply(d: Array, avatar: CharacterPlayer) -> void:
	p = avatar
	_d = d
	_t = d[11]
	var serial := int(d[13]) >> 16
	if bike != null and serial != _got_serial:   # طلب دراجة جديدة
		_drop_rider()
		bike.queue_free()
		bike = null
	if bike == null:
		_build_bike(d[2], true)
		_got_serial = serial
		bike.owner_peer = owner_peer
		bike.add_collision_exception_with(p)
		p.add_collision_exception_with(bike)
		_horn3d = AudioStreamPlayer3D.new()
		var hs := load("res://audio/car/horn.wav") as AudioStreamWAV
		if hs != null:
			hs = hs.duplicate() as AudioStreamWAV
			hs.loop_mode = AudioStreamWAV.LOOP_FORWARD
			hs.loop_end = int(hs.get_length() * float(hs.mix_rate))
			_horn3d.stream = hs
		bike.add_child(_horn3d)
		bike.global_transform = Transform3D(Basis((d[4] as Quaternion).normalized()), d[3])
		bike.reset_physics_interpolation()
	_ni.push(d[0], Transform3D(Basis((d[4] as Quaternion).normalized()), d[3]), (d[25] as Vector3).limit_length(90.0))


func apply_hits(serial: int, health: float, entries: Array) -> void:
	if bike == null or not is_instance_valid(bike) or bike.destroyed or serial != _got_serial or not is_finite(health):
		return
	bike.health = clampf(health, 0.0, MotoBike.MAX_HEALTH)
	damage.replay(entries)


func _physics_process(delta: float) -> void:
	if _d.is_empty() or bike == null or not is_instance_valid(bike):
		return
	if p == null or not is_instance_valid(p) or _ni.age() > STALE:
		queue_free()
		return
	var st: S = _d[1]
	var flags: int = _d[13]
	if flags & 512:
		if not bike.destroyed:
			var at := bike.global_position + Vector3.UP * 0.6
			_drop_rider()
			_wreck(bike.linear_velocity)
			ExplosionFxScript.explode(get_tree().current_scene, at, Vector3.UP, false, 0, false)
		return
	var k := minf(1.0, delta * 14.0)
	bike.global_transform = _ni.sample()
	lean = lerpf(lean, _d[6], k)
	travelled = _d[10]
	speed = _d[20]
	fallen = flags & 32 != 0
	bike.wheelie = _d[5]
	bike.steer_angle = lerpf(bike.steer_angle, _d[7], k)
	bike.front_offset = _d[8]
	bike.rear_offset = _d[9]
	bike.yaw_rate = _d[19]
	bike.forward_speed = speed
	bike.throttle = 1.0 if flags & 4 else 0.0
	bike.engine_ok = flags & 128 != 0
	lights.braking = flags & 2 != 0
	lights.mode = clampi(_d[23], 0, MotoLights.Mode.size() - 1) as MotoLights.Mode
	lights.turn = clampi(_d[24], -1, 1)
	_dashboard(st, flags)
	var horn := flags & 64 != 0 and st == S.RIDE
	if _horn3d.stream != null and horn != _horn3d.playing:
		if horn:
			_horn3d.play()
		else:
			_horn3d.stop()

	var riding := st == S.RIDE
	var skid := (_d[26] as Vector3).clamp(Vector3.ZERO, Vector3.ONE)
	bike.slip_f = skid.x if riding else 0.0
	bike.slip_r = skid.y if riding else 0.0
	bike.wheels_locked = riding and bool(_d[27])
	if _ni.age() < 0.2:   # بين الحزم الديسك يبرد لحاله (MotoTyreFx)
		bike.disc_heat = skid.z

	if st == S.NONE:
		_drop_rider()
		frame.transform = Transform3D.IDENTITY
		rig.position = Vector3.ZERO
		rig.set_state(lean, 0.0 if fallen else 1.0, 0.0, MotoRig.KICK_REST, travelled)
		rig.ride_visual(0.0, 0.0, 0.0)
		_shown = st
		return
	var fresh := rider == null
	if fresh:
		_spawn_rider()
		_mount_seq()
		rider.global_transform = Transform3D(Basis(Vector3.UP, _d[15]), _d[14])
	if not _hid and p.visual_root.visible:
		_hid = true
	if _hid:
		p.visual_root.visible = false
	var entered := fresh or st != _shown
	_shown = st
	state = st
	match st:
		S.WALK:
			if entered:
				_mount_seq()
				rider.top_level = true
				rider.global_transform = Transform3D(Basis(Vector3.UP, _d[15]), _d[14])
			var yaw := lerp_angle(rider.global_rotation.y, _d[15], k)
			rider.global_transform = Transform3D(Basis(Vector3.UP, yaw), rider.global_position.lerp(_d[14], k))
			_walk_pose_at(fposmod(_d[16], _walk_anim.length))
		S.MOUNT:
			if entered:
				rig.set_state(MotoRig.STAND_LEAN, 1.0, 0.0, MotoRig.KICK_REST, travelled)
				_mount_seq()
				# من نفس وقفة نهاية المشي عند صاحبها
				rider.top_level = true
				_side = -1.0 if flags & 256 else 1.0
				(seq as MotoMountSequence).mirrored = _side < 0.0
				rider.global_transform = Transform3D(frame.global_basis.orthonormalized(),
					frame.global_transform * Vector3(MOUNT_SPOT.x * _side, 0.0, MOUNT_SPOT.z))
				if fresh:
					_walk_pose_at(0.0)
				_start_mount()
				_t = _d[11]
			seq.go_at = _d[12]
			_apply_mount()
		S.RIDE:
			if entered:
				_enter_ride()
			_feet = _d[17]
			_tuck = _d[18]
			_tilt_frame(bike.wheelie)
			rig.set_state(lean, 0.0, 0.032, MotoRig.KICK_REST, travelled, 0.0, 1.0, absf(speed) * 3.6 / MotoRig.SPEEDO_KMH, 0.3, travelled, 0.0)
			rig.ride_visual(bike.front_offset, bike.rear_offset, bike.steer_angle)
			_pose_rider(flags & 4 != 0, flags & 8 != 0, flags & 16 != 0)
		S.DISMOUNT:
			if entered:
				if fresh:
					_enter_ride()
				rig.ride_visual(0.0, 0.0, 0.0)
				frame.transform = Transform3D.IDENTITY
				_from = _sample_current()
				seq = MotoDismountSequence.new(rig, rider, skel, _walk_anim)
				seq.ground = _foot_ground
				_attach_skin_fix()
			_apply_dismount()
		S.LIFT:
			if entered:
				_mount_seq()
				_from = _sample_current()
				rider.top_level = true
				rider.global_transform = Transform3D(Basis(Vector3.UP, _d[15]), _d[14])
			var total := LIFT_CROUCH + LIFT_UP + LIFT_END
			var lift := smoothstep(LIFT_CROUCH, LIFT_CROUCH + LIFT_UP, _t)
			rig.set_state(lean, smoothstep(0.75, 1.0, lift), 0.0, MotoRig.KICK_REST, travelled)
			_pose_lift(lift, total)


func _mount_seq() -> void:
	seq = MotoMountSequence.new(rig, rider, skel, _walk_anim)
	seq.ground = _foot_ground
	_attach_skin_fix()


func _enter_ride() -> void:
	_mount_seq()
	rig.position = Vector3.ZERO
	rider.top_level = false
	rider.transform = Transform3D.IDENTITY
	_pose_down = _sample_pose(SEAT_T)
	_pose_up = _sample_pose(MotoMountSequence.DURATION)
	if seq.skin_fix:
		seq.skin_fix.weight = 1.0


func _dashboard(st: S, flags: int) -> void:
	var dash: Node = rig.model.get_node_or_null("Dashboard")
	if dash == null:
		return
	var on := flags & 1 != 0
	if on != bool(dash.get("is_on")):
		dash.call("power_on" if on else "power_off")
	if on:
		dash.call("set_readings", absf(speed) * 3.6, _d[21], _d[22])
		dash.set("side_stand", st != S.RIDE)
		dash.set("engine_running", bike.engine_ok)


func _drop_rider() -> void:
	if rider != null:
		rider.queue_free()
		rider = null
		skel = null
	if _hid and p != null and is_instance_valid(p):
		p.visual_root.visible = true
	_hid = false


func _exit_tree() -> void:
	_drop_rider()
	if bike != null and is_instance_valid(bike):
		bike.queue_free()
