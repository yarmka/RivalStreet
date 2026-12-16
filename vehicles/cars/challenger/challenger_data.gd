extends RefCounted
## بيانات سيارة: challenger

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# 4 tailpipes (2 each side) measured from the glb: x +-0.574 / +-0.473, y 0.28, mouth 0.111 in front of the rear end
const PROFILE := {
	"model": "res://vehicles/dodge_challenger/dodge_challenger_srt.glb", "wheelbase": 2.958 * SIZE_MULT, "length": 5.014 * SIZE_MULT,
	"half_track": 0.749 * SIZE_MULT, "yaw_fix": 0.0,   # the Challenger glb (prepared for RivalStreet) has its wheel axles exactly along X
	"handle": Vector3(0.925, 0.879, -0.461) * SIZE_MULT, "hips": Vector3(0.354, 0.60, -0.26) * SIZE_MULT, "wheel": Vector3(0.37, 0.92, 0.29) * SIZE_MULT,
	"tyre_r": 0.371 * SIZE_MULT, "wheel_r": 0.371 * SIZE_MULT, "lamp_hy": 0.68, "lamp_ty": 0.84, "awd": false,   # rear-wheel drive; wheel_r = physics tyre radius (bigger tyres than the other cars)
	"engine_sound": true,
	# gearbox + engine: 8-speed auto, 6.4 V8 (NA): torque builds up slowly. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 1950.0, "stiff": 1.0, "arb": 1.0, "lsd": 0.3, "brake_bias": 0.62, "aero_front": 0.42, "roll_f": 0.66, "roll_r": 0.74, "launch": 24800.0, "power": 593500.0, "max_speed": 70.3, "top_kmh": 250.0, "gear_top": [14.8, 22.2, 33.2, 41.7, 54.0, 69.7, 83.0, 104.0], "torque": [0.72, 0.45, 0.6, 0.28], "drag": 0.52, "downforce": 0.35, "crr": 0.013, "drive": "rwd", "grip_f": 1.4, "grip_r": 1.38, "soft_grip": 0.5, "soft_roll": 5.0, "brake": 5000.0,   # Challenger (Hellcat Redeye): 807 hp, ~1950 kg, 0-100 ~4.4 s, 250 km/h, RWD
	"exh_x": 0.574 * SIZE_MULT, "exh_x2": 0.473 * SIZE_MULT, "exh_y": 0.280 * SIZE_MULT, "exh_z": 0.111 * SIZE_MULT, "exh_r": 0.045}

# Challenger: door + spoiler exist in the glb; mirrors (one mesh for both sides) and the front / rear fascia are cut out
const DAMAGE := {
	"Driver_Door": {"find": "Driver_Door", "kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 38.0,
		"carve": [{"src": "Body_paint", "by": "mirror", "mirror_of": "Driver_Door"}, {"src": "Chrome_trim", "by": "mirror", "mirror_of": "Driver_Door"},
			{"src": "Window_glass", "by": "mirror", "mirror_of": "Driver_Door"}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Spoiler": {"find": "Spoiler", "kind": "door", "mass": 8.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_MirrorPX": {"kind": "single", "sign": -1.0, "mass": 2.0,
		"carve": [{"src": "Mirrors_shell", "by": "tri", "min": Vector3(0.0, -9, -9)}, {"src": "Mirrors_glass", "by": "tri", "min": Vector3(0.0, -9, -9)}],
		"anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorNX": {"kind": "single", "sign": 1.0, "mass": 2.0,
		"carve": [{"src": "Mirrors_shell", "by": "tri"}, {"src": "Mirrors_glass", "by": "tri"}],
		"anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_BumperF": {"kind": "bar", "dir_z": 1.0, "mass": 20.0,
		"carve": [{"src": "Grille", "by": "all"}, {"src": "Metal_front", "by": "all"}, {"src": "Black_metal", "by": "tri", "min": Vector3(-9, -9, 0.9)},
			{"src": "Carbon_lower", "by": "tri", "min": Vector3(-9, -9, 0.88)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300.0}]},
	"Part_BumperR": {"kind": "bar", "dir_z": -1.0, "mass": 18.0,
		"carve": [{"src": "Rear_black", "by": "all"}, {"src": "Carbon_lower", "by": "tri", "max": Vector3(9, 9, 0.1)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330.0}]},
	# the hood: the carbon panel in front of the windshield + the painted strips beside it (found from the mesh layout of the glb)
	"Part_Hood": {"kind": "hood", "shape": true, "mass": 28.0,
		"carve": [{"src": "Carbon_upper", "by": "tri", "min": Vector3(-9, -9, 0.743)},
			{"src": "Body_paint", "by": "tri", "min": Vector3(-0.875, 0.46, 0.739), "max": Vector3(0.875, 9, 0.943)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
}

const LOOK_MATS := {"body": ["Carosserie"], "rim": ["RIMS_BLACK"], "caliper": ["Material.009"], "light": ["Material.003"]}

const DEFAULT_COLORS := {"body": Color(0.04, 0.0, 0.14), "rim": Color(0.04, 0.04, 0.04), "caliper": Color(0.04, 0.0, 0.14), "light": Color(1.0, 1.0, 1.0), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]

## الـ Challenger: الكبوت من z≈1.22 لين 2.3 (من الـ glb) = مركزه 0.15 من مقدمة الهيكل، نصف مداه 0.11 من الطول
const DECAL_ZONES := {
	"hood": {"from_end": 0.15, "hv": 0.11},
}

const EXTRA_BODY_MESHES := ["Carbon_upper"]
