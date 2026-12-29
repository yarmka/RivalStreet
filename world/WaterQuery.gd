extends RefCounted
## One place that answers "where is the water surface here?" for the swimming player (player/SwimController.gd) and, later,
## for the wave system. Everything that has to agree with the sea (swim float height, ledge grab, wave push) asks here.
##
## The sea plane is the "Sea" node built at runtime by world/city2/NewCity.gd (SEA_Y = -1.5). SwimController registers it the first
## time it finds it (register_sea). Until then the default level below is used.
##
## Waves (section 3 of the swimming plan, done by world/SeaController.gd + world/SeaWaves.gd): set `wave_func` to a Callable(x: float, z: float) -> float that returns the height of
## the wave (metres, relative to the flat sea level) at that world position. surface_y() adds it, so swimmers rise and fall
## with exactly the waves the shader draws, as long as that function and the shader use the same wave numbers.

const DEFAULT_SEA_Y: float = -1.5   # old sea level; the new city uses NewCity.WATER_Y
const NO_WATER: float = -1.0e9      # what lake_fn returns where there is no water

## LAKE MODE (Mountain Forest map): the map sets `lake_fn` = Callable(x: float, z: float) -> float that returns the flat water level at that
## point (lake and river), or NO_WATER. While it is valid, swimming works in that water (no sea / city slab needed) and `wave_func` can still add waves.
static var lake_fn: Callable = Callable()

static var sea_y: float = DEFAULT_SEA_Y
static var has_rect: bool = false
static var rect_min: Vector2 = Vector2.ZERO   # footprint of the city slab (x, z), world space
static var rect_max: Vector2 = Vector2.ZERO
static var wave_func: Callable = Callable()
static var fx_height: Callable = Callable()   # Callable(x, z) -> metres: waves made by the bodies in the water (set by WaterEffects.gd)


static func lake_mode() -> bool:
	return lake_fn.is_valid()


## Flat water level (no waves) at `pos`: the lake / river level in lake mode (NO_WATER outside the water), else the sea level.
static func flat_y(pos: Vector3) -> float:
	if lake_fn.is_valid():
		return float(lake_fn.call(pos.x, pos.z))
	return sea_y


## World height of the water surface above / below the world position `pos` (only x and z are used).
static func surface_y(pos: Vector3, with_fx: bool = true) -> float:
	var y: float = flat_y(pos)
	if y <= NO_WATER * 0.5:
		return NO_WATER
	if wave_func.is_valid():
		y += float(wave_func.call(pos.x, pos.z))
	if with_fx and fx_height.is_valid():
		y += float(fx_height.call(pos.x, pos.z))   # section 3: rings / ripples / wakes of the bodies in the water (world/WaterEffects.gd)
	return y


## Wave height above the flat sea level at `pos` (negative in a trough).
static func wave_height(pos: Vector3) -> float:
	var f: float = flat_y(pos)
	if f <= NO_WATER * 0.5:
		return 0.0
	return surface_y(pos) - f


## Flat sea level without waves.
static func base_y() -> float:
	return sea_y


## Metres from `pos` to the edge of the city slab (0 over the slab). -1 when the slab size is not known yet.
static func slab_distance(pos: Vector3) -> float:
	if not has_rect:
		return -1.0
	var c: Vector2 = (rect_min + rect_max) * 0.5
	var hs: Vector2 = (rect_max - rect_min) * 0.5
	var q: Vector2 = Vector2(absf(pos.x - c.x), absf(pos.z - c.y)) - hs
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length()


static func slab_centre() -> Vector3:
	var c: Vector2 = (rect_min + rect_max) * 0.5
	return Vector3(c.x, sea_y, c.y)


## Reads the sea level and the slab footprint from the sea MeshInstance3D built by NewCity._build_water.
static func register_sea(sea: MeshInstance3D) -> void:
	if sea == null:
		return
	sea_y = sea.global_position.y
	var plane := sea.mesh as PlaneMesh
	var mat: ShaderMaterial = null
	if plane != null:
		mat = plane.material as ShaderMaterial
	if mat == null:
		mat = sea.material_override as ShaderMaterial
	if mat == null and sea.mesh is ArrayMesh:
		mat = (sea.mesh as ArrayMesh).surface_get_material(0) as ShaderMaterial   # the wave mesh built by world/SeaController.gd
	if mat == null:
		return
	var lo: Variant = mat.get_shader_parameter("city_min")
	var hi: Variant = mat.get_shader_parameter("city_max")
	if lo is Vector2 and hi is Vector2:
		rect_min = lo
		rect_max = hi
		has_rect = true
