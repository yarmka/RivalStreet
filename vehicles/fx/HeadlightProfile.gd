extends RefCounted
## Procedural low-beam pattern for the head lamps (SpotLight3D.light_projector): one shared 128x128 greyscale texture, made once in code (no asset file).
## What it gives, like the head lamps of a modern game / a real car:
##   * a wide, flat beam (much wider than tall) that is brightest just under the cut-off line, then fades out down the road;
##   * a SHARP cut-off line near the horizon (almost nothing above it, so no light in the eyes of the oncoming driver / on the sky);
##   * the cut-off rises a little on the right side (the kick-up that lights the kerb and road signs; right-hand traffic);
##   * a soft hot spot a little left of the centre, and a smooth fade to black at the border of the cone (no visible square edge).
## The texture multiplies the light, so a lamp that uses it needs more light_energy than one without it (see LIGHT_GAIN).
## Cost: one extra texture sample per lit pixel of that light, nothing per frame, no reflection / shadow work.

const SIZE := 128
## light_energy multiplier to keep the same average brightness as a plain spot when the projector is used.
const LIGHT_GAIN := 2.8

static var _tex: ImageTexture = null


static func low_beam() -> Texture2D:
	if _tex != null:
		return _tex
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_L8)
	for y in SIZE:
		var v: float = (float(y) + 0.5) / float(SIZE) * 2.0 - 1.0   # +1 = down
		for x in SIZE:
			var u: float = (float(x) + 0.5) / float(SIZE) * 2.0 - 1.0   # +1 = right
			var k: float = _value(u, v)
			img.set_pixel(x, y, Color(k, k, k, 1.0))
	_tex = SafeTex.from_image(img)
	return _tex


static func _value(u: float, v: float) -> float:
	var r: float = sqrt(u * u + v * v)
	var fade: float = 1.0 - smoothstep(0.78, 1.0, r)
	if fade <= 0.0:
		return 0.0
	# cut-off line (v of the line; the light axis is pitched ~4 deg down, so the horizon sits a little above the centre of the picture)
	var cut: float = -0.10 - 0.12 * smoothstep(0.0, 0.40, u)
	var lit: float = smoothstep(cut - 0.035, cut + 0.035, v)
	var base: float = lerpf(0.02, 1.0, lit)
	var horiz: float = exp(-pow(u / 0.80, 2.0))
	var vert: float = exp(-pow((v - 0.08) / 0.70, 2.0))
	var hot: float = 1.0 + 0.55 * exp(-((u + 0.12) * (u + 0.12) / 0.05 + (v - 0.10) * (v - 0.10) / 0.04))
	return clampf(base * horiz * vert * hot * fade, 0.0, 1.0)
