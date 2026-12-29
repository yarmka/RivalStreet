extends RefCounted
## Baked ground-material grid of the city slab (generated from assets/map/city_building_set_1.glb: road mesh heights + the
## RoadsGround texture colours). Cell code: 0 = plain concrete (plaza / block ground), 1 = asphalt (street), 2 = sidewalk paving.
## Run-length encoded as (value, length_lo, length_hi) triplets, then base64. Cell size 0.5 m, origin in CityRoot space.
## Read it through world/SurfaceLookup.gd - nobody else needs this file.

const ORIGIN_X: float = -308.8
const ORIGIN_Z: float = -179.6
const CELL: float = 0.5
const W: int = 0
const H: int = 0
const RLE_B64: String = ""
