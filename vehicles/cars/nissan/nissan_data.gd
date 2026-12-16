extends RefCounted
## بيانات سيارة: nissan

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# the glb has no tailpipes: two stub pipes under the rear bumper
const PROFILE := {
	"model": "res://vehicles/nissan_4x4/nissan_4x4.glb", "wheelbase": 2.803 * SIZE_MULT, "length": 5.011 * SIZE_MULT,
	"half_track": 0.80 * SIZE_MULT, "yaw_fix": 0.0,   # the Nissan glb (prepared for RivalStreet) has its wheel axles exactly along X
	"handle": Vector3(0.905, 0.97, -0.03) * SIZE_MULT, "hips": Vector3(0.36, 0.80, 0.02) * SIZE_MULT, "wheel": Vector3(0.36, 1.08, 0.55) * SIZE_MULT,
	"tyre_r": 0.345 * SIZE_MULT, "wheel_r": 0.345 * SIZE_MULT, "lamp_hy": 0.855, "lamp_ty": 0.91, "awd": true,   # 4x4 pickup: all-wheel drive
	"engine_sound": true,   # own engine sound (Patrol recording, EngineSfx.prefix); no exhaust effects for this car (see _ready: _exh is not created for the nissan)
	# gearbox + engine: 7-speed auto, 2.3 twin-turbo diesel: strong low-rev torque, power peaks early. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 2050.0, "stiff": 0.8, "arb": 0.7, "lsd": 0.1, "brake_bias": 0.62, "aero_front": 0.46, "roll_f": 0.72, "roll_r": 0.8, "launch": 7000.0, "power": 139700.0, "max_speed": 49.2, "top_kmh": 175.0, "gear_top": [10.9, 16.9, 26.4, 37.9, 53.5, 61.9, 69.0], "torque": [0.62, 0.25, 0.5, 0.55], "drag": 0.78, "downforce": 0.25, "crr": 0.016, "awd_front": 0.50, "grip_f": 1.15, "grip_r": 1.1, "soft_grip": 0.85, "soft_roll": 3.5, "brake": 4400.0, "spring_len": 0.38, "com_y": 0.42 * SIZE_MULT,   # 4x4 diesel pickup (Navara class): 190 hp, ~2050 kg, 0-100 ~10.5 s, 175 km/h; max_speed = speed limiter in m/s (top_kmh x 1.012), top_kmh = real top speed (springs / dampers scale with the mass by themselves)
	"cam_dh": 0.22, "foot_y": 0.60 * SIZE_MULT, "eye": Vector3(0.40, 1.44, 0.11),   # camera: every chase / hood view 0.22 m higher; foot_y = ankle height on the cab floor (floor top measured at 0.50-0.55 m); first-person eye point (car metres, SIZE_MULT included)
	"exh_x": 0.30 * SIZE_MULT, "exh_y": 0.36 * SIZE_MULT, "exh_z": 0.10 * SIZE_MULT, "exh_r": 0.045}

const DAMAGE := {
	"Part_BumperF": {"kind": "bar", "shape": true, "dir_z": 1.0, "mass": 22.0, "anchors": [
		{"n": Vector3(1.0, 0.5, 0.5), "limit": 300.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300.0}]},
	"Part_StepR": {"kind": "bar", "shape": true, "dir_z": -1.0, "mass": 18.0, "anchors": [
		{"n": Vector3(1.0, 0.5, 0.5), "limit": 360.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 360.0}]},
	"Part_Hood": {"kind": "hood", "shape": true, "mass": 30.0, "anchors": [
		{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	"Part_MirrorL": {"kind": "single", "sign": 1.0, "mass": 2.0, "anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorR": {"kind": "single", "sign": -1.0, "mass": 2.0, "anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
	"Driver_Door": {"kind": "door", "hole": true, "mass": 35.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 35.0,
		"carve": [{"src": "Body_Paint", "by": "mirror", "mirror_of": "Driver_Door"}, {"src": "Body_Trim", "by": "mirror", "mirror_of": "Driver_Door"},
			{"src": "Body_Glass", "by": "mirror", "mirror_of": "Driver_Door"}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
}

const LOOK_MATS := {"body": ["Paint"], "rim": ["Rim"], "light": ["Lights"]}

const DEFAULT_COLORS := {"body": Color(0.92, 0.92, 0.92), "rim": Color(0.60, 0.60, 0.62), "caliper": Color(0.60, 0.60, 0.62), "light": Color(1.0, 0.95, 0.85), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]
