class_name AiRate
extends RefCounted
## One place for the update rate of everything that is NOT the player's own world.
## The world physics tick is the player's setting (physics_hz: 30 / 45 / 60 / 90 / 120): player, player car, helicopter, drone and
## everything the player owns run at that rate. Police, traffic, bots and citizens run at ai_hz(), which follows it:
##   world 45 -> 25 Hz, 60 -> 40, 90 -> 60 (cap), 120 -> 60, 30 -> 20 (floor)   (rule: world - 20, clamped to 20..60)
## A Gate keeps a time credit, so the average rate is exact even when it is not a divisor of the tick (60 -> 40 runs 2 of 3 ticks).

static var world_hz: int = 45
static var tick: float = 1.0 / 25.0
## Smart script load: 1.0 = the normal AI rate. FrameGovernor raises it (up to MAX_LOAD) while the real frame time is over budget and lowers it
## again when there is room, so ALL AI scripts (police, traffic, citizens, bots: every Gate) slow down together exactly as much as needed
## and recover by themselves. Cheap and automatic: nothing else has to be changed.
const MAX_LOAD: float = 2.5
static var load_factor: float = 1.0


static func ai_hz_for(world: int) -> int:
	return clampi(world - 20, 20, 60)


static func set_world_hz(hz: int) -> void:
	world_hz = hz
	tick = 1.0 / float(ai_hz_for(hz))


class Gate:
	extends RefCounted
	var _credit: float = 0.0
	var _elapsed: float = 0.0
	var slow: float = 1.0   # 1.0 = the AI rate; 2.0 = half of it (for systems that do not need to be fast)

	func _init(slow_factor: float = 1.0) -> void:
		slow = maxf(slow_factor, 1.0)

	## Call every physics frame with its delta. Returns the time to simulate now (> 0), or 0.0 when this frame is skipped.
	func step(delta: float) -> float:
		_credit += delta
		_elapsed += delta
		var tk: float = AiRate.tick * slow * AiRate.load_factor
		if _credit < tk - 0.0005:
			return 0.0
		_credit = minf(_credit - tk, tk)   # carry the remainder (never more than one tick: no bursts after a hitch)
		var d: float = _elapsed
		_elapsed = 0.0
		return d
