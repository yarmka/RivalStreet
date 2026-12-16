extends RefCounted
## بيانات سيارة: m5 (سيدان رياضية، vehicles/sedan_m5/sedan_m5.glb — مجهزة لـ RivalStreet: أمتار، محور العجلات X، Rim_FL.. / Brake_FL..، كل القطع نودات مستقلة)

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# كل القياسات من الـ glb نفسه (أمتار قبل SIZE_MULT): العجلات (0.81, 0.352, 1.603) أمام و(0.786, 0.36, -1.373) خلف، الطول 4.999، الدركسون مركزه (0.395, 0.91, 0.395)
const PROFILE := {
	"model": "res://vehicles/sedan_m5/sedan_m5.glb", "wheelbase": 2.976 * SIZE_MULT, "length": 4.999 * SIZE_MULT,
	"half_track": 0.80 * SIZE_MULT, "yaw_fix": 0.0,
	"handle": Vector3(0.94, 0.86, -0.02) * SIZE_MULT, "hips": Vector3(0.37, 0.58, -0.13) * SIZE_MULT, "wheel": Vector3(0.395, 0.91, 0.395) * SIZE_MULT,
	"tyre_r": 0.352 * SIZE_MULT, "wheel_r": 0.352 * SIZE_MULT, "lamp_hy": 0.66, "lamp_ty": 0.85, "lamp_force_y": true, "awd": true, "engine_sound": true,
	"plate_rear": Vector3(0.0, 0.806, -2.385), "plate_scale": 0.74,
	"foot_y": 0.44 * SIZE_MULT,
	# 8-speed auto, twin-turbo V8, دفع رباعي (قيم تقريبية لسيدان 670 حصان، 1825 كجم، 305 كم/س)
	"mass": 1825.0, "stiff": 1.1, "arb": 1.15, "lsd": 0.30, "brake_bias": 0.60, "aero_front": 0.42, "roll_f": 0.64, "roll_r": 0.72, "launch": 19560.0, "power": 492800.0, "max_speed": 85.7, "top_kmh": 305.0, "gear_top": [12.8, 20.0, 30.5, 37.2, 48.9, 64.0, 78.0, 100.0], "torque": [0.62, 0.22, 0.78, 0.2], "drag": 0.46, "downforce": 0.7, "crr": 0.013, "awd_always": true, "awd_front": 0.35, "grip_f": 1.5, "grip_r": 1.4, "soft_grip": 0.55, "soft_roll": 5.0, "brake": 5600.0,
	"exh_x": 0.52 * SIZE_MULT, "exh_y": 0.33 * SIZE_MULT, "exh_z": 0.05, "exh_r": 0.055}

# كل القطع نودات حقيقية في الـ glb (بدون carve): أبواب 4، كبوت، شنطة (تنفتح من الأمام)، صدام أمامي/خلفي، مرايا
const DAMAGE := {
	"Driver_Door": {"kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Rear_Door_L": {"kind": "door", "hole": true, "mass": 34.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Rear_Door_R": {"kind": "door", "hole": true, "mass": 34.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Part_BumperF": {"kind": "bar", "shape": true, "dir_z": 1.0, "mass": 24.0, "anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300.0}]},
	"Part_BumperR": {"kind": "bar", "shape": true, "dir_z": -1.0, "mass": 20.0, "anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330.0}]},
	"Part_Hood": {"kind": "hood", "shape": true, "mass": 28.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	"Part_Trunk": {"kind": "hood", "flip": true, "mass": 22.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 1.0), "limit": 480.0, "after": 0}]},
	"Part_MirrorL": {"kind": "single", "sign": 1.0, "mass": 2.0, "anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorR": {"kind": "single", "sign": -1.0, "mass": 2.0, "anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
}

const LOOK_MATS := {"body": ["Paint"], "rim": ["Wheel1A"], "caliper": ["CaliperColor"], "light": ["Lights"]}

const DEFAULT_COLORS := {"body": Color(0.028, 0.089, 0.018), "rim": Color(1.0, 1.0, 1.0), "caliper": Color(0.62, 0.0, 0.0), "light": Color(1.0, 1.0, 1.0), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]

const DECAL_ZONES := {
	"hood": {"from_end": 0.15, "hv": 0.14},
	"roof": {"dz": -0.155, "hv": 0.20},
	"trunk": {"from_start": 0.05, "hv": 0.04},
}
