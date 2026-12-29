extends CanvasLayer
class_name SunFlare
## Lens flare: when the sun is in view (and not hidden behind a wall / tree) a soft glow, a horizontal streak and a
## chain of ghost rings appears, strongest when the sun is near the centre of the screen. Drawn with a few additive
## textured quads, so it costs almost nothing. Created by world/DayNightCycle.gd.
## The light shafts (god rays) are ONE small shader quad around the sun (RAY_SHADER): wide soft beams of uneven width and brightness
## that fade with the distance, instead of the old thin hard-edged wedges that fanned out evenly in every direction and turned.

const RAY_SHADER := """
shader_type canvas_item;
render_mode blend_add, unshaded;
uniform vec2 area = vec2(100.0, 100.0);   // size of the quad (canvas px)
uniform float unit = 1000.0;              // one screen height (canvas px): distances are measured in it
uniform vec3 tint = vec3(1.0, 0.95, 0.85);
uniform float amount = 0.0;
uniform float fine = 1.0;                 // 0 = no thin streaks (low quality)
float hsh(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
// value noise around the circle: `period` cells wrap seamlessly (no seam behind the sun)
float pnoise(float x, float period) {
	float i = floor(x);
	float f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(hsh(mod(i, period)), hsh(mod(i + 1.0, period)), f);
}
void fragment() {
	vec2 d = UV * area - area * 0.5;       // from the sun (the centre of the quad)
	float len = length(d);
	float r = len / unit;
	float u = atan(d.y, d.x) / TAU + 0.5;
	// a few wide beams + medium ones + (high quality) thin ones; the pattern only drifts, it never spins
	float n1 = pnoise(u * 7.0 + TIME * 0.012, 7.0);
	float n2 = pnoise(u * 17.0 - TIME * 0.018 + 3.1, 17.0);
	float n3 = pnoise(u * 41.0 + TIME * 0.025 + 7.7, 41.0);
	float beam = n1 * 0.52 + n2 * 0.33 + n3 * 0.15 * fine + 0.15 * (1.0 - fine) * 0.5;
	beam = smoothstep(0.40, 0.85, beam);
	// strongest near the sun, soft fade, patchy along the beam (haze / leaves), gone before the quad edge
	float fall = exp(-r * 2.2) * smoothstep(0.015, 0.12, r) * (1.0 - smoothstep(0.55, 0.85, r));
	float patchy = 0.65 + 0.35 * pnoise(r * 8.0 + n1 * 5.0 + TIME * 0.05, 1000.0);
	// the shafts show more below the sun (dusty air near the ground) than up in the sky
	float down = 0.6 + 0.4 * smoothstep(-0.6, 0.8, d.y / max(len, 0.001));
	float k = min(beam * fall * patchy * down * amount, 0.30);
	COLOR = vec4(tint, k);
}
"""

var _dn: DayNightCycle   # PERF: typed reference (was Node + has_method/call by name every frame)
var _canvas: Control
var _glow: GradientTexture2D
var _ring: GradientTexture2D
var _target: float = 0.0
var _vis: float = 0.0
var _sun_screen: Vector2 = Vector2.ZERO
var _strength: float = 0.0
var _veil: float = 0.0
var _tint: Color = Color(1.0, 0.95, 0.85)
var _ray_timer: float = 0.0
var _t: float = 0.0
var _fx: int = 2
var _rays: ColorRect
var _ray_mat: ShaderMaterial
var _dust: float = 1.0


var _excl_cache: Array[RID] = []
var _excl_at := 0

func _ready() -> void:
	layer = 4 # above the 3D world, under the vignette (5), HUD (10) and phone (22)
	_dn = get_parent() as DayNightCycle
	_glow = _radial(PackedFloat32Array([0.0, 0.15, 0.5, 1.0]), PackedColorArray([Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.0)]))
	_ring = _radial(PackedFloat32Array([0.0, 0.6, 0.8, 0.95, 1.0]), PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.5), Color(1, 1, 1, 0.05), Color(1, 1, 1, 0.0)]))
	_canvas = Control.new()
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_canvas.material = mat
	_canvas.draw.connect(_draw_flare)
	_canvas.visible = false
	add_child(_canvas)
	var sh := Shader.new()
	sh.code = RAY_SHADER
	_ray_mat = ShaderMaterial.new()
	_ray_mat.shader = sh
	_rays = ColorRect.new()
	_rays.color = Color.WHITE
	_rays.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rays.material = _ray_mat
	_rays.visible = false
	_canvas.add_child(_rays)


func _radial(offsets: PackedFloat32Array, colors: PackedColorArray) -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = offsets
	g.colors = colors
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 128
	t.height = 128
	return t


var _ray_frame: int = 0


func _physics_process(_delta: float) -> void:
	# Is the sun on screen and not blocked? (one ray, only while the sun is above the horizon, every 3rd physics frame)
	_ray_frame += 1
	if _ray_frame % 3 != 0:
		return
	_target = 0.0
	if _dn == null:
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	var sd: Vector3 = _dn.sun_direction()
	if sd.y < 0.01:
		return
	var from: Vector3 = cam.global_position
	var far_point: Vector3 = from + sd * 1000.0
	if cam.is_position_behind(far_point):
		return
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var sp: Vector2 = cam.unproject_position(far_point)
	if sp.x < -vp.x * 0.1 or sp.x > vp.x * 1.1 or sp.y < -vp.y * 0.1 or sp.y > vp.y * 1.1:
		return
	var q := PhysicsRayQueryParameters3D.create(from, from + sd * 600.0)
	if Time.get_ticks_msec() >= _excl_at:
		_excl_at = Time.get_ticks_msec() + 1000
		_excl_cache.clear()
		for p in get_tree().get_nodes_in_group("player"):
			if p is CollisionObject3D:
				_excl_cache.append((p as CollisionObject3D).get_rid())
	q.exclude = _excl_cache
	var hit: Dictionary = cam.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		_target = 1.0
		_sun_screen = sp


func _process(delta: float) -> void:
	_t += delta
	if _dn != null:
		_fx = _dn.fx_quality()
	_vis = lerpf(_vis, _target, 1.0 - exp(-9.0 * delta))
	if _target > 0.5:
		var cam: Camera3D = get_viewport().get_camera_3d()
		if cam != null and _dn != null:
			var sd: Vector3 = _dn.sun_direction()
			_sun_screen = cam.unproject_position(cam.global_position + sd * 1000.0)
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var d: float = (_sun_screen - vp * 0.5).length() / (vp.length() * 0.5)
	var f: float = clampf(1.0 - d, 0.0, 1.0)
	var sy: float = 0.0
	if _dn != null:
		sy = _dn.sun_direction().y
		_tint = _dn.sun_color()
	var low_fade: float = smoothstep(0.0, 0.06, sy)
	if _dn != null:
		low_fade *= 1.0 - smoothstep(0.1, 0.5, _dn.overcast_amount()) # no flare under rain clouds
	_strength = _vis * (0.30 + 0.70 * pow(f, 0.8)) * low_fade
	_veil = _vis * pow(f, 3.0) * low_fade
	_canvas.visible = _strength > 0.004
	_dust = 1.0 + 1.6 * (1.0 - smoothstep(0.0, 0.30, sy))   # sun low and dusty: warmer, stronger shafts
	if _canvas.visible:
		_canvas.queue_redraw()
		_update_rays(vp)
	elif _rays != null:
		_rays.visible = false


## Places the shaft quad (1.7 screen heights wide, centred on the sun) and feeds the shader.
func _update_rays(vp: Vector2) -> void:
	if _rays == null:
		return
	if _fx < 1:
		_rays.visible = false
		return
	var side: float = vp.y * 1.7
	_rays.visible = true
	_rays.size = Vector2(side, side)
	_rays.position = _sun_screen - Vector2(side, side) * 0.5
	var col: Color = Color(_tint.r, _tint.g * 0.95, _tint.b * 0.82)
	_ray_mat.set_shader_parameter("area", Vector2(side, side))
	_ray_mat.set_shader_parameter("unit", vp.y)
	_ray_mat.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
	_ray_mat.set_shader_parameter("amount", _strength * 0.14 * _dust)
	_ray_mat.set_shader_parameter("fine", 1.0 if _fx >= 2 else 0.0)


func _blit(tex: Texture2D, pos: Vector2, radius: float, color: Color) -> void:
	_canvas.draw_texture_rect(tex, Rect2(pos - Vector2(radius, radius), Vector2(radius, radius) * 2.0), false, color)


func _draw_flare() -> void:
	var vp: Vector2 = _canvas.size
	var c: Vector2 = vp * 0.5
	var sun: Vector2 = _sun_screen
	var s: float = _strength
	var col: Color = Color(_tint.r, _tint.g * 0.97, _tint.b * 0.9)
	# soft veil over the whole view when looking straight at the sun
	_canvas.draw_rect(Rect2(Vector2.ZERO, vp), Color(col.r, col.g, col.b, _veil * 0.02))
	# core glow + wide halo
	_blit(_glow, sun, vp.y * 0.30, Color(col.r, col.g, col.b, s * 0.14))
	_blit(_glow, sun, vp.y * 0.07, Color(1.0, 0.98, 0.94, s * 0.45))
	# anamorphic streak
	_canvas.draw_texture_rect(_glow, Rect2(sun - Vector2(vp.x * 0.25, vp.y * 0.008), Vector2(vp.x * 0.50, vp.y * 0.016)), false, Color(col.r, col.g, col.b, s * 0.12))
	# light shafts: see RAY_SHADER (a child quad, _update_rays); here only the warm veil of a low, dusty sun
	if _fx >= 1:
		_canvas.draw_rect(Rect2(Vector2.ZERO, vp), Color(col.r, col.g * 0.9, col.b * 0.7, _veil * 0.03 * _dust))
	# ghosts mirrored through the screen centre
	var axis: Vector2 = c - sun
	var ghosts: Array = [
		[0.35, 0.050, false, Color(1.0, 0.75, 0.45), 0.20],
		[0.62, 0.032, true, Color(0.55, 0.80, 1.0), 0.22],
		[1.00, 0.085, true, Color(1.0, 0.85, 0.55), 0.16],
		[1.35, 0.040, false, Color(0.70, 1.0, 0.75), 0.18],
		[1.80, 0.120, true, Color(1.0, 0.60, 0.75), 0.12],
	]
	for g in ghosts:
		var pos: Vector2 = sun + axis * float(g[0])
		var tex: Texture2D = _ring if bool(g[2]) else _glow
		var gc: Color = g[3]
		_blit(tex, pos, vp.y * float(g[1]), Color(gc.r, gc.g, gc.b, s * float(g[4]) * 0.4))
	# two hexagon ghosts (the shape of a camera aperture): faint, on the same axis
	if _fx >= 2:
		for hx in [[0.5, 0.045, Color(0.6, 0.85, 1.0)], [1.15, 0.065, Color(1.0, 0.8, 0.5)]]:
			var hp: Vector2 = sun + axis * float(hx[0])
			var hr: float = vp.y * float(hx[1])
			var hc: Color = hx[2]
			var pts := PackedVector2Array()
			for k in 6:
				var ha: float = float(k) / 6.0 * TAU + 0.5236
				pts.append(hp + Vector2(cos(ha), sin(ha)) * hr)
			_canvas.draw_colored_polygon(pts, Color(hc.r, hc.g, hc.b, s * 0.05))
