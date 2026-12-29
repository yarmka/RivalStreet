extends Node
## يجيب القارب لأقرب ماء عميق من اللاعب (بطاقة "قارب" في تطبيق السيارات). كيبورد: N.
## يتضاف من RivalTerrain (ابن للخريطة)، وmap = RivalTerrain (نستخدم height_at).

const MIN_DIST := 6.0        # ما يطلع فوق اللاعب
const MAX_DIST := 250.0

var map: Node3D
var boat: RigidBody3D


func _ready() -> void:
	add_to_group("boat_system")


func _player() -> CharacterPlayer:
	return get_tree().get_first_node_in_group("player") as CharacterPlayer


func _can_call(p: CharacterPlayer) -> bool:
	return p != null and p.is_visible_in_tree() and not p.car_busy and not p.is_dead() and not p.is_down() \
			and get_viewport() == get_tree().root


func _unhandled_key_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).physical_keycode == KEY_N:
		call_boat()


func _deep(x: float, z: float) -> bool:
	if map.height_at(x, z) > -2.0:
		return false
	for off in [Vector2(5, 0), Vector2(-5, 0), Vector2(0, 5), Vector2(0, -5)]:
		if map.height_at(x + off.x, z + off.y) > -1.0:
			return false
	return true


func request_boat(callback: Callable) -> void:
	var msg := call_boat()
	callback.call({"ok": msg == "", "msg": msg})


## يرجّع نص الخطأ، أو فاضي إذا نجح.
func call_boat() -> String:
	var p := _player()
	if not _can_call(p) or not is_instance_valid(boat):
		return "غير متاح الآن"
	var from := p.global_position
	var r := MIN_DIST
	while r <= MAX_DIST:
		var steps := maxi(16, int(TAU * r / 6.0))
		for k in steps:
			var a := TAU * k / steps
			var x := from.x + cos(a) * r
			var z := from.z + sin(a) * r
			if _deep(x, z):
				# جنبه لجهة اللاعب عشان يركب بسهولة
				boat.global_transform = Transform3D(Basis(Vector3.UP, -a), Vector3(x, -0.2, z))
				boat.linear_velocity = Vector3.ZERO
				boat.angular_velocity = Vector3.ZERO
				boat.sleeping = false
				boat.reset_physics_interpolation()
				return ""
		r += 4.0
	return "ما فيه ماء عميق قريب"
