extends RefCounted
## Auto-generated city layout (CityRoot local metres). Do not edit by hand.
const TYPES: Array = []  # emptied: old city removed (see world/city2/NewCity.gd)
const BUILDINGS: Array = []  # emptied: old city removed (see world/city2/NewCity.gd)
const _Net = preload("res://world/city2/CityNet.gd")
static var RESTAURANTS: Array = _Net.shops()   # x, z, 0 per place where citizens stop (restaurant, gas station, hospital, school)
static var LAMPS: Array = _Net.lamps()   # section 5: generated from the street plan (world/city2/CityNet.gd)
const ROADS: Array = []  # emptied: old city removed (see world/city2/NewCity.gd)
static var NEW_INTERSECTIONS: Array = _Net.signal_spots()   # section 5: crossings that get traffic lights (x, z)
const EXTRA_LAMPS: Array = []  # emptied: old city removed (see world/city2/NewCity.gd)
