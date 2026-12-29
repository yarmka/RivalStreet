extends "res://player/movement/MovementModule.gd"
## Adds AirLandModifier to the body (local and remote players).

const Modifier = preload("res://player/movement/AirLandModifier.gd")

var _mod: SkeletonModifier3D


func _on_setup() -> void:
	var sk: Skeleton3D = _p.get("_target_skeleton") as Skeleton3D
	if sk == null:
		enabled = false
		return
	_mod = Modifier.new()
	_mod.name = "AirLand"
	_mod.set("player", _p)
	sk.add_child(_mod)
	for i in sk.get_child_count():
		if sk.get_child(i) is PoseCache:
			sk.move_child(_mod, sk.get_child(i).get_index())
			break


func reset() -> void:
	if _mod != null and is_instance_valid(_mod):
		_mod.call("_clear")


func on_disabled() -> void:
	reset()
	if _mod != null and is_instance_valid(_mod):
		_mod.active = false
