class_name SurfaceGrip
extends RefCounted
## Grip of the road under a tyre as a share of dry asphalt: the material (hard surfaces) and the weather (rain wets it, snow covers it).
## Soft ground (sand / grass / gravel / mud) keeps its per-car factor (p_soft_grip); this table adds what the car does not know about:
## wet paving, wet metal, snow. Values from typical tyre friction: dry asphalt ~1.0, wet asphalt ~0.7, wet paint / metal ~0.55, snow ~0.45.

## dry grip of the material
const DRY := {"asphalt": 1.0, "concrete": 0.96, "tile": 0.88, "metal": 0.82, "wood": 0.90}
## how much of the grip a fully wet surface loses
const WET_LOSS := {"asphalt": 0.30, "concrete": 0.34, "tile": 0.50, "metal": 0.45, "wood": 0.38, "grass": 0.14, "mud": 0.10, "gravel": 0.06, "sand": 0.0, "wet_sand": 0.0, "water": 0.0}
## how much of the grip a full snow cover takes (section 8: the car SLIDES in snow). Asphalt keeps a bit more (the tyres melt / grind the snow), hard paving loses most.
const SNOW_LOSS := {"asphalt": 0.55, "concrete": 0.64, "tile": 0.64, "metal": 0.64, "wood": 0.64, "grass": 0.45, "gravel": 0.45, "sand": 0.45, "wet_sand": 0.45, "mud": 0.35, "water": 0.0}
const SNOW_LOSS_DEFAULT := 0.60


## surface = name from world/SurfaceLookup.gd, wet = 0..1 (WeatherController.wetness), snow = 0..1 (WeatherController.snow_cover).
static func factor(surface: String, wet: float, snow: float) -> float:
	var k: float = float(DRY.get(surface, 1.0))
	k *= 1.0 - float(WET_LOSS.get(surface, 0.25)) * clampf(wet, 0.0, 1.0)
	k *= 1.0 - float(SNOW_LOSS.get(surface, SNOW_LOSS_DEFAULT)) * clampf(snow, 0.0, 1.0)
	return k
