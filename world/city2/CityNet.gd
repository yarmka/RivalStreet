extends RefCounted
## Sections 2 + 3 of the new city: the car road graph (TrafficLanes.NODES / EDGES), the sidewalk routes of the citizens
## (NpcPathData.ROUTES) and the places where citizens stop (CityLayout.RESTAURANTS).
## Everything is generated from the SAME street plan the ground shader paints (NewCity.HZ / VX / river_x), so lanes and routes always
## lie on the painted asphalt / paving. CityRoot local metres (CityRoot sits at the origin). Nothing to re-bake by hand.
##
## Streets (plan units, x S = metres): 6 horizontal streets (NewCity.HZ) that cross the river on the 6 bridges, 6 vertical streets
## (NewCity.VX, three on each side) and one road along each river bank (x = river_x(z) +- 88).

const NC = preload("res://world/city2/NewCity.gd")
const S: float = 0.75
const ASPH_HALF: float = 7.2        # plan units: painted asphalt half width is 7.5, 0.3 kept as margin
const BANK_ROAD: float = 88.0       # river bank road: |x - river_x(z)| = 88
const WALK_C: float = 10.9          # sidewalk centre line distance from the street centre (the paving is 7.8 .. 14)
const PROM_C: float = 77.1          # river-side promenade centre: |x - river_x(z)| (paving 74 .. 80.2)
const GAP: float = 30.0             # plan units between the nodes along the curved bank roads

static var _built: bool = false
static var _nodes: Array = []
static var _edges: Array = []
static var _routes: Array = []


static func traffic_nodes() -> Array:
	_build()
	return _nodes


static func traffic_edges() -> Array:
	_build()
	return _edges


static func routes() -> Array:
	_build()
	return _routes


## [x, z, 0] per place where citizens stop and look at the building (metres). Points are on the street side of the building.
static func shops() -> Array:
	var out: Array = []
	for p in [[412.0, 300.0], [-290.0, 282.0], [290.0, 115.0], [290.0, 245.0]]:   # restaurant, gas station, hospital, school
		out.append(float(p[0]) * S)
		out.append(float(p[1]) * S)
		out.append(0.0)
	return out


static func _slope_k(z: float) -> float:
	var s: float = cos(z * 0.008) * 0.88      # d river_x / dz
	return 1.0 / sqrt(1.0 + s * s)


static func _add_node(x: float, z: float, hw_h: float, hw_v: float) -> int:
	_nodes.append(x * S)
	_nodes.append(z * S)
	_nodes.append(hw_h)
	_nodes.append(hw_v)
	return _nodes.size() / 4 - 1


static func _add_edge(a: int, b: int, w: float) -> void:
	_edges.append(a)
	_edges.append(b)
	_edges.append(w)


static func _build() -> void:
	if _built:
		return
	_built = true
	_nodes = []
	_edges = []
	_routes = []
	_build_traffic()
	_build_walks()


# ---------------------------------------------------------------- cars
static func _build_traffic() -> void:
	var hz: Array = NC.HZ
	var vx: Array = NC.VX
	var hw: float = ASPH_HALF * S
	var rows: Array = []   # per horizontal street: 8 node ids west -> east (3 west streets, bank road W, bank road E, 3 east streets)
	for h in range(6):
		var z: float = hz[h]
		var rx: float = NC.river_x(z)
		var k: float = _slope_k(z)
		var xs: Array = [vx[0], vx[1], vx[2], rx - BANK_ROAD, rx + BANK_ROAD, vx[3], vx[4], vx[5]]
		var row: Array = []
		for c in range(8):
			var hv: float = hw * k if (c == 3 or c == 4) else hw
			row.append(_add_node(float(xs[c]), z, hw, hv))
		rows.append(row)
	# horizontal streets (c 3 -> 4 is the bridge over the river)
	for h in range(6):
		for c in range(7):
			_add_edge(rows[h][c], rows[h][c + 1], hw * 2.0)
	# vertical streets
	for c in [0, 1, 2, 5, 6, 7]:
		for h in range(5):
			_add_edge(rows[h][c], rows[h + 1][c], hw * 2.0)
	# the two bank roads follow the curve of the river: extra nodes between the cross streets
	for c in [3, 4]:
		var side: float = -1.0 if c == 3 else 1.0
		for h in range(5):
			var z0: float = hz[h]
			var z1: float = hz[h + 1]
			var n: int = int(ceil((z1 - z0) / GAP))
			var prev: int = rows[h][c]
			for i in range(1, n + 1):
				var cur: int
				if i == n:
					cur = rows[h + 1][c]
				else:
					var z: float = z0 + (z1 - z0) * float(i) / float(n)
					cur = _add_node(NC.river_x(z) + side * BANK_ROAD, z, 0.0, hw * _slope_k(z))
				var w: float = minf(float(_nodes[prev * 4 + 3]), float(_nodes[cur * 4 + 3])) * 2.0
				_add_edge(prev, cur, w)
				prev = cur


# ---------------------------------------------------------------- citizens
## Closed loop around every block (centre line of its sidewalk) + an open promenade strip between the bank road and the river.
static func _build_walks() -> void:
	var hz: Array = NC.HZ
	var vx: Array = NC.VX
	# column boundaries: [kind, value]: kind 0 = fixed x, 1 = river_x(z) + value
	var cols: Array = [[0, vx[0]], [0, vx[1]], [0, vx[2]], [1, -BANK_ROAD], [1, BANK_ROAD], [0, vx[3]], [0, vx[4]], [0, vx[5]]]
	for h in range(5):
		var z0: float = hz[h] + WALK_C
		var z1: float = hz[h + 1] - WALK_C
		for c in range(7):
			if c == 3:
				continue   # the river lies between the bank roads
			var left: Array = cols[c]
			var right: Array = cols[c + 1]
			var row: Array = [1]
			# top edge, left -> right
			_pt(row, _bx(left, z0, WALK_C), z0)
			_pt(row, _bx(right, z0, -WALK_C), z0)
			# right edge, down (sampled when it follows the river)
			if int(right[0]) == 1:
				var zz: float = z0 + 20.0
				while zz < z1 - 10.0:
					_pt(row, _bx(right, zz, -WALK_C), zz)
					zz += 20.0
			_pt(row, _bx(right, z1, -WALK_C), z1)
			_pt(row, _bx(left, z1, WALK_C), z1)
			# left edge, back up
			if int(left[0]) == 1:
				var zu: float = z1 - 20.0
				while zu > z0 + 10.0:
					_pt(row, _bx(left, zu, WALK_C), zu)
					zu -= 20.0
			_routes.append(row)
		# river-side promenades (open routes)
		for side in [-1.0, 1.0]:
			var pr: Array = [0]
			var zp: float = hz[h] + 13.0
			var ze: float = hz[h + 1] - 13.0
			while zp < ze:
				_pt(pr, NC.river_x(zp) + side * PROM_C, zp)
				zp += 20.0
			_pt(pr, NC.river_x(ze) + side * PROM_C, ze)
			_routes.append(pr)


## x of a column boundary at z (plan units), moved `inset` towards the block.
static func _bx(col: Array, z: float, inset: float) -> float:
	if int(col[0]) == 0:
		return float(col[1]) + inset
	return NC.river_x(z) + float(col[1]) + inset


static func _pt(row: Array, x: float, z: float) -> void:
	row.append(x * S)
	row.append(z * S)


# ---------------------------------------------------------------- section 5: street furniture (lamps, palms, traffic lights)
## Generated from the same street plan as the painted ground (plan units; the result is in metres, CityRoot local).
## Paving of a street = 7.8 .. 14 plan units from its centre line, the kerb ends at 15, the citizen routes run at WALK_C = 10.9.
## Lamps stand on the street side of the paving (8.4), palms on its outer side (12.8): both clear of the routes and never on the asphalt.
const LAMP_OFF: float = 8.4
const LAMP_STEP: float = 30.0      # between two lamps along one street; the side alternates, so one lamp every 22 m per street
const PALM_OFF: float = 12.8
const PALM_STEP: float = 45.0
const LAMP_CROSS: float = 18.0     # no lamp closer than this to the centre line of a crossing street (corners belong to the traffic lights)
const PALM_CROSS: float = 22.0
const RIVER_CLEAR: float = 106.0   # nearer to the river than this = bridge / quay / bank-road junction: nothing is planted
const EDGE_X: float = 470.0
const EDGE_Z: float = 320.0

static var _dressed: bool = false
static var _lamps: Array = []      # type (0), x, z, yaw degrees  (metres)
static var _palms: Array = []      # type (0 / 1), x, z, yaw degrees, scale
static var _signals: Array = []    # x, z of the crossings that get traffic lights (metres)


## Flat array: type, x, z, yaw (degrees) per street lamp. The arm points to the street.
static func lamps() -> Array:
	_dress()
	return _lamps


## Flat array: type, x, z, yaw (degrees), scale per palm.
static func palms() -> Array:
	_dress()
	return _palms


## Flat array: x, z per crossing with traffic lights.
static func signal_spots() -> Array:
	_dress()
	return _signals


static func _near_any(v: float, list: Array, clear: float) -> bool:
	for a in list:
		if absf(v - float(a)) < clear:
			return true
	return false


static func _dress() -> void:
	if _dressed:
		return
	_dressed = true
	_lamps = []
	_palms = []
	_signals = []
	var hz: Array = NC.HZ
	var vx: Array = NC.VX
	# the bank roads follow the river: their x depends on z
	for kind in 3:
		var lines: Array = []   # horizontal streets / vertical streets / the two bank roads
		match kind:
			0:
				lines = hz
			1:
				lines = vx
			_:
				lines = [-1.0, 1.0]
		for li in lines.size():
			for step_kind in 2:   # 0 = lamps, 1 = palms
				var step: float = LAMP_STEP if step_kind == 0 else PALM_STEP
				var limit: float = EDGE_X if kind == 0 else EDGE_Z
				var t: float = -limit + (14.0 if step_kind == 0 else 0.0)
				var n: int = 0
				while t < limit:
					var sides: Array = [-1.0, 1.0]
					for side in sides:
						_try_plant(kind, float(lines[li]), t, float(side), step_kind, n)
					t += step
					n += 1
	# the big open places [x, z, yaw] (plan units): port, stadium, garage, parking
	for p in [[-482.0, -200.0, 90.0], [-482.0, -165.0, 90.0], [-482.0, -130.0, 90.0], [-482.0, -95.0, 90.0],
			[250.0, -44.0, 0.0], [290.0, -44.0, 0.0], [330.0, -44.0, 0.0], [250.0, 54.0, 180.0], [290.0, 54.0, 180.0], [330.0, 54.0, 180.0],
			[-440.0, 168.0, 180.0], [-384.0, 168.0, 180.0], [384.0, 232.0, 0.0], [440.0, 232.0, 0.0], [384.0, 298.0, 180.0], [440.0, 298.0, 180.0]]:
		_lamps.append_array([0.0, float(p[0]) * S, float(p[1]) * S, float(p[2])])
	# the bridges: the SAME lamps as the streets (street lamp pack, baked light, breakable), on both sidewalks
	for z in hz:
		for u in [-56.0, -28.0, 0.0, 28.0, 56.0]:
			for side in [-1.0, 1.0]:
				var dz: float = float(side) * LAMP_OFF
				var bx: float = (NC.river_x(float(z) + dz) + u) * S
				var bz: float = (float(z) + dz) * S
				_lamps.append_array([0.0, bx, bz, 0.0 if side < 0.0 else 180.0])
	# traffic lights on all 36 crossings
	for z in hz:
		for x in vx:
			_signals.append(float(x) * S)
			_signals.append(float(z) * S)


## kind 0: horizontal street at z = line, t = x.   kind 1: vertical street at x = line, t = z.   kind 2: bank road (line = side), t = z.
static func _try_plant(kind: int, line: float, t: float, side: float, step_kind: int, n: int) -> void:
	var x: float
	var z: float
	var yaw: float
	var clear: float = LAMP_CROSS if step_kind == 0 else PALM_CROSS
	var off: float = LAMP_OFF if step_kind == 0 else PALM_OFF
	var toward: float = -side      # direction from the plant to the street centre line
	match kind:
		0:
			x = t
			z = line + side * off
			var rd: float = absf(x - NC.river_x(z))
			# lamps run right up to the bridges (which carry their own), skipping the bank-road asphalt; palms keep away from the river
			var wet: bool = (rd < 70.0 or absf(rd - BANK_ROAD) < 14.0) if step_kind == 0 else rd < RIVER_CLEAR
			if wet or _near_any(x, NC.VX, clear):
				return
			yaw = 0.0 if toward > 0.0 else 180.0
		1:
			x = line + side * off
			z = t
			if _near_any(z, NC.HZ, clear):
				return
			yaw = 90.0 * toward
		_:
			z = t
			x = NC.river_x(z) + line * BANK_ROAD + side * off
			if _near_any(z, NC.HZ, clear):
				return
			yaw = 90.0 * toward
	if step_kind == 0:
		_lamps.append(0.0)
		_lamps.append(x * S)
		_lamps.append(z * S)
		_lamps.append(yaw)
	else:
		_palms.append(float(n % 2))
		_palms.append(x * S)
		_palms.append(z * S)
		_palms.append(float((n * 137) % 360))
		_palms.append(0.9 + float((n * 7) % 5) * 0.05)
