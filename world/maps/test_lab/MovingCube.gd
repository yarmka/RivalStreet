extends AnimatableBody3D
## Test map: a cube that goes back and forth fast. Its velocity is in the meta "move_velocity" (read by the slide impact).

var from: Vector3
var to: Vector3
var speed: float = 7.0
var phase: float = 0.0
static var speed_scale: float = 1.0


func _ready() -> void:
	sync_to_physics = false


func _physics_process(delta: float) -> void:
	var length: float = from.distance_to(to)
	if length < 0.1:
		return
	phase = fposmod(phase + speed * speed_scale * delta, length * 2.0)
	var along: float = phase if phase <= length else length * 2.0 - phase
	var dir: Vector3 = (to - from) / length
	position = from + dir * along
	set_meta("move_velocity", dir * speed * speed_scale * (1.0 if phase <= length else -1.0))
