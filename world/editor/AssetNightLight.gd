extends OmniLight3D
## Light of a placed asset: on only at night (follows the map's DayNightCycle).

var _wait := 0.0


func _ready() -> void:
	shadow_enabled = false
	_update()


func _process(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		_update()


func _update() -> void:
	_wait = 1.0
	var sky := get_tree().get_first_node_in_group("day_night")
	visible = sky == null or (sky.call("_sun_dir") as Vector3).y < -0.02
