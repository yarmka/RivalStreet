extends RefCounted
## What is the ground made of at a point? Used by the footsteps (and anything else that needs a material).
##
## Order of decision:
##   1. The body that was hit can carry  set_meta("surface", "<name>")  -> that name (crates "wood", restaurants "tile", ...).
##   2. The city ground has one collision shape for everything, so its body is tagged "city_grid" and the material comes from
##      the surface grid world/city2/SurfaceBake.gd bakes on the device at the first start (asphalt / sidewalk paving / concrete /
##      sand / gravel / grass), straight from the new city's plan. Until the grid is ready (or outside it) the live plan answers.
##   3. The beach body is tagged "sand". Height decides the rest: under the waterline = "water" (shallow wading),
##      the strip just above it = "wet_sand".
## Names returned always exist in ui/../audio/FootstepSfx.gd (SURFACES).

const _NewCity = preload("res://world/city2/NewCity.gd")
const _Bake = preload("res://world/city2/SurfaceBake.gd")

const SEA_Y: float = -1.5          # old sea level (world metres); the new city uses NewCity.WATER_Y
const WATER_DEPTH: float = 0.10    # ground this far under the water level or deeper: wading
const WET_BAND: float = 0.55       # sand up to this far over the water level is wet

const DEFAULT_SURFACE := "concrete"


## Material name under world point `pos` on `collider` (collider may be null).
## `foot` = true: for the footsteps. A body may then carry set_meta("foot_surface", "<name>") that only the steps hear
## (the bridge decks: asphalt for tyres and bullets, hollow metal under the shoes).
static func resolve(collider: Object, pos: Vector3, foot: bool = false) -> String:
	# a map with several materials on one ground body (world/maps/MountainForest.gd) answers by itself
	if collider != null and collider.has_meta("surface_fn"):
		var fn: Callable = collider.get_meta("surface_fn")
		if fn.is_valid():
			return String(fn.call(pos))
	var surface: String = DEFAULT_SURFACE
	if collider != null and collider.has_meta("surface"):
		surface = String(collider.get_meta("surface"))
		if foot and collider.has_meta("foot_surface"):
			surface = String(collider.get_meta("foot_surface"))
		if surface == "city_grid":
			surface = _city_surface(collider, pos)
		elif surface == "bridge_walk":
			surface = _NewCity.bridge_surface(pos.z)
	# the beach: the waterline decides wet sand / wading
	if surface == "sand":
		var above: float = pos.y - (_NewCity.WATER_Y if _NewCity.active else SEA_Y)
		if above < -WATER_DEPTH:
			return "water"
		if above < WET_BAND:
			return "wet_sand"
	return surface


static func _city_surface(_collider: Object, pos: Vector3) -> String:
	if not _NewCity.active:
		return DEFAULT_SURFACE
	var baked: String = _Bake.name_at(pos.x, pos.z)   # the baked grid (1 m cells); "" = not ready / outside it
	return baked if baked != "" else _NewCity.surface_at(pos.x, pos.z)


## Section 1 (smart citizens): is this world x/z point sidewalk paving? (CityRoot is only translated, so local = world - offset)
static func is_sidewalk(world_x: float, world_z: float, offset: Vector2) -> bool:
	if not _NewCity.active:
		return true
	var lx: float = world_x - offset.x
	var lz: float = world_z - offset.y
	var c: int = _Bake.code_at(lx, lz)
	if c >= 0:
		return c == _Bake.C_PAVING
	return _NewCity.is_paving(lx, lz)
