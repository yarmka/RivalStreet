class_name Drivetrain
extends RefCounted
## Engine force through the gearbox, the split of the drive between the wheels (with a limited-slip differential), brake balance and engine braking.
## Pure functions: the car (vehicles/car/CarDriving.gd) holds the state.

const EFF := 0.90                # engine power -> wheel power (gearbox / differential losses)
const SHIFT_CUT := 0.45          # drive force kept while the gearbox shifts
const BRAKE_FRONT_BIAS := 0.60   # share of the braking done by the front axle (the weight moves forward when braking)
const LSD_DEFAULT := 0.25        # limited-slip lock of a driven axle (profile key "lsd" overrides it)
const ABS_SHARE := 0.97          # ABS keeps the brake force under this share of what the tyre can hold


## Drive force at the tread (N, all driven wheels together): torque curve through the gear, never above the launch limit, soft speed limiter at
## max_speed (the top speed of limited cars), cut while shifting, damaged engines (dpf < 1) give less.
static func engine_force(ws: float, gear_top_v: float, tq: Array, tq_norm: float, power: float, launch: float, max_speed: float, dpf: float, thr: float, shifting: bool, shift_k: float = -1.0) -> float:
	var lim_v: float = max_speed * (0.55 + 0.45 * dpf)
	var f: float = minf(launch, power * EFF * CarPerf.torque_rel(ws / gear_top_v, tq) / (tq_norm * gear_top_v))
	return f * dpf * clampf((lim_v - ws) / (0.03 * max_speed), 0.0, 1.0) * (shift_k if shift_k >= 0.0 else (SHIFT_CUT if shifting else 1.0)) * thr


## Share of the drive each wheel gets: [FL, FR, RL, RR], the four add up to 1.
static func wheel_shares(drive: String, awd: bool, awd_front: float) -> Array[float]:
	var fk: float = 0.0
	var rk: float = 0.5
	if drive == "fwd":
		fk = 0.5
		rk = 0.0
	if awd:
		fk = 0.5 * awd_front
		rk = 0.5 * (1.0 - awd_front)
	var out: Array[float] = [fk, fk, rk, rk]
	return out


## Limited-slip differential: the wheel that turns slower than its partner gets more of the torque, the one that spins gets less (factors add up to 2).
static func lsd_factor(w_self: float, w_other: float, lock: float) -> float:
	return clampf(1.0 + lock * tanh((w_other - w_self) * 0.35), 0.4, 1.6)


## Brake force at ONE wheel (N) from the car's brake rating (N per wheel on average): the front axle does more of the work.
static func brake_at_wheel(p_brake: float, front: bool, bias: float = BRAKE_FRONT_BIAS) -> float:
	return p_brake * (2.0 * bias if front else 2.0 * (1.0 - bias))


## Engine braking / driveline drag with the pedals released (N per wheel): a driven wheel is held back by the engine, more at high revs.
static func coast_drag(ws: float, gear_top_v: float, driven: bool) -> float:
	if not driven:
		return 60.0
	return 90.0 + 420.0 * clampf(ws / maxf(gear_top_v, 1.0), 0.0, 1.0)
