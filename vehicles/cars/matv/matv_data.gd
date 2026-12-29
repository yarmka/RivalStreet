extends RefCounted
## بيانات سيارة: matv

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# chase / hood cameras 1.2 m higher (cab roof ~3.5 m); foot_y = cab floor 0.53 + 0.09. NO exhaust (see _ready)
const PROFILE := {
	"model": "res://vehicles/matv_armored/matv_armored.glb", "wheelbase": 3.804 * SIZE_MULT, "length": 6.03 * SIZE_MULT,
	"half_track": 0.871 * SIZE_MULT, "yaw_fix": 0.0,   # M-ATV armoured truck glb (metres, front +Z, driver side +X, nodes tire_* / Rim_* with the origin on the axle: x +-0.871, y 0.604, z +-1.902 -> wheelbase 3.804, tyre radius 0.6; ground = y 0)
	"handle": Vector3(0.95, 1.58, -0.10) * SIZE_MULT, "hips": Vector3(0.50, 1.00, 0.20) * SIZE_MULT, "wheel": Vector3(0.50, 1.35, 0.75) * SIZE_MULT,   # ESTIMATED from the Body mesh (no handle / seat / steering wheel mesh): side wall x 1.30 at y 1.8 (belt line), cab floor ~0.53, windscreen base z ~1.5. CONFIRM with show_markers (red handle, green hips, blue wheel)
	"tyre_r": 0.60 * SIZE_MULT, "wheel_r": 0.60 * SIZE_MULT, "spin_r": 0.60 * SIZE_MULT, "lamp_hy": 1.30, "lamp_ty": 1.20, "awd": true,
	"lamp_x": 0.85, "lamp_hz": 2.95, "lamp_tx": 0.95, "lamp_tz": 2.76,   # the glb has no lamp meshes: head / tail lamps on the front fascia (z ~2.97) and the rear face (z ~-2.77), glb metres from the wheelbase centre (x SIZE_MULT)
	"engine_sound": true,
	"plate_rear": Vector3(0.0, 0.95, -2.785),   # the glb has no LicensePlate_* node: rear plate on the flat rear face (z ~-2.77, y 0.9-1.5). ESTIMATED, confirm in the garage
	"make_wheel": true, "sw_tilt": 25.0,   # the glb has NO steering wheel: _make_steering_wheel() builds one at "wheel"
	# gearbox + engine: 6-speed auto (Allison), 6.6 diesel. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 12500.0, "stiff": 0.7, "arb": 0.6, "lsd": 0.0, "brake_bias": 0.55, "aero_front": 0.5, "roll_f": 0.8, "roll_r": 0.85, "launch": 38000.0, "power": 560000.0, "max_speed": 41.0, "top_kmh": 145.0, "gear_top": [8.0, 14.8, 20.0, 28.5, 38.5, 45.0], "torque": [0.6, 0.22, 0.55, 0.5], "drag": 2.7, "downforce": 0.2, "crr": 0.022, "awd_always": true, "awd_front": 0.50, "grip_f": 1.1, "grip_r": 1.1, "soft_grip": 0.9, "soft_roll": 3.0, "brake": 18750.0, "reverse": 26000.0, "spring_len": 0.55, "com_y": 0.75 * SIZE_MULT,   # M-ATV MRAP: 12500 kg, 370 hp, 105 km/h (real values; max_speed = speed limiter in m/s (top_kmh x 1.012), top_kmh = real top speed)
	"cam_dh": 1.2, "foot_y": 0.62 * SIZE_MULT, "eye": Vector3(0.50, 1.60, 0.30)}


const LOOK_MATS := {"body": ["Paint"], "rim": ["Rim"]}

const DEFAULT_COLORS := {"body": Color(0.45, 0.47, 0.35), "rim": Color(0.35, 0.36, 0.34), "caliper": Color(0.35, 0.36, 0.34), "light": Color(1.0, 0.95, 0.85), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["gunner", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]
