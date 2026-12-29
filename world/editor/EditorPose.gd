extends RefCounted
## City editor, section 4: where an element stands, and a moved / turned / scaled copy of its value.
## Angles are in the (x, z) plane in radians (the same as EditorIndex).

const RAD := ["lamps", "signals", "parked"]
const DEG_AT := {"buildings": 7, "models": 4, "lots": 4, "stacks": 2, "gantries": 2, "ships": 2, "cranes": 2, "tanks": 2}
const MOVABLE := ["assets", "buildings", "models", "lots", "kit", "planes", "cars", "trees", "av_trees", "palms", "lamps",
	"signals", "parked", "containers", "stacks", "gantries", "ships", "cranes", "tanks", "special"]


static func at(cat: String, v: Array) -> Vector2:
	match cat:
		"assets": return Vector2(v[1], v[3])
		"kit": return Vector2(v[1][0], v[1][1])
		"planes", "cars": return Vector2(v[0][0], v[0][1])
		"special": return Vector2(v[1], v[2])
	return Vector2(v[0], v[1])


static func yaw(cat: String, v: Array) -> float:
	if cat == "assets":
		return -deg_to_rad(v[4])
	if cat in RAD:
		return v[2]
	if DEG_AT.has(cat):
		return deg_to_rad(v[DEG_AT[cat]])
	match cat:
		"kit": return deg_to_rad(v[2])
		"planes": return deg_to_rad(v[1])
		"special": return deg_to_rad(v[3])
	return 0.0


## New position p, turned by "turn" radians, sizes times k. y is used by assets only. Kinds without an angle / size ignore them.
static func changed(cat: String, v: Array, p: Vector2, turn := 0.0, k := 1.0, y := NAN) -> Array:
	var o: Array = v.duplicate(true)
	var x := snappedf(p.x, 0.01)
	var z := snappedf(p.y, 0.01)
	match cat:
		"assets":
			o[1] = x
			o[3] = z
			if not is_nan(y):
				o[2] = snappedf(y, 0.01)
		"kit": o[1] = [x, z]
		"planes", "cars": o[0] = [x, z]
		"special":
			o[1] = x
			o[2] = z
		_:
			o[0] = x
			o[1] = z
	var deg := rad_to_deg(turn)
	if cat == "assets":
		o[4] = wrapf(float(o[4]) - deg, -180.0, 180.0)
		o[5] = clampf(float(o[5]) * k, 0.05, 50.0)
		return o
	if cat in RAD:
		o[2] = float(o[2]) + turn
	elif DEG_AT.has(cat):
		o[DEG_AT[cat]] = float(o[DEG_AT[cat]]) + deg
	elif cat == "kit":
		o[2] = float(o[2]) + deg
		o[3] = float(o[3]) * k
	elif cat == "planes":
		o[1] = float(o[1]) + deg
	elif cat == "special":
		o[3] = float(o[3]) + deg
		o[4] = float(o[4]) * k
		o[5] = float(o[5]) * k
	var sizes: Array = {"buildings": [2, 3, 4], "models": [2, 3], "lots": [2, 3], "ships": [3]}.get(cat, [])
	for i in sizes:
		o[i] = float(o[i]) * k
	return o


## Assets: [id, x, y, z, yaw, scale, pitch, roll, sx, sy, sz] (the last five are optional).
static func full(v: Array) -> Array:
	var o := v.duplicate(true)
	var extra := [0.0, 0.0, 1.0, 1.0, 1.0]
	while o.size() < 11:
		o.append(extra[o.size() - 6])
	return o


static func rotation(v: Array) -> Basis:
	var o := full(v)
	return Basis.from_euler(Vector3(deg_to_rad(o[6]), deg_to_rad(o[4]), deg_to_rad(o[7])))


static func scale_of(v: Array) -> Vector3:
	var o := full(v)
	return Vector3(o[8], o[9], o[10]) * float(o[5])
