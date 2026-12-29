extends RefCounted
## بيانات سيارة: bmw

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT

# exhaust tips: half the distance between the pipes / height above the ground (car metres)
const PROFILE := {
	"model": "res://vehicles/bmw_m4/2021_bmw_m4_competition.glb", "wheelbase": 2.857 * SIZE_MULT, "length": 4.794 * SIZE_MULT,
	"half_track": 0.81 * SIZE_MULT, "yaw_fix": 0.34906585,   # the BMW glb has the front wheels' axles baked 20 deg off (measured from the mesh)
	"handle": Vector3(0.93, 0.95, -0.32) * SIZE_MULT, "hips": Vector3(0.37, 0.56, -0.28) * SIZE_MULT, "wheel": Vector3(0.386, 0.88, 0.27) * SIZE_MULT,
	"tyre_r": 0.38, "lamp_hy": 0.72, "lamp_ty": 0.85, "awd": true, "engine_sound": true,
	# gearbox + engine: 8-speed auto (ZF 8HP), S58 twin-turbo: flat torque from low revs. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 1775.0, "stiff": 1.1, "arb": 1.15, "lsd": 0.25, "brake_bias": 0.6, "aero_front": 0.42, "roll_f": 0.64, "roll_r": 0.72, "launch": 17800.0, "power": 370000.0, "max_speed": 73.1, "top_kmh": 260.0, "gear_top": [12.8, 20.0, 30.5, 37.2, 48.9, 64.0, 78.0, 100.0], "torque": [0.62, 0.22, 0.78, 0.2], "drag": 0.46, "downforce": 0.7, "crr": 0.013, "awd_always": true, "awd_front": 0.35, "grip_f": 1.5, "grip_r": 1.4, "soft_grip": 0.55, "soft_roll": 5.0, "brake": 5200.0,   # M4 Competition xDrive: 503 hp, ~1775 kg, 0-100 ~3.5 s (4WD switch on), 260 km/h
	"exh_x": 0.44, "exh_x2": 0.31, "exh_y": 0.372, "exh_z": 0.045, "model_exhaust": true}


const LOOK_MATS := {"body": ["Material_692"], "rim": ["Material_753"], "caliper": ["Material_773"], "light": ["Material_161"]}

const DEFAULT_COLORS := {"body": Color(0.03, 0.03, 0.04), "rim": Color(0.62, 0.62, 0.64), "caliper": Color(0.85, 0.10, 0.12), "light": Color(0.0, 0.63, 1.0), "neon": Color(0.20, 0.95, 1.0)}

# M4 Competition: coupe, 2 doors / 2 seats (no rear row)
const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0]]
