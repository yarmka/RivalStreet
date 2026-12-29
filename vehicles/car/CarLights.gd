extends "res://vehicles/car/CarHud.gd"

const LampBank = preload("res://boot/MeshBank.gd")   # baked mesh reads (boot/MeshBank.gd)
const HeadProfile = preload("res://vehicles/fx/HeadlightProfile.gd")   # procedural low-beam pattern (cut-off line, wide flat beam)

## ---- BMW M5 tail lamp (M5_TAIL_SHADER in CarBase.gd): a plain red light, always on and steady (no start-up animation). Only car_id "m5" ever fills _m5_mats.
const M5_IDLE_TAIL := 0.70       # the M5 tail lamp glows red at this level all the time (brake = 1.0)
var _m5_mats: Array[ShaderMaterial] = []
var _broken_lamps := {}   # لمبات مكسورة (M5LampBreak): الميش -> true، ما يرجع لها توهج


## tail lamp level 0..1: brake = 1, else the lights level; the M5 tail is a steady red light at M5_IDLE_TAIL (off only when burnt / wrecked)
func _tail_level() -> float:
	if _brake_on:
		return 1.0
	var l := 0.30 if _lights_on else 0.0
	if not _m5_mats.is_empty() and not _burnt and _wrecked_t <= 0.0:
		l = maxf(l, M5_IDLE_TAIL)
	return l


func _meshes_of(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n == null:
		return out
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.find_children("*", "MeshInstance3D", true, false):
		out.append(c as MeshInstance3D)
	return out


## union box (car metres) of the named model parts, or an empty AABB when none exists
func _parts_box(names: Array) -> AABB:
	var box := AABB()
	var first := true
	for nm in names:
		var n := _model.find_child(String(nm), true, false) as Node3D
		if n == null:
			continue
		_head_or_tail_collect(String(nm), n)
		var a := _aabb_of(n)
		box = a if first else box.merge(a)
		first = false
	return box


func _head_or_tail_collect(_nm: String, _n: Node3D) -> void:
	pass   # (the lamp meshes are collected by _collect_lamps)


func _glow_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = c
	m.no_depth_test = false
	return m


func _build_extras() -> void:
	# the lamps sit where the model's own lamps are (found by the glb node names), mirrored left / right
	_collect_lamps()
	# head lamps: BMW has named nodes (box of the lamp), the Supra has one "Lights" mesh for both ends (front / rear cluster of its vertices)
	var hpos: Array[Vector3] = []
	var hb := _parts_box(["headlight", "headglass"])
	if hb.size.x > 0.01 and hb.end.z > 1.2:
		var hx := clampf(hb.size.x * 0.5 - 0.22 if hb.size.x > 0.9 * SIZE_MULT else absf(hb.get_center().x), 0.4 * SIZE_MULT, 0.85 * SIZE_MULT)
		hpos = [Vector3(hx, hb.get_center().y, hb.end.z - 0.05), Vector3(-hx, hb.get_center().y, hb.end.z - 0.05)]
	else:
		hpos = _lamp_centers(_head_src, true)
		if hpos.size() == 2:
			hpos[0] = hpos[0] - Vector3(0.0, 0.0, 0.05)
			hpos[1] = hpos[1] - Vector3(0.0, 0.0, 0.05)
		else:
			var lx := float(_prof.get("lamp_x", 0.62)) * SIZE_MULT   # profile keys lamp_x / lamp_hz: where the glb has no lamp meshes (armored)
			var lz := float(_prof.get("lamp_hz", 2.2)) * SIZE_MULT
			hpos = [Vector3(lx, float(_prof["lamp_hy"]) * SIZE_MULT, lz), Vector3(-lx, float(_prof["lamp_hy"]) * SIZE_MULT, lz)]
	if bool(_prof.get("lamp_force_y", false)):   # the mesh centre is off: keep x / z from the model, take the height from the profile
		for hi_ in hpos.size():
			hpos[hi_] = Vector3(hpos[hi_].x, float(_prof["lamp_hy"]) * SIZE_MULT, hpos[hi_].z)
	for hp in hpos:
		var l := SpotLight3D.new()
		l.position = hp
		l.rotation.y = PI            # a spot shines along -Z: turn it to the car's front (+Z)
		l.rotation.x = deg_to_rad(-4.0)
		l.spot_range = 55.0
		l.spot_angle = 38.0              # a little wider: the projector pattern fades to black before the edge of the cone
		l.spot_angle_attenuation = 0.8
		l.light_projector = HeadProfile.low_beam()   # low-beam pattern: sharp cut-off line, wide flat beam, hot spot under the line
		l.light_energy = 7.0 * HeadProfile.LIGHT_GAIN
		l.light_color = Color(1.0, 0.95, 0.82)
		l.shadow_enabled = false
		l.distance_fade_enabled = true   # far cars (traffic) stop lighting the scene: every spot costs per-pixel work on all meshes in its 55 m cone
		l.distance_fade_begin = 20.0   # was 28/12: fewer head-lamp cones alive at once (each costs per-pixel work on every mesh it touches)
		l.distance_fade_length = 8.0
		l.visible = false
		add_child(l)
		_lights.append(l)
		_make_flare(hp + Vector3(0.0, 0.0, 0.06), 0, Vector3(0, 0, 1), Color(1.0, 0.93, 0.75), 0.75)
		_flares[_flares.size() - 1]["lamp"] = _lights.size() - 1   # which head lamp this glow belongs to (a smashed lamp loses its own glow)
		_make_beam(hp)
	var tpos: Array[Vector3] = []
	var tb := _parts_box(["tail", "tailglass"])
	if tb.size.x > 0.01 and tb.position.z < -1.2:
		var tx := clampf(tb.size.x * 0.5 - 0.2 if tb.size.x > 0.9 * SIZE_MULT else absf(tb.get_center().x), 0.4 * SIZE_MULT, 0.85 * SIZE_MULT)
		tpos = [Vector3(tx, tb.get_center().y, tb.position.z + 0.05), Vector3(-tx, tb.get_center().y, tb.position.z + 0.05)]
	else:
		tpos = _lamp_centers(_tail_src, false)
		if tpos.size() == 2:
			tpos[0] = tpos[0] + Vector3(0.0, 0.0, 0.05)
			tpos[1] = tpos[1] + Vector3(0.0, 0.0, 0.05)
		else:
			var tx2 := float(_prof.get("lamp_tx", 0.62)) * SIZE_MULT   # profile keys lamp_tx / lamp_tz
			var tz2 := -float(_prof.get("lamp_tz", 2.2)) * SIZE_MULT
			tpos = [Vector3(tx2, float(_prof["lamp_ty"]) * SIZE_MULT, tz2), Vector3(-tx2, float(_prof["lamp_ty"]) * SIZE_MULT, tz2)]
	if bool(_prof.get("lamp_force_y", false)):
		for ti_ in tpos.size():
			tpos[ti_] = Vector3(tpos[ti_].x, float(_prof["lamp_ty"]) * SIZE_MULT, tpos[ti_].z)
	for tp in tpos:
		var t := OmniLight3D.new()
		t.position = tp + Vector3(0.0, 0.0, -0.12)
		t.light_color = Color(1.0, 0.05, 0.03)
		t.omni_range = 4.5
		t.light_energy = 0.0
		t.shadow_enabled = false
		t.distance_fade_enabled = true
		t.distance_fade_begin = 10.0
		t.distance_fade_length = 6.0
		t.visible = false
		add_child(t)
		_tail_lights.append(t)
		if car_id != "m5":   # the M5 tail lamp is the glowing mesh itself (M5_TAIL_SHADER): no ray sprite
			_make_flare(tp + Vector3(0.0, 0.0, -0.05), 1, Vector3(0, 0, -1), Color(1.0, 0.08, 0.04), 0.6)
	if _lamp_mats.is_empty() and _emis.is_empty():   # the glb has no lamp parts at all (M-ATV): small glowing lenses at the lamp positions
		for hp2 in hpos:
			_make_lens_disc(hp2, 1.0, 0)
		for tp2 in tpos:
			_make_lens_disc(tp2, -1.0, 1)
	_lamp_state = -1
	_update_lamps()   # the DRL are on from the start
	_build_steering_wheel()
	_horn = AudioStreamPlayer.new()
	var hs := ResourceTrace.load_res("res://audio/car/horn.wav") as AudioStreamWAV
	if hs != null:
		hs = hs.duplicate() as AudioStreamWAV
		hs.loop_mode = AudioStreamWAV.LOOP_FORWARD
		hs.loop_begin = 0
		hs.loop_end = int(hs.get_length() * float(hs.mix_rate))
		_horn.stream = hs
	else:
		push_warning("Car: res://audio/car/horn.wav is missing")
	_horn.volume_db = 6.0   # loud
	add_child(_horn)


## head lamps glow when on; tail lamps glow dim with the lights and bright (with a red light on the road) while braking.
## DRL (daytime running lights): the thin LED strips of the head lamp glow ALL THE TIME (the car is intact), the rest of the LEDs only with the lights.
func _update_lamps() -> void:
	_drl_on = (not _burnt) and _wrecked_t <= 0.0 and not _head_broken
	var st := (2 if _brake_on else (1 if _lights_on else 0)) + (4 if _lights_on else 0) + (8 if _drl_on else 0) + (16 if _head_broken else 0) + (32 if _lamp_dead(0) else 0) + (64 if _lamp_dead(1) else 0)
	if st == _lamp_state:
		return
	_lamp_state = st
	var hi := 1.0 if (_lights_on and not _head_broken) else 0.0
	var ti := _tail_level()
	var di := 1.0 if (_drl_on and not (car_id in DRL_NATIVE_CARS)) else 0.0   # BMW / Challenger: the glb already has its own DRL glow
	for i in _lamp_mats.size():
		var sm: ShaderMaterial = _lamp_mats[i]
		sm.set_shader_parameter("head_i", HEAD_EMIT * hi)
		sm.set_shader_parameter("tail_i", TAIL_EMIT * ti)
		sm.set_shader_parameter("drl_i", DRL_EMIT * di)
		if sm.has_meta("m5tail"):
			sm.set_shader_parameter("brake", 1.0 if _brake_on else 0.0)
		sm.set_shader_parameter("day_i", HEAD_EMIT * DAY_HEAD_FRAC * di if not _has_drl_parts else 0.0)   # (LAMP_PART_SHADER only)
		if _burnt:
			continue   # the soot overlay of a burnt car stays
		if _broken_lamps.has(_lamp_mi[i]):
			_lamp_mi[i].material_overlay = null
			continue
		if sm.has_meta("m5tail"):
			continue   # the M5 tail shader is the surface material of the lamp mesh itself (set once in _add_m5_tail), no overlay to switch
		var masked := int(sm.get_shader_parameter("masked")) == 1
		_lamp_mi[i].material_overlay = sm if (hi > 0.01 or ti > 0.01 or (masked and di > 0.01) or sm.has_meta("m5tail")) else null   # M5 tail: always on (its off look is the clear lens)
	for e in _emis:
		var f := 0.0
		if int(e["kind"]) == 0:
			f = lerpf(DRL_EMIS_FRAC, 1.0, hi) if _drl_on else 0.0
		else:
			f = clampf(ti, 0.10, 1.0)
		(e["mat"] as BaseMaterial3D).emission_energy_multiplier = float(e["base"]) * f
	for d in _lens_discs:
		var dm := d["mat"] as StandardMaterial3D
		var lv := (maxf(hi, di * DAY_HEAD_FRAC) if int(d["kind"]) == 0 else ti)
		dm.albedo_color = Color(dm.albedo_color.r, dm.albedo_color.g, dm.albedo_color.b, clampf(lv, 0.0, 1.0))
		(d["node"] as Node3D).visible = lv > 0.01 and not (int(d["kind"]) == 0 and _head_broken)
	for t in _tail_lights:
		t.visible = ti > 0.01 and not _tail_side_broken(signf(t.position.x))
		t.light_energy = 2.6 * ti
	for bi in _beams.size():
		_beams[bi].visible = hi > 0.01 and not _lamp_dead(bi)


## glb lamp nodes whose material glows BY ITSELF (not through our lamp shader): the BMW's blue DRL / lamp glow lives in "glsslight" + "glsslight001"
## (material "Material #161", emissive). break_headlights() switches this glow off, fix_headlights() brings it back.
const NATIVE_GLOW_NODES := ["glsslight", "glsslight001"]
var _dead_glow: Array = []   # {"mi", "s", "prev"}: surfaces whose material was swapped for a dead copy


## The emission of the lamp meshes goes out: every surface of the named nodes gets its own copy of the material (the glb material is shared by every
## BMW on the map) without emission, a little darker, and the original override is remembered for the repair.
func _kill_native_glow() -> void:
	if _model == null or not _dead_glow.is_empty():
		return
	for nm in NATIVE_GLOW_NODES:
		var n := _model.find_child(String(nm), true, false) as Node3D
		for m in _meshes_of(n):
			if m.mesh == null:
				continue
			for s in m.mesh.get_surface_count():
				var bm := m.get_active_material(s) as BaseMaterial3D
				if bm == null or not bm.emission_enabled:
					continue
				var dead := bm.duplicate() as BaseMaterial3D
				dead.emission_enabled = false
				dead.emission_energy_multiplier = 0.0
				dead.albedo_color = dead.albedo_color.darkened(0.55)   # a smashed lamp is dull and dark
				_dead_glow.append({"mi": m, "s": s, "prev": m.get_surface_override_material(s)})
				m.set_surface_override_material(s, dead)


func _restore_native_glow() -> void:
	for d in _dead_glow:
		var m := (d as Dictionary)["mi"] as MeshInstance3D
		if is_instance_valid(m):
			m.set_surface_override_material(int(d["s"]), d["prev"] as Material)
	_dead_glow.clear()


## لمبة محددة انكسرت / تصلحت (M5)
func set_lamp_broken(mi: MeshInstance3D, broken: bool) -> void:
	if broken:
		_broken_lamps[mi] = true
	else:
		_broken_lamps.erase(mi)
	_lamp_state = -1
	_update_lamps()


## ضوء الخلف الأرضي ينطفي إذا انكسر شريط الخلف من نفس الجهة
func _tail_side_broken(side: float) -> bool:
	for mi in _broken_lamps:
		if is_instance_valid(mi) and String(mi.name).begins_with("Lamp_Tail_Bar") and signf(to_local((mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb().get_center()).x) == side:
			return true
	return false


## A hit on the front smashes the head lamps: beams, glow, DRL and the glb's own lamp glow (BMW) go out (CarDamage calls this). repair() brings them back.
func break_headlights() -> void:
	for i in _head_dead.size():
		_head_dead[i] = true
	_after_head_change()


## A DIRECT hit on one head lamp (world_pos = the contact point of the crash): only the lamp that was really hit breaks, the other one keeps working.
## Returns true when a lamp broke.
const HEAD_HIT_RADIUS := 0.55   # m: how close to the lamp the contact has to be
func break_headlight_at(world_pos: Vector3) -> bool:
	var lp := to_local(world_pos)
	var best := -1
	var best_d := HEAD_HIT_RADIUS
	for i in mini(_lights.size(), _head_dead.size()):
		if _head_dead[i]:
			continue
		var d := lp.distance_to(_lights[i].position)
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return false
	_head_dead[best] = true
	_after_head_change()
	return true


func fix_headlights() -> void:
	var any := false
	for i in _head_dead.size():
		any = any or _head_dead[i]
		_head_dead[i] = false
	if not any and not _head_broken:
		return
	_after_head_change()


func _lamp_dead(i: int) -> bool:
	return i >= 0 and i < _head_dead.size() and _head_dead[i]


## Spot lights follow the lights switch, except the smashed lamps.
func _refresh_head_lights() -> void:
	for i in _lights.size():
		_lights[i].visible = _lights_on and not _lamp_dead(i)


## _head_broken = BOTH lamps smashed (the glb's own lamp glow and the DRL go out only then).
func _after_head_change() -> void:
	var all_dead := _head_dead.size() > 0
	for i in _head_dead.size():
		all_dead = all_dead and _head_dead[i]
	var was := _head_broken
	_head_broken = all_dead
	if _head_broken and not was:
		_kill_native_glow()
	elif was and not _head_broken:
		_restore_native_glow()
	_refresh_head_lights()
	_lamp_state = -1
	_update_lamps()


## the sprites around the lamps (the glow you see when you look at the car): brighter when the lamp points at the camera, bigger far away
var _beam_k := -1.0


func _update_glow() -> void:
	var bk := snappedf(TrafficCarLights.dark_k(0.12), 0.05)   # the light shaft in the air: almost invisible by day, full at night
	if bk != _beam_k:
		_beam_k = bk
		for bm in _beams:
			var bsm := bm.material_override as ShaderMaterial
			if bsm != null:
				bsm.set_shader_parameter("night_k", bk)
	if _flares.is_empty():
		return
	var hi := 1.0 if (_lights_on and not _head_broken) else 0.0
	var ti := _tail_level()
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var day_k := TrafficCarLights.dark_k(0.55)   # by day the lamp halo is faint, at night it is full (the bloom is always on)
	var inside := cam != null and _cam_in_cabin(cam)   # the driver's own view: his own lamps are never seen from inside the car (no glow through the rear window / body)
	for fl in _flares:
		var mi: MeshInstance3D = fl["node"]
		var k := (maxf(hi, DRL_FLARE if (_drl_on and not (car_id in DRL_NATIVE_CARS)) else 0.0)) if int(fl["kind"]) == 0 else ti
		if int(fl["kind"]) == 0 and _lamp_dead(int(fl.get("lamp", -1))):
			k = 0.0   # this head lamp is smashed
		if k < 0.01 or cam == null or inside or not is_visible_in_tree():
			mi.visible = false
			continue
		var to_cam := cam.global_position - mi.global_position
		var d := to_cam.length()
		if d > 160.0:
			mi.visible = false
			continue
		var raw := to_cam.normalized().dot((global_transform.basis * (fl["dir"] as Vector3)).normalized())   # > 0: the camera is on the side the lamp shines to
		var facing := clampf(raw, 0.0, 1.0)
		var near_k := lerpf(0.4 * TrafficCarLights.night(), 1.0, smoothstep(FLARE_NEAR, FLARE_FAR, d)) if not _lamp_mats.is_empty() else 1.0   # the lamp itself glows now: close up there is no sprite in front of it, only far away (a point of light)
		var a := (0.30 + 0.70 * pow(facing, 1.5)) * k * smoothstep(-0.30, 0.10, raw) * near_k * day_k   # seen from the opposite side (through the car) the glow fades out completely
		mi.visible = a > 0.004
		var tint: Color = fl["tint"]
		(fl["mat"] as StandardMaterial3D).albedo_color = Color(tint.r, tint.g, tint.b, clampf(a, 0.0, 1.0))
		mi.scale = Vector3.ONE * (clampf(0.8 + d * 0.05, 0.8, 3.4) * float(fl["base"]) * (0.8 + 0.5 * facing) * lerpf(1.0, 1.9, TrafficCarLights.night()))   # wider halo at night


var _cabin_box := AABB()   # the passenger compartment (car metres), made once from the fitted model


## true when the camera is inside the car's own cabin (first-person / driver view): the lamp glows are hidden then
func _cam_in_cabin(cam: Camera3D) -> bool:
	if _cabin_box.size == Vector3.ZERO:
		if _model == null:
			return false
		var b := _aabb_of(_model)
		if b.size.x < 0.5 or b.size.z < 1.5:
			return false
		_cabin_box = AABB(b.position + Vector3(0.05, 0.28, 0.45), b.size - Vector3(0.10, 0.28, 1.0))
	return _cabin_box.has_point(global_transform.affine_inverse() * cam.global_position)


func _collect_lamps() -> void:
	_lamp_mats.clear()
	_lamp_mi.clear()
	_head_src.clear()
	_tail_src.clear()
	_emis.clear()
	_m5_mats.clear()
	_has_drl_parts = false
	var sh := Shader.new()
	sh.code = LAMP_SHADER
	var psh := Shader.new()
	psh.code = LAMP_PART_SHADER
	if _collect_named_lamps(psh):   # the glb marks its lamp parts by name (Lamp_Head_* / Lamp_Drl_* / Lamp_Tail_* / Lamp_Both_*): no guessing
		return
	if car_id == "challenger":   # (old glb without the Lamp_* names) its head / tail lamp meshes glow in the glb ALL the time: now DRL level with the lights off, full with them on
		_add_emissive("Headlight_lamp", 0)
		_add_emissive("Light_c", 1)
	var hn := _model.find_child("headlight", true, false) as Node3D
	var tn := _model.find_child("tail", true, false) as Node3D
	if hn != null or tn != null:   # BMW: separate nodes for the front and rear lamps
		if hn != null:
			for m in _meshes_of(hn):
				_add_lamp(m, 0, sh)
				_head_src.append(m)
		if tn != null:
			for m in _meshes_of(tn):
				_add_lamp(m, 1, sh)
				_tail_src.append(m)
		return
	var ln := _model.find_child("Light", true, false) as Node3D   # Supra: ONE "Lights" mesh holds the front and the rear lamps
	if ln != null:
		for m in _meshes_of(ln):
			_add_lamp(m, 2, sh)
			_head_src.append(m)
			_tail_src.append(m)
	var rn := _model.find_child("Glass_GlassRed_0", true, false) as Node3D   # Supra: the red tail lens
	if rn != null:
		for m in _meshes_of(rn):
			_add_lamp(m, 1, sh)
			_tail_src.append(m)
	var rg := _model.find_child("red_glass", true, false) as Node3D   # Audi RS6: the red tail lens (lights + brake glow); the "Light" mesh holds the lamp insides
	if rg != null:
		for m in _meshes_of(rg):
			_add_lamp(m, 1, sh)
			_tail_src.append(m)


## Finds the LIGHT SOURCES of a lamp mesh and writes them into its vertex colours (r = head LED / bulb, g = DRL strip, b = tail LED), the shader then lets
## ONLY these pieces glow (before: the whole lens / reflector glowed as one white plate). A piece = connected triangles (vertices at the same place are one).
##  - small piece (longest side <= LAMP_LED_MAX of the car length) at the front / a side = an LED or a bulb,
##  - thin and long (a strip: the shortest side <= 1/10, the middle one <= 1/4 of the longest) = a DRL strip,
##  - the same at the rear = a tail LED.
## Big pieces (reflector bowl, lens, housing) never glow. Dark untextured materials (housings) are skipped. A car without DRL strips gets the most elongated
## quarter of its front LEDs as DRL. Returns false (the old whole-mesh glow is used) when the mesh has no such pieces or already uses vertex colours.
@warning_ignore("integer_division")
func _mask_lamp_mesh(mi: MeshInstance3D) -> bool:
	var src := mi.mesh as ArrayMesh
	if src == null:
		return false
	var len_m := float(_prof["length"])
	var xf := _rel(mi)
	var cell := maxf(len_m * 0.0003, 0.0001)
	var n_surf := src.get_surface_count()
	var out := ArrayMesh.new()
	var ovs: Array = []
	var mats: Array = []
	var total := 0
	for s in n_surf:
		if MeshSafe.prim(src, s) != Mesh.PRIMITIVE_TRIANGLES:
			return false
		var arrays: Array = src.surface_get_arrays(s)
		if arrays[Mesh.ARRAY_COLOR] != null and (arrays[Mesh.ARRAY_COLOR] as PackedColorArray).size() > 0:
			return false
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx := PackedInt32Array()
		var raw: Variant = arrays[Mesh.ARRAY_INDEX]
		if raw != null and (raw as PackedInt32Array).size() > 0:
			idx = raw as PackedInt32Array
		else:
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		var mat: Material = src.surface_get_material(s)
		var ov: Material = mi.get_surface_override_material(s)
		var bm := (ov if ov != null else mat) as BaseMaterial3D
		var eligible := not (bm != null and bm.albedo_texture == null and bm.albedo_color.get_luminance() < 0.25 and not bm.emission_enabled)
		var cols := PackedColorArray()
		cols.resize(verts.size())
		cols.fill(Color(0, 0, 0, 1))
		if eligible:
			total += _mask_surface(verts, idx, xf, cell, len_m, cols)
		var a2 := arrays.duplicate()
		a2[Mesh.ARRAY_COLOR] = cols
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
		mats.append(mat)
		ovs.append(ov)
	if total == 0:
		return false
	for s in n_surf:
		out.surface_set_material(s, mats[s])
	mi.mesh = out
	for s in n_surf:
		if ovs[s] != null:
			mi.set_surface_override_material(s, ovs[s])
	return true


## the pieces of ONE surface -> cols (see _mask_lamp_mesh). Returns how many pieces became a light source.
@warning_ignore("integer_division")
func _mask_surface(verts: PackedVector3Array, idx: PackedInt32Array, xf: Transform3D, cell: float, len_m: float, cols: PackedColorArray) -> int:
	var weld := PackedInt32Array()
	weld.resize(verts.size())
	var keys := {}
	var car_v := PackedVector3Array()
	car_v.resize(verts.size())
	for i in verts.size():
		var m := xf * verts[i]
		car_v[i] = m
		var kk := Vector3i(roundi(m.x / cell), roundi(m.y / cell), roundi(m.z / cell))
		if keys.has(kk):
			weld[i] = int(keys[kk])
		else:
			var wid := keys.size()
			keys[kk] = wid
			weld[i] = wid
	var parent := PackedInt32Array()
	parent.resize(keys.size())
	for i in parent.size():
		parent[i] = i
	var tri_n := idx.size() / 3
	for t in tri_n:
		_uf_union(parent, weld[idx[t * 3]], weld[idx[t * 3 + 1]])
		_uf_union(parent, weld[idx[t * 3 + 1]], weld[idx[t * 3 + 2]])
	var cmin := {}
	var cmax := {}
	for t in tri_n:
		for q in 3:
			var vi := idx[t * 3 + q]
			var rt := _uf_find(parent, weld[vi])
			var m2 := car_v[vi]
			if cmin.has(rt):
				cmin[rt] = (cmin[rt] as Vector3).min(m2)
				cmax[rt] = (cmax[rt] as Vector3).max(m2)
			else:
				cmin[rt] = m2
				cmax[rt] = m2
	var flags := {}        # root -> Color(head, drl, tail)
	var chips: Array = []  # front LED pieces that are not strips: [elongation, root]
	var strips := 0
	for rt in cmin:
		var lo: Vector3 = cmin[rt]
		var hi: Vector3 = cmax[rt]
		var c := (lo + hi) * 0.5
		var sz := hi - lo
		var d := [sz.x, sz.y, sz.z]
		d.sort()
		var d3: float = d[2]   # longest side
		var d2: float = d[1]
		var d1: float = d[0]   # shortest side
		var front := c.z > len_m * LAMP_END_Z
		var rear := c.z < -len_m * LAMP_END_Z
		if not (front or rear) or absf(c.x) < len_m * LAMP_SIDE_X:
			continue
		var strip := d3 >= len_m * LAMP_STRIP_MIN and d3 <= len_m * LAMP_STRIP_MAX and d1 <= d3 * 0.10 and d2 <= d3 * 0.25
		if front:
			if strip:
				flags[rt] = Color(1, 1, 0, 1)
				strips += 1
			elif d3 <= len_m * LAMP_LED_MAX:
				flags[rt] = Color(1, 0, 0, 1)
				chips.append([d3 / maxf(d1, 0.0001), rt])
		else:
			if strip or d3 <= len_m * LAMP_LED_MAX:
				flags[rt] = Color(0, 0, 1, 1)
	if strips == 0 and chips.size() > 0:   # no strip in this lamp: the most elongated quarter of the LEDs is the DRL
		chips.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
		for k in maxi(2, chips.size() / 4):
			if k < chips.size():
				flags[chips[k][1]] = Color(1, 1, 0, 1)
	if flags.is_empty():
		# no small pieces at all (a lens that is ONE big part): a soft glow around the middle of each front / rear piece, like a bulb behind the lens
		var soft := {}   # root -> [centre, radius, is front]
		for rt in cmin:
			var lo2: Vector3 = cmin[rt]
			var hi2: Vector3 = cmax[rt]
			var c2 := (lo2 + hi2) * 0.5
			var sz2 := hi2 - lo2
			var fr2 := c2.z > len_m * LAMP_END_Z
			if not (fr2 or c2.z < -len_m * LAMP_END_Z) or absf(c2.x) < len_m * LAMP_SIDE_X:
				continue
			var dm := [sz2.x, sz2.y, sz2.z]
			dm.sort()
			if float(dm[2]) < len_m * 0.02:
				continue   # too tiny to be a lens
			soft[rt] = [c2, float(dm[1]) * 0.5, fr2]
		if soft.is_empty():
			return 0
		for i in verts.size():
			var e: Variant = soft.get(_uf_find(parent, weld[i]))
			if e == null:
				continue
			var f := 1.0 - smoothstep(0.15 * float(e[1]), float(e[1]), car_v[i].distance_to(e[0] as Vector3))
			cols[i] = Color(f, f, 0.0, 1.0) if bool(e[2]) else Color(0.0, 0.0, f, 1.0)
		return soft.size()
	for i in verts.size():
		var rt2 := _uf_find(parent, weld[i])
		if flags.has(rt2):
			cols[i] = flags[rt2]
	return flags.size()


static func _uf_find(parent: PackedInt32Array, a: int) -> int:
	var r := a
	while parent[r] != r:
		r = parent[r]
	var c := a
	while parent[c] != r:
		var nx := parent[c]
		parent[c] = r
		c = nx
	return r


static func _uf_union(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := _uf_find(parent, a)
	var rb := _uf_find(parent, b)
	if ra != rb:
		parent[ra] = rb


## a glb lamp material that glows by itself (Challenger head lamp / tail lamp): its strength follows the DRL / lights / brake (see _update_lamps)
func _add_emissive(node_name: String, kind: int) -> void:
	var n := _model.find_child(node_name, true, false) as Node3D
	for m in _meshes_of(n):
		_add_emissive_mesh(m, kind)


func _add_emissive_mesh(m: MeshInstance3D, kind: int) -> void:
	if m == null or m.mesh == null:
		return
	for s in m.mesh.get_surface_count():
		var bm := m.get_active_material(s) as BaseMaterial3D
		if bm == null or not bm.emission_enabled:
			continue
		var dup := bm.duplicate() as BaseMaterial3D
		m.set_surface_override_material(s, dup)
		_emis.append({"mat": dup, "base": dup.emission_energy_multiplier, "kind": kind})


## 0 = head, 1 = tail, 2 = one mesh with both ends, 3 = daytime running light, -1 = not a lamp part
static func _lamp_role_of(node_name: String) -> int:
	if node_name.begins_with("Lamp_Head"):
		return 0
	if node_name.begins_with("Lamp_Tail"):
		return 1
	if node_name.begins_with("Lamp_Both"):
		return 2
	if node_name.begins_with("Lamp_Drl"):
		return 3
	return -1


## true when a surface of the mesh already glows by itself in the glb (emission in its material)
func _mesh_emits(m: MeshInstance3D) -> bool:
	if m.mesh == null:
		return false
	for s in m.mesh.get_surface_count():
		var bm := m.get_active_material(s) as BaseMaterial3D
		if bm != null and bm.emission_enabled:
			return true
	return false


## The lamp parts the glb names itself (Lamp_Head_* / Lamp_Drl_* / Lamp_Tail_* / Lamp_Both_*, see LAMP_PART_SHADER). Returns false for a glb without them
## (the old heuristics of _collect_lamps then run). A part whose material already emits (BMW DRL ring + tail glow, Challenger lamps) keeps that glow and only
## gets its strength switched with the lights / brake (_emis), every other part glows through its own texture (overlay).
func _collect_named_lamps(psh: Shader) -> bool:
	var parts: Array = []
	for n in _model.find_children("Lamp_*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var role := _lamp_role_of(String(mi.name))
		if role >= 0:
			parts.append([mi, role])
	if parts.is_empty():
		return false
	for p in parts:
		if int(p[1]) == 3:
			_has_drl_parts = true
	for p in parts:
		var mi := p[0] as MeshInstance3D
		var role := int(p[1])
		if role == 0 or role == 2 or role == 3:
			_head_src.append(mi)
		if role == 1 or role == 2:
			_tail_src.append(mi)
		if car_id == "m5" and (String(mi.name).begins_with("Lamp_Tail_Bar") or String(mi.name) == "Lamp_Tail_Brake3"):
			_add_m5_tail(mi)   # the plain red M5 lamp shader (CarBase.M5_TAIL_SHADER) instead of the lamp overlay
			continue
		if _mesh_emits(mi):
			if role == 0 or role == 1:
				_add_emissive_mesh(mi, role)
			continue   # a Lamp_Drl_* with its own glow (BMW) stays native: DRL_NATIVE_CARS + _kill_native_glow()
		_add_named_lamp(mi, role, psh)
	return true


## M5: the bar and the 3rd brake light get the plain red lamp surface shader (steady red, see M5_TAIL_SHADER).
func _add_m5_tail(m: MeshInstance3D) -> void:
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = M5_TAIL_SHADER
	sm.shader = sh
	sm.set_shader_parameter("masked", 1)
	sm.set_meta("m5tail", true)
	for si in m.get_surface_override_material_count():
		m.set_surface_override_material(si, sm)   # the lamp mesh's own (white) surface is the steady red lamp
	_lamp_mats.append(sm)
	_lamp_mi.append(m)
	_m5_mats.append(sm)


func _add_named_lamp(m: MeshInstance3D, role: int, sh: Shader) -> void:
	var sm := ShaderMaterial.new()
	sm.shader = sh
	var xf := _rel(m)
	sm.set_shader_parameter("mode", role)
	sm.set_shader_parameter("masked", 1)
	sm.set_shader_parameter("z0", (xf.affine_inverse() * Vector3.ZERO).z)
	sm.set_shader_parameter("dirz", 1.0 if (xf.basis * Vector3(0, 0, 1)).z >= 0.0 else -1.0)
	sm.set_shader_parameter("zext", maxf(m.get_aabb().size.z * 0.5, 0.0001))
	var bm := m.get_active_material(0) as BaseMaterial3D
	if bm != null and bm.albedo_texture != null:   # the lamp's own texture draws the lines / LEDs / reflector pattern that light up
		sm.set_shader_parameter("use_tex", true)
		sm.set_shader_parameter("lamp_tex", bm.albedo_texture)
		sm.set_shader_parameter("base_col", bm.albedo_color)
		sm.set_shader_parameter("tex_floor", 0.12 if role == 2 else 0.55)   # one big atlas mesh (both ends): only its bright lines glow
	else:
		sm.set_shader_parameter("use_tex", false)
	_lamp_mats.append(sm)
	_lamp_mi.append(m)


func _add_lamp(m: MeshInstance3D, mode: int, sh: Shader) -> void:
	var sm := ShaderMaterial.new()
	sm.shader = sh
	sm.set_shader_parameter("masked", 1 if _mask_lamp_mesh(m) else 0)   # only the LEDs / bulbs of this mesh glow, not the whole lens
	var xf := _rel(m)
	sm.set_shader_parameter("mode", mode)
	sm.set_shader_parameter("z0", (xf.affine_inverse() * Vector3.ZERO).z)
	sm.set_shader_parameter("dirz", 1.0 if (xf.basis * Vector3(0, 0, 1)).z >= 0.0 else -1.0)
	sm.set_shader_parameter("zext", maxf(m.get_aabb().size.z * 0.5, 0.0001))
	_lamp_mats.append(sm)
	_lamp_mi.append(m)


## [left, right] centres (car metres, +X = left) of the lamp vertices at the very front (front = true) or rear of the given meshes
func _lamp_centers(meshes: Array, front: bool) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := _rel(mi)
		for q in LampBank.faces(mi.mesh, 4000):   # baked: no GPU sync after the first run
			pts.append(xf * q)
	var out: Array[Vector3] = []
	if pts.is_empty():
		return out
	var zm := pts[0].z
	for p in pts:
		zm = maxf(zm, p.z) if front else minf(zm, p.z)
	var lim := zm * 0.8
	var boxes := [AABB(), AABB()]
	var has := [false, false]
	for p in pts:
		if (front and p.z < lim) or ((not front) and p.z > lim) or absf(p.x) < 0.25:
			continue
		var si := 0 if p.x > 0.0 else 1
		boxes[si] = AABB(p, Vector3.ZERO) if not has[si] else (boxes[si] as AABB).expand(p)
		has[si] = true
	if not (has[0] and has[1]):
		return out
	for si in 2:
		var bx: AABB = boxes[si]
		out.append(Vector3(bx.get_center().x, bx.get_center().y, zm))
	return out


## a small round lens (unshaded, fades with the lights) for a car whose glb has no lamp meshes: kind 0 = head (front, +Z), 1 = tail (rear, -Z)
func _make_lens_disc(pos: Vector3, dir_z: float, kind: int) -> void:
	var c := CylinderMesh.new()
	c.top_radius = 0.10 * SIZE_MULT
	c.bottom_radius = 0.10 * SIZE_MULT
	c.height = 0.02
	c.radial_segments = 20
	c.rings = 1
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.95, 0.8, 0.0) if kind == 0 else Color(1.0, 0.06, 0.03, 0.0)
	mat.disable_receive_shadows = true
	c.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = c
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos + Vector3(0.0, 0.0, 0.01 * dir_z)
	mi.rotation.x = PI * 0.5   # the cylinder stands along Y: lay it down so its flat face looks along the car
	mi.visible = false
	add_child(mi)
	_lens_discs.append({"node": mi, "mat": mat, "kind": kind})


func _make_flare(pos: Vector3, kind: int, dir: Vector3, tint: Color, base: float) -> void:
	if _flare_tex == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.2, 0.55, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.0)])
		_flare_tex = GradientTexture2D.new()
		_flare_tex.gradient = g
		_flare_tex.fill = GradientTexture2D.FILL_RADIAL
		_flare_tex.fill_from = Vector2(0.5, 0.5)
		_flare_tex.fill_to = Vector2(1.0, 0.5)
		_flare_tex.width = 128
		_flare_tex.height = 128
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.albedo_texture = _flare_tex
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.0)
	mat.disable_receive_shadows = true
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	mi.visible = false
	add_child(mi)
	_flares.append({"node": mi, "mat": mat, "kind": kind, "dir": dir, "tint": tint, "base": base})


## a soft light cone in front of a head lamp (you see the beam in the air, not only the patch on the road)
func _make_beam(pos: Vector3) -> void:
	var len := 13.0
	var c := CylinderMesh.new()
	c.height = len
	c.top_radius = 2.8     # wide end = +Y = forward after the rotation below
	c.bottom_radius = 0.03
	c.radial_segments = 20
	c.rings = 1
	c.cap_top = false
	c.cap_bottom = false
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = BEAM_SHADER
	sm.shader = sh
	var mi := MeshInstance3D.new()
	mi.mesh = c
	mi.material_override = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var tilt := deg_to_rad(94.0)   # 90 deg: the cylinder's +Y axis points along +Z; +4 deg: a little down, like the spot
	mi.rotation.x = tilt
	mi.position = pos + Vector3(0.0, sin(tilt) * 0.0 + cos(tilt) * len * 0.5, sin(tilt) * len * 0.5)
	mi.visible = false
	add_child(mi)
	_beams.append(mi)
	_beam_k = -1.0
