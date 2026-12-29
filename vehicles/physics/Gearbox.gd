class_name Gearbox
extends RefCounted
## The gearbox of a car. It lives in the PHYSICS (vehicles/car/CarDriving.gd ticks it), NOT in the engine sound: the sound only reads it.
## Before, the gear was chosen inside EngineSfx, so a car whose sound failed to load stayed in first gear for ever.
## gear_top[i] = speed (m/s) of the driven wheels at the rev limit in gear i. Automatic: shifts up earlier with a light pedal and at the
## rev limit with a full pedal, shifts down when the speed falls, and kicks down when the pedal is floored.

signal shifted(up: bool)

const DEFAULT_TOP: Array = [13.0, 22.0, 31.0, 41.0, 50.0, 58.0, 68.0]   # default box (BMW, 7 gears)
const TOP_5: Array = [14.0, 25.0, 36.0, 46.0, 56.0]                       # 5-speed box
const SHIFT_UP_TIME := 0.30
const SHIFT_DOWN_TIME := 0.22
const SHIFT_UP_DEPTH := 0.60      # how far the engine sound ducks in an upshift
const SHIFT_DOWN_DEPTH := 0.35
const UP_LIGHT := 0.74            # share of the gear's top speed where it shifts up with a light pedal
const UP_FULL := 0.95             # ... with a full pedal
const DOWN_AT := 0.62             # share of the LOWER gear's top speed where it shifts down
const KICKDOWN_AT := 0.80         # ... with the pedal floored
const MIN_HOLD := 0.40            # s between two shifts

var gear_top: Array = DEFAULT_TOP
var gear := 0
var shift_t := 0.0                # s left of the gear change (the drive force dips, the engine sound ducks)
var shift_dur := SHIFT_UP_TIME
var shift_depth := SHIFT_UP_DEPTH
var _hold := 0.0
var since_shift := 99.0           # s since the last gear change began


func reset() -> void:
	gear = 0
	shift_t = 0.0
	_hold = 0.0
	since_shift = 99.0


func top_speed() -> float:
	return float(gear_top[clampi(gear, 0, gear_top.size() - 1)])


## Smooth drive force around a gear change (1.0 = full): `cut` while the clutch is in, then it comes back over `ramp` seconds instead of jumping to full (no wheelspin / sideways tail on the re-engage).
func drive_factor(cut: float, ramp: float) -> float:
	if shift_t > 0.0:
		return cut
	return lerpf(cut, 1.0, smoothstep(0.0, ramp, since_shift - shift_dur))


func shifting() -> bool:
	return shift_t > 0.0


## Inertia of a driven wheel (kg*m2) in the engaged gear: the engine's inertia is seen through the gear ratio squared (first gear = heavy, top gear = light).
func wheel_inertia() -> float:
	var ratio: float = float(gear_top[0]) / maxf(top_speed(), 1.0)
	return TyreModel.WHEEL_I_ENGINE + TyreModel.WHEEL_I_GEARED * ratio * ratio


## spd = speed of the driven wheels (m/s), gas = pedal 0..1.
func update(delta: float, spd: float, gas: float) -> void:
	spd = absf(spd)
	_hold = maxf(_hold - delta, 0.0)
	since_shift += delta
	shift_t = maxf(shift_t - delta, 0.0)
	if _hold > 0.0:
		return
	var n: int = gear_top.size()
	var top: float = float(gear_top[gear])
	var up_at: float = lerpf(UP_LIGHT, UP_FULL, clampf(gas, 0.0, 1.0))
	if gear < n - 1 and ((spd > top * up_at and gas > 0.2) or spd > top * 0.985):
		gear += 1
		_begin(true)
	elif gear > 0:
		var below: float = float(gear_top[gear - 1])
		if spd < below * DOWN_AT or (gas > 0.85 and spd < below * KICKDOWN_AT):
			gear -= 1
			_begin(false)


func _begin(up: bool) -> void:
	shift_t = SHIFT_UP_TIME if up else SHIFT_DOWN_TIME
	shift_dur = shift_t
	shift_depth = SHIFT_UP_DEPTH if up else SHIFT_DOWN_DEPTH
	_hold = MIN_HOLD
	since_shift = 0.0
	shifted.emit(up)
