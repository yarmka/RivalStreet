extends RefCounted
## بيانات سيارة: landcruiser

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# SECTION 7: the glb has NO LicensePlate_* node: rear plate on the lower bumper centre (outer face z -2.667, y 0.43-0.62, glb metres; the glb is centred on the wheel midpoint, ground y 0)
const PROFILE := {
	"model": "res://vehicles/land_cruiser/land_cruiser.glb", "wheelbase": 2.867 * SIZE_MULT, "length": 5.072 * SIZE_MULT,
	"half_track": 0.82 * SIZE_MULT, "yaw_fix": 0.0,   # SECTION 2: the Toyota Land Cruiser LC300 VXR glb (prepared for RivalStreet: metres, nodes Rim_FL/FR/RL/RR with the origin on the hub, axles along X, front +Z, left +X). Rims x +-0.82, y 0.407, z 1.612 / -1.255 -> wheelbase 2.867 glb m. Every point below = glb metres (the glb is centred on the wheel midpoint, ground at y 0) x SIZE_MULT
	"handle": Vector3(0.98, 1.15, -0.10) * SIZE_MULT, "hips": Vector3(0.43, 0.91, -0.16) * SIZE_MULT, "wheel": Vector3(0.43, 1.25, 0.33) * SIZE_MULT,   # handle = the chrome handle of Driver_Door (x 0.97-0.98, y 1.13-1.15, z -0.03..0.18 in glb coords); wheel = centre of the "Steering Wheel" node (0.43 / 1.24 / 0.51); hips = driver seat cushion top (y 0.85, z -0.05..0.43) + pelvis, 0.49 m behind the wheel. CONFIRM with show_markers (red handle, green hips, blue wheel)
	"tyre_r": 0.4175 * SIZE_MULT, "wheel_r": 0.4175 * SIZE_MULT, "lamp_hy": 1.06, "lamp_ty": 1.17, "lamp_force_y": true, "awd": true, "hub_mats": ["Chrome", "MetalBlack"],   # 4x4: all-wheel drive; tyre + rim are ONE mesh per wheel (Rim_*, radius 0.4175). lamp_force_y: the head / tail lamp nodes also hold low fog lamps / reflectors, so their bbox centre is too low: head lamps y 1.05-1.09, tail lamps y 1.07-1.27 (measured)
	"engine_sound": true,   # default engine sound (no eng_landcruiser_* recording)
	# gearbox + engine: 10-speed auto, 3.5 V6 twin-turbo. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 2450.0, "stiff": 0.75, "arb": 0.65, "lsd": 0.1, "brake_bias": 0.63, "aero_front": 0.46, "roll_f": 0.74, "roll_r": 0.82, "launch": 11200.0, "power": 300800.0, "max_speed": 59.0, "top_kmh": 210.0, "gear_top": [12.2, 18.3, 24.7, 30.8, 38.1, 45.3, 58.0, 68.2, 84.0, 95.0], "torque": [0.58, 0.2, 0.75, 0.25], "drag": 0.65, "downforce": 0.3, "crr": 0.016, "awd_always": true, "awd_front": 0.40, "grip_f": 1.25, "grip_r": 1.2, "soft_grip": 0.85, "soft_roll": 3.5, "brake": 5900.0, "spring_len": 0.38, "com_y": 0.52 * SIZE_MULT,   # LC300 3.5 V6 twin turbo: 409 hp, ~2450 kg, 0-100 ~7.0 s, 210 km/h (limiter); max_speed = speed limiter in m/s (top_kmh x 1.012), top_kmh = real top speed (springs / dampers scale with the mass by themselves)
	"cam_dh": 0.30, "foot_y": 0.55 * SIZE_MULT, "eye": Vector3(0.43, 1.55, -0.07),   # camera 0.30 m higher (tall body); foot_y = cab floor (fabric top y 0.46) + 0.08 + ground offset; first-person eye = hips + 0.64 m like the Nissan
	"exh_x": 0.45 * SIZE_MULT, "exh_y": 0.38 * SIZE_MULT, "exh_z": 0.04 * SIZE_MULT, "exh_r": 0.05,   # SECTION 7: the glb has no tailpipes: two stub pipes under the rear bumper (rear end z -2.667 glb m, bumper piece MetalBlack y 0.43-0.62)
	"plate_rear": Vector3(0.0, 0.567, -2.675), "plate_scale": 0.8}

# Toyota Land Cruiser LC300: the glb (prepared for RivalStreet) has REAL nodes for the 4 doors, hood, tailgate and both mirrors, so nothing is carved. The bumpers are welded into the body (like the Audi): no bumper part.
# The tailgate is hinged at its TOP edge (vertical lid): it is lifted off like the Audi's (kind "door"), not flipped like a boot lid.
const DAMAGE := {
	"Driver_Door": {"find": "Driver_Door", "kind": "door", "hole": true, "mass": 40.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Passenger_Door": {"find": "Passenger_Door", "kind": "door", "hole": true, "mass": 40.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Rear_Door_L": {"find": "Rear_Door_L", "kind": "door", "hole": true, "mass": 36.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Rear_Door_R": {"find": "Rear_Door_R", "kind": "door", "hole": true, "mass": 36.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Part_Hood": {"find": "Part_Hood", "kind": "hood", "shape": true, "mass": 32.0, "anchors": [
		{"n": Vector3(0.5, 0.5, 1.0), "limit": 280.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 500.0, "after": 0}]},
	"Part_Tailgate": {"find": "Part_Tailgate", "kind": "door", "mass": 30.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 460.0}]},
	"Part_MirrorPX": {"find": "Part_MirrorPX", "kind": "single", "sign": -1.0, "mass": 2.5, "anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 150.0}]},
	"Part_MirrorNX": {"find": "Part_MirrorNX", "kind": "single", "sign": 1.0, "mass": 2.5, "anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 150.0}]},
}

## النيسان: "Paint" = دهان الهيكل + دهان الباب، "Rim" = الجنوط الأربعة، "Lights" = عدسة الضوء الأمامي فقط (الخلفي خامته TailLens). ما فيه كاليبر.
## لاند كروزر LC300: "CarPaint" = دهان الهيكل والأبواب والكبوت، "Wheel" = إطار + جنط بمش واحد لكل عجلة (الصبغ بالضرب: المطاط يبقى أسود)، "Front_Light" = عدسة الضوء الأمامي. ما فيه كاليبر.
const LOOK_MATS := {"body": ["CarPaint"], "rim": ["Wheel"], "light": ["Front_Light"]}

const DEFAULT_COLORS := {"body": Color(0.83, 0.90, 0.90), "rim": Color(0.80, 0.80, 0.82), "caliper": Color(0.60, 0.60, 0.62), "light": Color(1.0, 0.95, 0.85), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]
