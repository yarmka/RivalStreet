extends Node
## Foam made by things in the water, simulated in a small off-screen 2D texture (512 px = 256 m, wraps round):
## every tick the old foam fades a step and every moving body paints new foam. The water shaders turn the density into bubbles.

const PX := 512
const SIZE := 256.0
const STEP := 0.05
const WaterEffects = preload("res://world/WaterEffects.gd")

static var instance: Node = null

var center := Vector2.ZERO
var _vp: SubViewport
var _paint: Node2D
var _blob: GradientTexture2D
var _stamps: Array = []       # [x, z, radius m, strength]
var _queue: Array = []
var _drift: Array = []      # moving foam: [x, z, vx, vz, radius, strength, life left]
var _t := 0.0


func _ready() -> void:
	instance = self
	_vp = SubViewport.new()
	_vp.size = Vector2i(PX, PX)
	_vp.disable_3d = true
	_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_vp)
	var fade := ColorRect.new()
	fade.size = Vector2(PX, PX)
	fade.color = Color(2.0 / 255.0, 2.0 / 255.0, 2.0 / 255.0, 1.0)   # full foam dies in about 6 s
	var sub := CanvasItemMaterial.new()
	sub.blend_mode = CanvasItemMaterial.BLEND_MODE_SUB
	fade.material = sub
	_vp.add_child(fade)
	_paint = Node2D.new()
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_paint.material = add
	_paint.draw.connect(_draw_stamps)
	_vp.add_child(_paint)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	_blob = GradientTexture2D.new()
	_blob.gradient = g
	_blob.width = 64
	_blob.height = 64
	_blob.fill = GradientTexture2D.FILL_RADIAL
	_blob.fill_from = Vector2(0.5, 0.5)
	_blob.fill_to = Vector2(1.0, 0.5)


func _exit_tree() -> void:
	if instance == self:
		instance = null


func texture() -> Texture2D:
	return _vp.get_texture()


func stamp(at: Vector3, radius: float, strength: float) -> void:
	if _queue.size() < 200:
		_queue.append([at.x, at.z, radius, clampf(strength, 0.0, 1.0)])


## Foam that keeps travelling and widening for a while (the arms of a wake, churned water spreading).
func drift(at: Vector3, vel: Vector3, radius: float, strength: float, life: float) -> void:
	if _drift.size() < 140:
		_drift.append([at.x, at.z, vel.x, vel.z, radius, strength, life])


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		center = Vector2(cam.global_position.x, cam.global_position.z)
	_t += delta
	if _t < STEP:
		return
	_t = minf(_t - STEP, STEP)
	var fx: Node = WaterEffects.instance
	if fx != null:   # every body WaterEffects knows (people, cars, NPCs, helicopters, loose objects)
		for r in fx.get("_recs").values():
			if r.in_water and r.immersion < 0.98 and Vector2(r.pos.x, r.pos.z).distance_to(center) < 100.0:
				var spd := Vector2(r.vel.x, r.vel.z).length()
				if spd > 0.5:
					stamp(r.pos, r.radius * randf_range(0.8, 1.5), clampf(spd * 0.06, 0.05, 0.5))
	for i in range(_drift.size() - 1, -1, -1):
		var d: Array = _drift[i]
		d[6] -= STEP
		if d[6] <= 0.0:
			_drift.remove_at(i)
			continue
		d[0] += d[2] * STEP
		d[1] += d[3] * STEP
		d[4] += 0.35 * STEP
		stamp(Vector3(d[0], 0.0, d[1]), d[4] * randf_range(0.7, 1.3), d[5] * minf(d[6], 1.0) * randf_range(0.3, 1.0))
	_stamps = _queue
	_queue = []
	_paint.queue_redraw()
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _draw_stamps() -> void:
	var k := PX / SIZE
	for s in _stamps:
		var c := Vector2(fposmod(s[0] * k, PX), fposmod(s[1] * k, PX))
		var r: float = maxf(s[2] * k, 1.5)
		for ox in [-PX, 0, PX]:
			for oy in [-PX, 0, PX]:
				var q := c + Vector2(ox, oy)
				if q.x > -r and q.x < PX + r and q.y > -r and q.y < PX + r:
					_paint.draw_texture_rect(_blob, Rect2(q - Vector2(r, r), Vector2(r, r) * 2.0), false, Color(1, 1, 1, s[3]))
