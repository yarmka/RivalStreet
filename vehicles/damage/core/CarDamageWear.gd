extends "res://vehicles/damage/core/CarDamageSway.gd"
## CarDamage: تأثير الضرر على السواقة: المكينة والعجلات والسحب.


## One contact of a crash: world position + its share of the crash load.
func _crumple_add(world_pos: Vector3, force: float, push_dir: Vector3 = Vector3.ZERO) -> void:
	if chassis == null or not chassis.has_meta("body_box") or force <= 0.0:
		return
	var bb: AABB = chassis.get_meta("body_box")
	var lp: Vector3 = chassis.to_local(world_pos)
	var nx: float = (lp.x - bb.get_center().x) / maxf(bb.size.x * 0.5, 0.3)
	var nz: float = (lp.z - bb.get_center().z) / maxf(bb.size.z * 0.5, 0.5)
	var w: Array[float] = [smoothstep(0.35, 0.9, nz), smoothstep(0.35, 0.9, -nz), smoothstep(0.45, 0.95, nx), smoothstep(0.45, 0.95, -nx)]
	var base: float = clampf(force / CRUMPLE_FORCE, 0.0, 0.5)
	# the push direction decides too: a glancing side-swipe at the front corner dents the SIDE, a head-on hit at the same spot dents the FRONT
	var dw: Array[float] = [1.0, 1.0, 1.0, 1.0]
	if push_dir.length_squared() > 0.0001:
		var ld: Vector3 = chassis.global_basis.inverse() * push_dir.normalized()   # the way the obstacle pushed the car, in car space
		var raw: Array[float] = [maxf(-ld.z, 0.0), maxf(ld.z, 0.0), maxf(-ld.x, 0.0), maxf(ld.x, 0.0)]
		var mx: float = maxf(maxf(raw[0], raw[1]), maxf(raw[2], raw[3]))
		if mx > 0.05:
			for i in 4:
				dw[i] = 0.35 + 0.65 * raw[i] / mx
	for i in 4:
		if w[i] > 0.0:
			dent[i] = minf(1.0, dent[i] + base * w[i] * dw[i] * (1.0 - 0.5 * dent[i]))   # a crushed zone is stiff: it dents less and less
	# wheels and tyres are damaged by the frame crash (_move_wheels)
	# a crash never hurts the engine any more (no wear, no power loss): eng_dmg stays 0
	var gl_n: Node = chassis.get_meta("car_glass") if chassis.has_meta("car_glass") else null   # the windows crack by the crash load (CarGlass.crash_hit)
	if gl_n != null and is_instance_valid(gl_n) and gl_n.has_method("crash_hit"):
		gl_n.call("crash_hit", world_pos, push_dir if push_dir.length_squared() > 0.0001 else -chassis.linear_velocity, force)
	if force >= HEADLIGHT_FORCE and _is_front_hit(world_pos) and car != null and car.has_method("break_headlight_at"):
		car.call("break_headlight_at", world_pos)   # only the lamp that was hit directly is smashed; the other one keeps working
	_crumple_sync()


## Ride height lost at wheel i (0 FL, 1 FR, 2 RL, 3 RR) because the body zones next to it are crushed: a crumpled nose / side presses on that axle.
func corner_sag(i: int) -> float:
	return SAG_MAX * _corner_dent(i)


## 0..1: how crushed the body is around wheel i (its axle end 60 %, its side 40 %).
func _corner_dent(i: int) -> float:
	var axle: float = dent[0] if i < 2 else dent[1]
	var side: float = dent[2] if i % 2 == 0 else dent[3]
	return clampf(axle * 0.6 + side * 0.4, 0.0, 1.0)


## Damper strength of wheel i after crashes (1 = new): a crushed corner has a bent mount / worn damper, so the body keeps bouncing there.
func corner_damper(i: int) -> float:
	return 1.0 - 0.15 * _corner_dent(i)


## Air drag multiplier: a crushed body and missing doors / hood / bumpers catch more wind.
func drag_mul() -> float:
	return 1.0 + 0.25 * (dent[0] + dent[1] + dent[2] + dent[3]) * 0.25 + 0.05 * float(gone_n)


## Engine / top speed factor 0.15..1 from the crash wear (every hit, the front most), the front dent and the lost HP. It drops FAST: two solid
## front hits leave the engine at about a quarter of its power (the car still runs, it just crawls).
func power_factor() -> float:
	return 1.0   # the engine is never weakened by crashes / lost HP / dents any more


## Steering the car pulls by itself (+ = left): a bent front-left wheel / dented left front drags that side, so the car goes that way.
func pull_bias() -> float:
	return clampf((wheel_dmg[0] - wheel_dmg[1]) * PULL_MAX + (dent[2] - dent[3]) * dent[0] * 0.04, -PULL_MAX, PULL_MAX)


func wheel_damage(i: int) -> float:
	return wheel_dmg[i] if i >= 0 and i < 4 else 0.0


func net_dent() -> Array:
	return [dent[0], dent[1], dent[2], dent[3], wheel_dmg[0], wheel_dmg[1], wheel_dmg[2], wheel_dmg[3], eng_dmg]


func net_apply_dent(a: Array) -> void:
	if a.size() < 8:
		return
	for i in 4:
		dent[i] = clampf(float(a[i]), 0.0, 1.0)
		wheel_dmg[i] = clampf(float(a[4 + i]), 0.0, 1.0)
	if a.size() >= 9:
		eng_dmg = clampf(float(a[8]), 0.0, 1.0)
	_crumple_sync()
