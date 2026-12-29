extends Node
## The FPV strike drone service. The military app (phone) calls  request_drone(callback)  from the "نشر" button;
## callback gets {"ok": bool, "msg": String}.
## Section 3: the drone is created far away and high, on the side the player's camera is NOT looking at, flies to the player
## (avoiding obstacles, see Drone.gd), hovers above him, and the eye button (TouchControls) appears.
## Pressing the eye button emits eye_pressed: section 4 uses it for the cinematic switch to the drone camera.

signal eye_pressed
## Section 6: the drone exploded (point, normal). Section 7 starts the screen jamming + the return to the player from this.
signal drone_exploded(point: Vector3, normal: Vector3)

const ExplosionFx = preload("res://weapons/ExplosionFx.gd")

const SPAWN_DIST := 90.0         # horizontal distance of the start point behind the player's view
const CRUISE_ABOVE := 40.0       # start / cruise height above the player (it is raised above roofs at the start point)

var _drone: FpvDrone
var _view: DroneView
var _pending: Array[Callable] = []
var _tc: Node
var _check := 0.0


func _ready() -> void:
	add_to_group("drone_system")
	_view = DroneView.new()
	add_child(_view)
	eye_pressed.connect(_on_eye)


## The drone view (section 4): cinematic switch to the drone camera. Sections 5-7 use it to end the flight (view().leave()).
func view() -> DroneView:
	return _view


func _on_eye() -> void:
	if _view != null and drone() != null:
		_view.enter(_drone)


## Map change (MainMenu._isolate_world): the drone view is closed at once (camera + controls back to the player) and the drone is removed.
func stash_all() -> void:
	_pending.clear()
	if _view != null and _view.is_active():
		_view.leave(true)
	var d := drone()
	if d != null:
		d.queue_free()


## The drone that is alive now (or null).
func drone() -> FpvDrone:
	return _drone if is_instance_valid(_drone) else null


## true while the player is looking through the drone (entering, flying, falling, jamming, returning): the helicopter cannot be called then.
func is_busy() -> bool:
	return _view != null and _view.is_active()


## Answered on the next physics frame (flight start uses physics queries).
func request_drone(callback: Callable) -> void:
	if false:   # the FPS team map: no vehicles
		if callback.is_valid():
			callback.call({"ok": false, "msg": "غير متاح في هذا الماب"})
		return
	if false:   # inside a mining cave: no vehicles / drones
		if callback.is_valid():
			callback.call({"ok": false, "msg": "لا يمكن الطلب داخل المنجم"})
		return
	_pending.append(callback)


func _physics_process(_d: float) -> void:
	if _pending.is_empty():
		return
	var cbs := _pending.duplicate()
	_pending.clear()
	var res := _do_request()
	for cb in cbs:
		if cb.is_valid():
			cb.call(res)


func _process(delta: float) -> void:
	_check += delta
	if _check < 0.3:
		return
	_check = 0.0
	if drone() == null:
		return
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	if p != null and _drone.is_hovering() and not (_view != null and _view.is_active()):
		var tc := _controls()
		if tc != null and tc.has_method("set_drone_ready"):
			tc.call("set_drone_ready", not p.car_busy and not p.is_dead())   # no eye button while the player sits in a car / the helicopter
	if p == null or (p.is_dead() and not (_view != null and _view.is_active())):   # the player died: the drone is gone with him (unless he died INSIDE it: it crashes first, DroneView runs that)
		_drone.queue_free()


func _do_request() -> Dictionary:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	if p == null or p.is_dead():
		return {"ok": false, "msg": "غير متاح الآن"}
	if p.car_busy:
		return {"ok": false, "msg": "أنت داخل مركبة"}
	var cur := drone()
	if cur != null:
		if cur.is_piloted() or (_view != null and _view.is_active()):
			return {"ok": false, "msg": "الدرون قيد التحكم"}
		if cur.is_hovering():
			return {"ok": true, "msg": "الدرون فوقك"}
		return {"ok": false, "msg": "الدرون في الطريق إليك"}

	# start point: behind the camera (never in front of the player's eyes), high above everything under it
	var cam := get_viewport().get_camera_3d()
	var fwd := -cam.global_transform.basis.z if cam != null else -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var start := p.global_position - fwd * SPAWN_DIST
	var cruise_y := p.global_position.y + CRUISE_ABOVE
	var space := get_viewport().world_3d.direct_space_state
	var rq := PhysicsRayQueryParameters3D.create(Vector3(start.x, cruise_y + 400.0, start.z), Vector3(start.x, p.global_position.y - 50.0, start.z), 1)
	var top := space.intersect_ray(rq)
	if not top.is_empty():
		cruise_y = maxf(cruise_y, (top["position"] as Vector3).y + 10.0)   # a building under the start point: start above its roof
	start.y = cruise_y

	var d := FpvDrone.new()
	d.setup(p, start, cruise_y)
	add_child(d)
	_drone = d
	d.arrived.connect(_on_arrived)
	d.impact.connect(_on_impact.bind(d))
	d.tree_exited.connect(_on_gone)
	_bind_controls()
	return {"ok": true, "msg": "الدرون أقلعت"}


func _controls() -> Node:
	if _tc == null or not is_instance_valid(_tc):
		_tc = get_tree().get_first_node_in_group("touch_controls")
	return _tc


func _bind_controls() -> void:
	var tc := _controls()
	if tc != null and not tc.is_connected("button_pressed", _on_button):
		tc.connect("button_pressed", _on_button)


func _on_arrived() -> void:
	var tc := _controls()
	if tc != null and tc.has_method("set_drone_ready"):
		tc.call("set_drone_ready", true)


func _on_gone() -> void:
	var tc := _controls()
	if tc != null and tc.has_method("set_drone_ready"):
		tc.call("set_drone_ready", false)


func _on_button(id: String) -> void:
	if id == "d_eye" and drone() != null and _drone.is_hovering():
		eye_pressed.emit()


## Section 6: the drone touched something -> the same blast as an RPG rocket (effects, sound, damage, push, shake, network),
## then the drone is destroyed. One blast only, even if the physics reports two contacts in the same frame.
func _on_impact(point: Vector3, normal: Vector3, _speed: float, d: FpvDrone) -> void:
	if d == null or not is_instance_valid(d) or d.is_dead() or not d.is_piloted():
		return
	var root := get_tree().current_scene
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	var pos := point + n * 0.05
	d.destroy()   # first: no second explosion, and the camera never stays on a dead drone
	ExplosionFx.explode(root, pos, n, true, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1)   # exactly like Rocket._detonate (offline / host = 1)
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", pos, n)
	if _view != null:
		_view.on_drone_exploded()   # section 7: jamming, then the camera flies back to the player
	drone_exploded.emit(pos, n)
