extends "res://world/net/NetBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func rooms() -> Array:
	return []


func _hello(pw: String, pname: String, proto: int = 0) -> void:
	pass


func _challenge(nonce: String) -> void:
	pass


func _fps_reset() -> void:
	pass


func _fps_state(d: Dictionary) -> void:
	pass


func _avatar(bytes: PackedByteArray) -> void:
	pass


func _menu() -> Node:
	return null


func _kick_resync() -> void:
	pass


func _heli_pos_for(id: int, pos: Vector3) -> Vector3:
	return Vector3.ZERO


func _later(id: int, f: Callable, ts: float = -1.0) -> void:
	pass


func _shot_fx(id: int, from: Vector3, to: Vector3) -> void:
	pass


func _state_interval() -> float:
	return 0.05


func _ready_to_send() -> bool:
	return false


func _sync_damage(acc: Dictionary) -> void:
	pass


func _world_state() -> Dictionary:
	return {}


func _world_set(d: Dictionary) -> void:
	pass


func _b_snapshot(db: Dictionary) -> void:
	pass


func _vein_snapshot_data() -> Dictionary:
	return {}


func _vein_snapshot(d: Dictionary) -> void:
	pass


func _flush_pending_net(delta: float) -> void:
	pass


func _free_drone_puppet(id: int) -> void:
	pass


func _make_avatar(pname: String) -> CharacterPlayer:
	return null


func _on_peer_left(id: int) -> void:
	pass


func _hide_stale_lasers() -> void:
	pass


func is_online() -> bool:
	return false
