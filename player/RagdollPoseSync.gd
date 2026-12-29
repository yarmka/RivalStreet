extends Node
class_name RagdollPoseSync
## Ragdoll pose replication. The OWNER of a body packs the transforms of its physical bones (pack) ~20 times a second while the
## ragdoll runs (fall, roll, protection, get-up, retry, death); every other device pulls its own copy of the ragdoll toward them
## (this node, child of the remote body). The remote ragdoll is still a physics body, it only follows: walls still stop it.
## Packet: u32 sender ms, hips position (3 f32), then per bone: offset from the hips (3 s16, mm) + rotation (4 s16).

const HEAD := 16
const PER_BONE := 14
const DELAY := 0.07        # s behind the newest packet: room for one late packet
const STALE := 1.0         # s without packets: the ragdoll is on its own again
const SNAP := 0.7          # m hips error: jump instead of pulling (late joiner, lost packets)

var _buf: Array = []       # [sender_t, positions, rotations]
var _offset := INF         # local clock - sender clock (smallest seen)
var _last_in := -100.0
var error_m := 0.0         # hips distance to the owner's pose (tests)


static func pack(rag: RagdollController) -> PackedByteArray:
	var n: int = rag.bones.size()
	var b := PackedByteArray()
	var hips := rag.by_short.get("Hips") as PhysicalBone3D
	if hips == null or n == 0:
		return b
	b.resize(HEAD + n * PER_BONE)
	b.encode_u32(0, Time.get_ticks_msec())
	var h: Vector3 = hips.global_position
	b.encode_float(4, h.x)
	b.encode_float(8, h.y)
	b.encode_float(12, h.z)
	var o := HEAD
	for pb in rag.bones:
		var r: Vector3 = (pb.global_position - h) * 1000.0
		var q: Quaternion = pb.global_basis.get_rotation_quaternion()
		for k in 3:
			b.encode_s16(o + k * 2, clampi(int(r[k]), -32767, 32767))
		var qa: Array[float] = [q.x, q.y, q.z, q.w]
		for k in 4:
			b.encode_s16(o + 6 + k * 2, clampi(int(qa[k] * 32767.0), -32767, 32767))
		o += PER_BONE
	return b


func push(b: PackedByteArray, bone_count: int) -> void:
	if bone_count <= 0 or b.size() != HEAD + bone_count * PER_BONE:
		return
	var h := Vector3(b.decode_float(4), b.decode_float(8), b.decode_float(12))
	if not h.is_finite() or h.length() > 100000.0:
		return
	var t := float(b.decode_u32(0)) / 1000.0
	if not _buf.is_empty() and t <= float(_buf[-1][0]):
		return
	var pos := PackedVector3Array()
	var rot: Array[Quaternion] = []
	for i in bone_count:
		var o := HEAD + i * PER_BONE
		pos.append(h + Vector3(b.decode_s16(o), b.decode_s16(o + 2), b.decode_s16(o + 4)) * 0.001)
		var q := Quaternion(b.decode_s16(o + 6), b.decode_s16(o + 8), b.decode_s16(o + 10), b.decode_s16(o + 12))
		if q.length_squared() < 1.0:
			return
		rot.append(q.normalized())
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_in > STALE:
		_buf.clear()
		_offset = INF
	_offset = minf(_offset, now - t)
	_last_in = now
	_buf.append([t, pos, rot])
	while _buf.size() > 8:
		_buf.pop_front()


func fresh() -> bool:
	return Time.get_ticks_msec() / 1000.0 - _last_in < STALE


func clear() -> void:
	_buf.clear()
	_last_in = -100.0
	_offset = INF


func _ready() -> void:
	process_physics_priority = 100   # after the body scripts: the last word on the velocities


func _physics_process(delta: float) -> void:
	var p := get_parent()
	var rag: RagdollController = p.get("_ragdoll")
	if rag == null or not rag.active or _buf.is_empty() or not fresh():
		return
	var at: float = Time.get_ticks_msec() / 1000.0 - _offset - DELAY
	var a: Array = _buf[0]
	var c: Array = _buf[0]
	for e in _buf:
		a = c
		c = e
		if float(e[0]) >= at:
			break
	var span: float = float(c[0]) - float(a[0])
	var k: float = clampf((at - float(a[0])) / span, 0.0, 1.0) if span > 0.0001 else 1.0
	var n: int = rag.bones.size()
	if (c[1] as PackedVector3Array).size() != n:
		return
	# the local passive layers would fight the received pose
	if rag.soft != null:
		rag.soft.end()
	if rag.brace != null:
		rag.brace.end()
	if rag.roll != null:
		rag.roll.end()
	var hips: int = rag.bones.find(rag.by_short.get("Hips"))
	var snap := false
	for i in n:
		var pb: PhysicalBone3D = rag.bones[i]
		if not pb.is_inside_tree():
			return
		var pos: Vector3 = (a[1][i] as Vector3).lerp(c[1][i], k)
		var rot: Quaternion = (a[2][i] as Quaternion).slerp(c[2][i], k)
		var vel: Vector3 = ((c[1][i] as Vector3) - (a[1][i] as Vector3)) / span if span > 0.0001 and k < 1.0 else Vector3.ZERO
		var err: Vector3 = pos - pb.global_position
		if i == hips:
			error_m = err.length()
			snap = error_m > SNAP
		if snap or err.length() > SNAP:
			PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis(rot), pos))
			err = Vector3.ZERO
		var v: Vector3 = vel + err / maxf(0.05, delta * 2.0)
		v.y += 9.8 * delta
		pb.linear_velocity = v.limit_length(20.0)
		var qe: Quaternion = (rot * pb.global_basis.get_rotation_quaternion().inverse()).normalized()
		if qe.w < 0.0:
			qe = -qe
		var turn := Vector3.ZERO
		if absf(qe.w) < 0.99999:
			turn = qe.get_axis() * qe.get_angle()
		pb.angular_velocity = (turn / maxf(0.06, delta * 2.0)).limit_length(30.0)
