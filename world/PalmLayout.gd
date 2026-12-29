extends RefCounted
## Palm trees along the sidewalks (CityRoot local metres). Nothing is baked by a tool any more (section 5): the list is generated at start-up
## from the street plan (world/city2/CityNet.gd), one orderly line per curb on the outer side of the sidewalk, away from lamps, traffic lights,
## junctions and bridges. Change the street plan and the palms follow by themselves.
## Format: type (0 = palm_a, 1 = palm_b), x, z, yaw (deg), scale
const _Net = preload("res://world/city2/CityNet.gd")
static var PALMS: Array = _Net.palms()
