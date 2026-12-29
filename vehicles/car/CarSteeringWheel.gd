extends "res://vehicles/car/CarLights.gd"

const SwBank = preload("res://boot/MeshBank.gd")
const SwFix = preload("res://vehicles/cabin/M5WheelFix.gd")


func _build_steering_wheel() -> void:
	_sw = _model.find_child("Steering Wheel", true, false) as Node3D
	if _sw == null:
		_sw = _model.find_child("SteeringWheel", true, false) as Node3D
	if _sw == null and bool(_prof.get("make_wheel", false)):
		_sw = _make_steering_wheel()   # the glb has no wheel (armored): build one
	if _sw == null:
		print_verbose("Car: steering wheel node not found")
		return
	var pts := PackedVector3Array()
	for m in _meshes_of(_sw):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := _rel(mi)
		for q in SwBank.faces(mi.mesh, 2000):   # baked (get_faces forces a GPU sync)
			pts.append(xf * q)
	if pts.size() < 10:
		_sw = null
		return
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector3(minf(lo.x, p.x), minf(lo.y, p.y), minf(lo.z, p.z))
		hi = Vector3(maxf(hi.x, p.x), maxf(hi.y, p.y), maxf(hi.z, p.z))
	_sw_pivot = (lo + hi) * 0.5
	# the rim is a flat disc: its normal is the direction with the smallest extent (tried on 300 directions)
	var best := Vector3(0, 0, -1)
	var best_e := 1e20
	for i in 300:
		var y := 1.0 - 2.0 * (float(i) + 0.5) / 300.0
		var r := sqrt(maxf(0.0, 1.0 - y * y))
		var th := float(i) * 2.399963
		var d := Vector3(cos(th) * r, y, sin(th) * r)
		var mn := 1e20
		var mx := -1e20
		for p in pts:
			var v := p.dot(d)
			mn = minf(mn, v)
			mx = maxf(mx, v)
		if mx - mn < best_e:
			best_e = mx - mn
			best = d
	_sw_axis = best if best.z <= 0.0 else -best   # right-hand rule about an axis pointing at the driver = counter-clockwise for him = left turn
	var par := _rel(_sw.get_parent() as Node3D)
	_sw_pivot_l = par.affine_inverse() * _sw_pivot
	_sw_axis_l = (par.basis.inverse() * _sw_axis).normalized()
	_sw_rest = _sw.transform
	if car_id == "m5":
		SwFix.apply(_model, _sw)   # after the pivot was measured from the rim: hub / spoke / paddles now turn with it


## A steering wheel for a glb that has none (profile key "make_wheel"): ring + 3 spokes + hub, a child of the car (car metres) at
## "wheel", ring radius = wheel_radius so the hands (_wheel_grip: wheel +- wheel_radius on X) sit exactly on the rim. The plane is tilted
## "sw_tilt" degrees from vertical (the normal points back at the driver and up). The name contains "steering": the soot shader treats it as interior.
func _make_steering_wheel() -> Node3D:
	var root := Node3D.new()
	root.name = "SteeringWheel_Generated"
	root.position = wheel_center
	root.basis = Basis(Vector3.RIGHT, -(PI * 0.5 - deg_to_rad(float(_prof.get("sw_tilt", 25.0)))))   # local +Y (the ring normal) -> back / up
	var r := wheel_radius
	var tube := 0.022 * SIZE_MULT
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.07, 0.07, 0.075)
	mat.roughness = 0.75
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = r - tube
	tm.outer_radius = r + tube
	tm.rings = 32
	tm.ring_segments = 10
	ring.mesh = tm
	ring.material_override = mat
	root.add_child(ring)
	var hub := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.05 * SIZE_MULT
	cm.bottom_radius = 0.05 * SIZE_MULT
	cm.height = 0.05 * SIZE_MULT
	cm.radial_segments = 12
	hub.mesh = cm
	hub.material_override = mat
	root.add_child(hub)
	var spoke_defs := [[Vector3(2.0 * r, 0.02 * SIZE_MULT, 0.04 * SIZE_MULT), Vector3.ZERO], [Vector3(0.04 * SIZE_MULT, 0.02 * SIZE_MULT, r), Vector3(0.0, 0.0, -r * 0.5)]]   # left-right bar + the lower spoke (local -Z = down)
	for sd in spoke_defs:
		var sp := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sd[0] as Vector3
		sp.mesh = bm
		sp.material_override = mat
		sp.position = sd[1] as Vector3
		root.add_child(sp)
	add_child(root)
	return root


func _update_steering_wheel() -> void:
	if _sw == null:
		return
	_sw_ang = clampf(_steer * SW_RATIO, -SW_MAX, SW_MAX)
	var rb := Basis(_sw_axis_l, _sw_ang)
	_sw.transform = Transform3D(rb, _sw_pivot_l - rb * _sw_pivot_l) * _sw_rest


## where a hand grips the wheel (car space): the grip points of the profile, turned with the wheel
func _wheel_grip(left: bool) -> Vector3:
	var g := wheel_center + Vector3(wheel_radius if left else -wheel_radius, 0.0, 0.0)
	if _sw == null:
		return g
	return _sw_pivot + Basis(_sw_axis, _sw_ang) * (g - _sw_pivot)


## car horn: two-tone loop (horn.wav) while the button is held
func _update_horn(on: bool) -> void:
	if _horn == null or _horn.stream == null:
		return
	if on and not _horn.playing:
		_horn.play()
	elif not on and _horn.playing:
		_horn.stop()
