extends RefCounted
## Cuts a seamless slide loop out of the existing running_slide clip (at run time, the source file is not changed).

const HALF_WINDOW: float = 0.12   # s taken on each side of the lowest pose
const FPS: float = 30.0


## Time of the lowest hips pose in the clip (the middle of the low part).
static func low_time(anim: Animation) -> float:
	for t in anim.get_track_count():
		if anim.track_get_type(t) != Animation.TYPE_POSITION_3D or not String(anim.track_get_path(t)).to_lower().ends_with("hips"):
			continue
		var low: float = INF
		var high: float = -INF
		for k in anim.track_get_key_count(t):
			var y: float = (anim.track_get_key_value(t, k) as Vector3).y
			low = minf(low, y)
			high = maxf(high, y)
		var first: float = -1.0
		var last: float = -1.0
		for k in anim.track_get_key_count(t):
			if (anim.track_get_key_value(t, k) as Vector3).y <= low + (high - low) * 0.15:
				if first < 0.0:
					first = anim.track_get_key_time(t, k)
				last = anim.track_get_key_time(t, k)
			elif first >= 0.0:
				break
		if first >= 0.0:
			return clampf((first + last) * 0.5, anim.length * 0.2, anim.length * 0.7)
	return anim.length * 0.45


## The window around the low pose played forward then backward = no seam.
static func make_loop(source: Animation) -> Animation:
	var center: float = low_time(source)
	var half: int = int(round(HALF_WINDOW * FPS))
	var loop := Animation.new()
	loop.length = float(half * 4) / FPS
	loop.loop_mode = Animation.LOOP_LINEAR
	for t in source.get_track_count():
		var type: int = source.track_get_type(t)
		if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
			continue
		var n: int = loop.add_track(type)
		loop.track_set_path(n, source.track_get_path(t))
		for i in half * 4:
			# 0 -> +half -> -half -> 0
			var step: int = i if i <= half else (half * 2 - i if i <= half * 3 else i - half * 4)
			var at: float = clampf(center + float(step) / FPS, 0.0, source.length)
			var key: float = float(i) / FPS
			if type == Animation.TYPE_POSITION_3D:
				loop.position_track_insert_key(n, key, source.position_track_interpolate(t, at))
			elif type == Animation.TYPE_ROTATION_3D:
				loop.rotation_track_insert_key(n, key, source.rotation_track_interpolate(t, at))
			else:
				loop.scale_track_insert_key(n, key, source.scale_track_interpolate(t, at))
	return loop
