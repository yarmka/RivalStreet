extends "res://world/net/NetBuilding.gd"


## كل نبضة إرسال: موقع ودوران درونّي (إذا تحرك) أو نبضة كل ~0.25 ث (للي دخل متأخراً). لما يختفي الدرون أرسل «انتهى».
func _send_drone(_beat: bool) -> void:
	var ds := get_tree().get_first_node_in_group("drone_system")
	var d: Node = ds.call("drone") if ds != null and ds.has_method("drone") else null
	if d != null and is_instance_valid(d) and not bool(d.call("is_dead")):
		var tilt: Variant = d.get("_tilt")
		var xf: Transform3D = (tilt as Node3D).global_transform if tilt is Node3D else (d as Node3D).global_transform
		var pos: Vector3 = (d as Node3D).global_position
		var q: Quaternion = Quaternion(xf.basis.orthonormalized())
		_drone_tick += 1
		var moved: bool = pos.distance_squared_to(_drone_last_pos) > 0.0004 or q.angle_to(_drone_last_q) > 0.004
		if not (moved or not _drone_sent or _drone_tick >= 5):
			return
		_drone_tick = 0
		_drone_last_pos = pos
		_drone_last_q = q
		_drone_sent = true
		var vel: Vector3 = d.get("vel") if d.get("vel") is Vector3 else Vector3.ZERO
		_drone_state.rpc(NetInterp.clock(), pos, q, vel)
	elif _drone_sent:
		_drone_sent = false
		_drone_last_pos = Vector3.INF
		_drone_gone.rpc()


@rpc("any_peer", "call_remote", "unreliable_ordered", 6)
func _drone_state(ts: float, pos: Vector3, q: Quaternion, vel: Vector3) -> void:
	if not _build_sender_ok() or not is_finite(ts) or not pos.is_finite() or not q.is_finite() or q.length_squared() < 0.01 or not vel.is_finite():
		return
	var id := multiplayer.get_remote_sender_id()
	var dp: Node3D = _drone_puppets.get(id)
	if dp == null or not is_instance_valid(dp):
		var sc := get_tree().current_scene
		if sc == null:
			return
		dp = DronePuppet.new()
		sc.add_child(dp)
		_drone_puppets[id] = dp
	dp.call("net_set", ts, pos, q.normalized(), vel.limit_length(80.0))


@rpc("any_peer", "call_remote", "reliable", 9)
func _drone_gone() -> void:
	if not _build_sender_ok():
		return
	_free_drone_puppet(multiplayer.get_remote_sender_id())


func _free_drone_puppet(id: int) -> void:
	var dp: Node = _drone_puppets.get(id)
	_drone_puppets.erase(id)
	if dp != null and is_instance_valid(dp):
		dp.queue_free()
