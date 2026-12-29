extends Control
const TreeFind = preload("res://world/TreeFind.gd")
## Six stars (no plate, no outline) arranged in a CIRCLE (a ring, evenly spaced) just under the health bar of the minimap panel (top-left).
## Lit stars = the wanted level (clockwise from the top); they blink while the police lost you (nobody saw you for BLINK_AFTER s:
## the cooldown is running). A star pops when it lights up. The ring follows the health strip's real on-screen position and scale
## (Minimap/HealthStrip), so it stays under it on every phone. Tune with the consts below.

const STAR_R: float = 10.0      # outer radius of one star (px, before the HUD scale)
const RING_R: float = 28.0      # radius of the circle the six stars sit on
const GAP_BELOW: float = 8.0    # px between the health bar and the top of the ring
const BLINK_AFTER: float = 4.0
const LIT := Color(1.0, 0.86, 0.20, 1.0)
const LIT_BLINK := Color(0.35, 0.55, 1.0, 1.0)
const DIM := Color(1.0, 1.0, 1.0, 0.16)
const FALLBACK_CENTER := Vector2(180.0, 232.0)   # used when the minimap is not found

var system: Node = null
var _alpha: float = 0.0
var _pop: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
var _prev: int = 0
var _t: float = 0.0
var _strip: Control = null
var _center := FALLBACK_CENTER
var _scale: float = 1.0


func _process(delta: float) -> void:
	if system == null or not is_instance_valid(system):
		return
	var st: int = int(system.get("stars"))
	var show: bool = st > 0 and not bool(system.call("is_dead"))
	_alpha = move_toward(_alpha, 1.0 if show else 0.0, delta * 4.0)
	for i in 6:
		if i < st and i >= _prev:
			_pop[i] = 1.0
		_pop[i] = maxf(0.0, _pop[i] - delta * 2.4)
	_prev = st
	_t += delta
	visible = _alpha > 0.01
	if visible:
		_locate()
		queue_redraw()


## Finds the health strip of the minimap and puts the ring right under it (centred on the strip).
func _locate() -> void:
	if _strip == null or not is_instance_valid(_strip):
		var mm: Node = TreeFind.find(get_tree(), "Minimap")
		_strip = mm.get_node_or_null("HealthStrip") as Control if mm != null else null
	if _strip == null or not _strip.is_inside_tree():
		_center = FALLBACK_CENTER
		_scale = 1.0
		return
	var gt: Transform2D = _strip.get_global_transform()
	_scale = maxf(0.4, gt.get_scale().x)
	var bottom_mid: Vector2 = gt * Vector2(_strip.size.x * 0.5, _strip.size.y)
	var local: Vector2 = get_global_transform().affine_inverse() * bottom_mid
	_center = local + Vector2(0.0, (GAP_BELOW + RING_R + STAR_R) * _scale)


func _draw() -> void:
	if system == null or _alpha <= 0.01:
		return
	var st: int = int(system.get("stars"))
	var blink: bool = false   # no cooldown any more: the stars stay until the fine is paid
	for i in 6:
		var a: float = -PI * 0.5 + TAU * float(i) / 6.0
		var c: Vector2 = _center + Vector2(cos(a), sin(a)) * RING_R * _scale
		var lit: bool = i < st
		var col: Color = (LIT_BLINK if blink else LIT) if lit else DIM
		col.a *= _alpha
		var k: float = 1.0 + 0.45 * _pop[i] if lit else 1.0
		_star(c, STAR_R * _scale * k, col, lit)


func _star(c: Vector2, r: float, col: Color, filled: bool) -> void:
	var pts := PackedVector2Array()
	for j in 10:
		var a: float = -PI * 0.5 + float(j) * PI / 5.0
		var rr: float = r if j % 2 == 0 else r * 0.45
		pts.append(c + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, col)   # plain stars only: no plate, no black outline
