extends CanvasLayer
## Ragdoll test buttons of the admin test map (local player only).

const Lab = preload("res://world/maps/test_lab/TestLab.gd")

var _list: Control
var _status: Label
var _god: bool = true
var _busy: bool = false


func _ready() -> void:
	layer = 100   # over the touch controls, under the pause menu (128)
	var open := _button("اختبارات", _toggle_list)
	open.position = Vector2(12, 170)
	add_child(open)
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(12, 228)
	scroll.size = Vector2(430, maxf(get_viewport().get_visible_rect().size.y - 240.0, 200.0))   # fits the 512 px high phone layout, scrolls
	add_child(scroll)
	_list = scroll
	var box := VBoxContainer.new()
	scroll.add_child(box)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 18)
	box.add_child(_status)
	var grid := GridContainer.new()
	grid.columns = 2
	box.add_child(grid)
	for row in [
		["دفع للأمام", func(): _push(0.0, 3.0)], ["دفع للخلف", func(): _push(180.0, 3.0)],
		["دفع يمين", func(): _push(-90.0, 3.0)], ["دفع يسار", func(): _push(90.0, 3.0)],
		["طيحة وهو يركض", func(): _push(0.0, 7.0)], ["ضربة قوية (ارتخاء)", func(): _push(180.0, 13.0)],
		["انفجار", _blast], ["صدمة سيارة", _car_hit],
		["سقوط 3 م (مرتخي)", func(): _drop(3.0)], ["سقوط 8 م (طبيعي)", func(): _jump_down(8.0)],
		["على الجدار", func(): _at("wall", 4.5)], ["من الدرج", func(): _at("stairs", 3.0)],
		["من المنحدر", func(): _at("ramp", 3.0)], ["موت", _die],
		["نهوض الحين", _getup], ["وقوف فوري", _stand],
		["حماية الجسم: شغالة", _toggle_brace], ["تعب: 0%", _cycle_fatigue],
		["حصانة: شغالة", _toggle_god], ["تصوير بطيء: لا", _toggle_slow],
		["رجوع للبداية", func(): _teleport("start")],
		["زحلقة الحين", _slide_now], ["سرعة المكعبات", _cube_speed],
		["منحدر 10", func(): _teleport("slide10")], ["منحدر 20", func(): _teleport("slide20")],
		["منحدر 35", func(): _teleport("slide35")], ["منحدر وجدار", func(): _teleport("slidewall")],
		["مكعبات جنب", func(): _teleport("cube_side")], ["مكعب قدام", func(): _teleport("cube_front")],
		["جدار 45", func(): _teleport("angle45")], ["جدار 70", func(): _teleport("angle70")],
		["عمود", func(): _teleport("pole")], ["زاوية", func(): _teleport("corner")],
		["ممر اليد", func(): _teleport("corridor")],
	]:
		grid.add_child(_button(row[0], row[1]))
	_list.visible = false


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	RagdollBrace.test_off = false
	var p := _player()
	if p != null and p.health != null:
		p.health.invulnerable = false


func _process(_d: float) -> void:
	var p := _player()
	if p == null or p.health == null:
		return
	p.health.invulnerable = _god
	if _list.visible:
		var motor: Object = p._mv_hub.get_module("motor") if p._mv_hub != null else null
		var state := "ميت" if p.is_dead() else ("طايح" if p.is_down() else "واقف")
		_status.text = "%s | الصحة %d | القوة %.2f" % [state, int(p.health.health), float(motor.call("strength")) if motor != null else 1.0]


func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(205, 48)
	b.add_theme_font_size_override("font_size", 18)
	if action.get_method() == "_toggle_brace" or action.get_method() == "_cycle_fatigue" or action.get_method() == "_toggle_god" or action.get_method() == "_toggle_slow":
		b.pressed.connect(action.bind(b))
	else:
		b.pressed.connect(action)
	return b


## Starts a slide from where the player stands, without having to run first.
func _slide_now() -> void:
	var p := _player()
	if p == null or p._move_sys == null or p.is_dead() or p.is_down():
		return
	var forward: Vector3 = -p._character_basis().z
	p.velocity = Vector3(forward.x, 0.0, forward.z).normalized() * 7.0
	p._move_sys._slide_cool = 0.0
	p._move_sys.try_slide()


func _cube_speed() -> void:
	var steps: Array[float] = [1.0, 1.5, 2.0, 0.0, 0.5]
	Lab.MovingCube.speed_scale = steps[(steps.find(Lab.MovingCube.speed_scale) + 1) % steps.size()]
	_status.text = "سرعة المكعبات x%.1f" % Lab.MovingCube.speed_scale


func _toggle_list() -> void:
	_list.visible = not _list.visible


func _player() -> CharacterPlayer:
	return get_tree().get_first_node_in_group("player") as CharacterPlayer


## Alive, on his feet and not in a vehicle.
func _ready_player() -> CharacterPlayer:
	var p := _player()
	if p == null or p.is_dead() or p.car_busy or _busy:
		return null
	if p.is_down():
		p._end_knock()
	return p


func _facing(p: CharacterPlayer) -> Vector3:
	var f: Vector3 = p.visual_root.global_basis.z
	f.y = 0.0
	return f.normalized()


func _knock(p: CharacterPlayer, launch: Vector3, secs: float = 3.0) -> void:
	p._begin_knock(launch, Vector3.ZERO, secs)


func _push(angle: float, speed: float) -> void:
	var p := _ready_player()
	if p != null:
		_knock(p, _facing(p).rotated(Vector3.UP, deg_to_rad(angle)) * speed)


func _blast() -> void:
	var p := _ready_player()
	if p == null:
		return
	var from: Vector3 = p.global_position + _facing(p) * 1.5
	_knock(p, Vector3(0, 1.0, 0))
	if p._ragdoll != null:
		p._ragdoll.blast(from, 9.0, 6.0)


func _car_hit() -> void:
	var p := _ready_player()
	if p == null:
		return
	p.health.invulnerable = false   # vehicle_hit ignores an invulnerable body
	p.health.health = p.health.max_health
	p.vehicle_hit(35.0, -_facing(p), 9.0)
	p.health.invulnerable = _god


func _drop(height: float) -> void:
	var p := _ready_player()
	if p == null:
		return
	p.global_position += Vector3.UP * height
	p.reset_physics_interpolation()
	_busy = true
	await get_tree().physics_frame
	_busy = false
	_knock(p, _facing(p) * 1.0)
	p._fall_knock = true
	p._fk_prev_v = Vector3.ZERO
	p._fk_cool = 0.3


func _jump_down(height: float) -> void:
	var p := _ready_player()
	if p != null:
		p.global_position += Vector3.UP * height
		p.reset_physics_interpolation()


func _teleport(spot: String) -> CharacterPlayer:
	var p := _ready_player()
	if p == null:
		return null
	var dir: Vector3 = Lab.SPOTS[spot][1]
	p.velocity = Vector3.ZERO
	p.global_position = Lab.SPOTS[spot][0]
	p.visual_root.global_rotation.y = atan2(dir.x, dir.z)
	p.reset_physics_interpolation()
	return p


func _at(spot: String, speed: float) -> void:
	var p := _teleport(spot)
	if p == null:
		return
	_busy = true
	for i in 3:
		await get_tree().physics_frame
	_busy = false
	_knock(p, (Lab.SPOTS[spot][1] as Vector3) * speed, 3.5)


func _die() -> void:
	var p := _ready_player()
	if p == null:
		return
	p.health.invulnerable = false
	p.take_damage(100000.0, -_facing(p))


func _getup() -> void:
	var p := _player()
	if p != null and p.is_down() and not p.is_dead():
		p._begin_getup()


func _stand() -> void:
	var p := _player()
	if p != null and p.is_down() and not p.is_dead():
		p._end_knock()


func _toggle_brace(b: Button) -> void:
	RagdollBrace.test_off = not RagdollBrace.test_off
	b.text = "حماية الجسم: " + ("طافية" if RagdollBrace.test_off else "شغالة")


func _cycle_fatigue(b: Button) -> void:
	var p := _player()
	var motor: Object = p._mv_hub.get_module("motor") if p != null and p._mv_hub != null else null
	if motor == null:
		return
	var next: float = 0.0 if float(motor.get("fatigue")) > 0.75 else float(motor.get("fatigue")) + 0.5
	motor.set("fatigue", minf(next, 1.0))
	b.text = "تعب: %d%%" % int(minf(next, 1.0) * 100.0)


func _toggle_god(b: Button) -> void:
	_god = not _god
	b.text = "حصانة: " + ("شغالة" if _god else "طافية")


func _toggle_slow(b: Button) -> void:
	var lan: Node = get_tree().get_first_node_in_group("lan_net")
	if lan != null and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		return   # slow motion is for playing alone only
	Engine.time_scale = 1.0 if Engine.time_scale < 0.9 else 0.25
	b.text = "تصوير بطيء: " + ("نعم" if Engine.time_scale < 0.9 else "لا")
