extends Node3D
## Long rubbing against a wall / another car: a steady stream of sparks at the contact, and the paint is scraped off
## along the path (bare metal + primer streaks drawn by an overlay on the painted meshes, so they sit exactly on the body).

const MAX_SEG := 8
const MIN_SPEED := 3.0      # m/s
const LONG_AFTER := 0.18    # seconds of rubbing before it counts as a long scrape

const SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
uniform mat4 car_inv;
uniform vec4 seg[8];   // z0, z1, height, side (+1 / -1, 0 = unused)
uniform float half_w = 0.9;
varying vec3 cp;
void vertex() { cp = (car_inv * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; VERTEX += NORMAL * 0.001; }
float h(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	float a = 0.0;
	for (int i = 0; i < 8; i++) {
		vec4 s = seg[i];
		if (s.w == 0.0 || cp.x * s.w < half_w * 0.6) continue;
		float along = smoothstep(s.x - 0.12, s.x + 0.02, cp.z) * (1.0 - smoothstep(s.y - 0.02, s.y + 0.12, cp.z));
		if (along <= 0.0) continue;
		float line = floor((cp.y - s.z) * 110.0);
		float keep = step(0.45, h(vec2(line, float(i)))) * step(0.25, h(vec2(floor(cp.z * 14.0 + line * 0.37), line)));
		float band = 1.0 - smoothstep(0.03, 0.09, abs(cp.y - s.z));
		a = max(a, along * band * keep);
	}
	if (a < 0.05) discard;
	float n = h(floor(cp.zy * vec2(40.0, 300.0)));
	ALBEDO = mix(vec3(0.55, 0.56, 0.58), vec3(0.16, 0.16, 0.17), step(0.7, n));
	METALLIC = 0.7;
	ROUGHNESS = 0.45;
	ALPHA = a * 0.92;
}
"""

static var _shader: Shader = null

var car: Node3D = null
var _mat: ShaderMaterial = null
var _segs: Array[Vector4] = []
var _sparks: CPUParticles3D = null
var _time := 0.0
var _open := -1      # index of the segment being drawn now
var _painted := false
var _light: OmniLight3D = null


func _physics_process(delta: float) -> void:
	var body := car.get("chassis") as RigidBody3D if car != null else null
	var hit := false
	if body != null and not body.freeze and body.get_contact_count() > 0 and body.linear_velocity.length() >= MIN_SPEED:
		var st := PhysicsServer3D.body_get_direct_state(body.get_rid())
		for i in st.get_contact_count():
			var n := st.get_contact_local_normal(i)
			if n.y >= 0.35:
				continue   # the road
			hit = true
			_time += delta
			if _time >= LONG_AFTER:
				var p := st.get_contact_local_position(i)
				_spark(p, n, body.linear_velocity)
				_scrape(car.to_local(p))
			break
	if _light != null:   # the sparks light the road and the body while they fly, flickering
		_light.light_energy = move_toward(_light.light_energy, 0.0, delta * 14.0)
		_light.visible = _light.light_energy > 0.02
	if not hit:
		_time = 0.0
		_open = -1
		if _sparks != null:
			_sparks.emitting = false
	if _painted:
		_mat.set_shader_parameter("car_inv", Projection(car.global_transform.affine_inverse()))


func _spark(p: Vector3, n: Vector3, v: Vector3) -> void:
	if _sparks == null:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.72, 0.25)
		m.emission_enabled = true
		m.emission = Color(1.0, 0.55, 0.1)
		m.emission_energy_multiplier = 5.0
		m.albedo_color = Color(3.0, 1.9, 0.6)   # over-bright: the bloom picks the streaks up
		var q := BoxMesh.new()
		q.size = Vector3(0.008, 0.07, 0.008)
		q.material = m
		_sparks = CPUParticles3D.new()
		_sparks.mesh = q
		_sparks.amount = 56
		_sparks.lifetime = 0.35
		_sparks.local_coords = false
		_sparks.top_level = true
		_sparks.particle_flag_align_y = true
		_sparks.spread = 28.0
		_sparks.gravity = Vector3(0, -9.8, 0)
		_sparks.scale_amount_min = 0.5
		_sparks.scale_amount_max = 1.5
		add_child(_sparks)
	var back := -v.normalized()
	_sparks.global_position = p
	_sparks.direction = (back + n * 0.45 + Vector3.UP * 0.25).normalized()
	_sparks.initial_velocity_min = 2.0
	_sparks.initial_velocity_max = 3.0 + v.length() * 0.35
	_sparks.emitting = true
	_flash(p + n * 0.15, randf_range(2.0, 3.6))


func _flash(p: Vector3, energy: float) -> void:
	if _light == null:
		_light = OmniLight3D.new()
		_light.light_color = Color(1.0, 0.58, 0.2)
		_light.omni_range = 4.5
		_light.shadow_enabled = false
		_light.top_level = true
		add_child(_light)
	_light.global_position = p
	_light.light_energy = energy
	_light.visible = true


## One hard contact (CarDamage): paint is scraped off where the body was hit, with a flash.
func impact(world_pos: Vector3, sev: float) -> void:
	if car == null or sev < 0.15:
		return
	var lp := car.to_local(world_pos)
	_open = -1
	_scrape(lp)
	_open = -1
	_scrape(lp + Vector3(0.0, 0.12, 0.25))
	_open = -1
	_flash(world_pos + Vector3.UP * 0.3, 2.0 + 4.0 * minf(sev, 1.0))


func _scrape(lp: Vector3) -> void:
	if absf(lp.x) < 0.45:
		return   # nose / tail: only the flanks are streaked
	var side := signf(lp.x)
	if _open >= 0 and _open < _segs.size():
		var s := _segs[_open]
		if s.w == side and absf(s.z - lp.y) < 0.18:
			_segs[_open] = Vector4(minf(s.x, lp.z), maxf(s.y, lp.z), s.z, s.w)
			_push()
			return
	if _segs.size() >= MAX_SEG:
		_segs.pop_front()
	_segs.append(Vector4(lp.z - 0.15, lp.z + 0.15, lp.y, side))
	_open = _segs.size() - 1
	_push()


func _push() -> void:
	if not _painted:
		_paint()
	var a: Array[Vector4] = _segs.duplicate()
	a.resize(MAX_SEG)
	_mat.set_shader_parameter("seg", a)


func _paint() -> void:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_mat.resource_name = "ScrapePaint"
	_painted = true
	for n in car.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var over := mi.material_overlay
		if over != null and over.resource_name != "InnerBack" and over.resource_name != "PaintDamage":
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.get_active_material(s)
			var nm := (String(m.resource_name) if m != null else "") + " " + String(mi.name)
			nm = nm.to_lower()
			if nm.contains("paint") or nm.contains("coloured") or nm.contains("carosserie") or nm.contains("material_692"):   # material_692 = the M4 body paint
				if over != null:
					_mat.next_pass = over   # a damaged car: keep the black inner face
				mi.material_overlay = _mat
				break


func clear() -> void:
	_segs.clear()
	_open = -1
	if _painted:
		_push()
