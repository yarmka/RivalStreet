extends RefCounted
## بيانات سيارة: audi

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ

# SECTION 7: tailpipes measured from the glb rear diffuser (Grille1A / Base, x +-0.284..0.752 -> centre 0.52, y 0.30-0.44 -> 0.36, mouth z -2.535 = 0.035 in front of the rear end -2.57). 2 tips, no exh_x2; the glb has no exhaust node, so glowing tip stubs are added (add_tip_tubes)
const PROFILE := {
	"model": "res://vehicles/audi_rs6/audi_rs6.glb", "wheelbase": 2.928 * SIZE_MULT, "length": 4.993 * SIZE_MULT,
	"half_track": 0.818 * SIZE_MULT, "yaw_fix": 0.0,   # the Audi RS6 Avant glb (prepared for RivalStreet: metres, wheel pivots at the hubs, axles along X, nodes Rim_FL.. / Brake_FL.. like the Supra) -> front +Z, left +X
	"handle": Vector3(0.95, 0.85, -0.09) * SIZE_MULT, "hips": Vector3(0.37, 0.60, -0.13) * SIZE_MULT, "wheel": Vector3(0.38, 0.90, 0.40) * SIZE_MULT,   # SECTION 7, measured from audi_rs6.glb (glb metres x SIZE_MULT): handle = the flush door-handle recess of the driver door (Paint verts x 0.945, y 0.80-0.87, z -0.25..0.05, front door rear edge at z -0.285); wheel = centre of the steering-wheel ring (plane fit: tilted 22 deg, centre 0.38 / 0.90 / 0.40); hips = seat cushion top (y 0.55 at z -0.1) + pelvis, 0.53 m behind the wheel like the other cars. The glb has no seat mesh to measure: confirm with show_markers (red handle, green hips, blue wheel)
	"tyre_r": 0.366 * SIZE_MULT, "wheel_r": 0.366 * SIZE_MULT, "lamp_hy": 0.69, "lamp_ty": 0.87, "lamp_force_y": true, "awd": true,   # RS6: quattro all-wheel drive; tyre + rim are ONE mesh per wheel (like the Supra). lamp_force_y: the ONE "Light" mesh also holds low reflectors / fog lamps (y 0.29), so its bbox centre is too low: lamp heights come from lamp_hy / lamp_ty (measured: head lamps y 0.61-0.76, tail lamps y 0.78-0.95)
	"engine_sound": true,   # default engine sound (the BMW set, 7-speed box): there is no eng_audi_* recording, a prefix would only fall back to it
	"plate_rear": Vector3(0.0, 0.806, -2.455), "plate_scale": 0.74,   # SECTION 8: the glb has NO LicensePlate_* node, so the plate text (synced to the other players with the look) had nowhere to show: _add_missing_plates() makes a rear one on the plate mesh ManufacturerPlateA (x +-0.152, y 0.732-0.88, outer face z -2.455, glb metres)
	"foot_y": 0.44 * SIZE_MULT,   # ankle height on the carpet: the interior mesh floor is at y ~0.36 (glb m), + 0.08 like the Nissan. No "eye": the preset first-person point (0.41, 1.17, -0.22) is within 0.05 m of the driver eye derived from this hips value
	# gearbox + engine: 8-speed auto (tiptronic), 4.0 V8 twin-turbo. gear_top = speed (m/s) at the rev limit in each gear, torque = [idle, rises-until, flat-until, drop-at-redline] (share of peak torque / of the rev range)
	"mass": 2100.0, "stiff": 1.0, "arb": 1.0, "lsd": 0.2, "brake_bias": 0.6, "aero_front": 0.43, "roll_f": 0.66, "roll_r": 0.74, "launch": 20200.0, "power": 434700.0, "max_speed": 70.3, "top_kmh": 250.0, "gear_top": [13.4, 21.0, 31.4, 39.1, 51.3, 67.2, 82.0, 105.0], "torque": [0.6, 0.2, 0.8, 0.18], "drag": 0.43, "downforce": 0.8, "crr": 0.013, "awd_always": true, "awd_front": 0.40, "grip_f": 1.5, "grip_r": 1.4, "soft_grip": 0.6, "soft_roll": 5.0, "brake": 6000.0, "com_y": 0.34 * SIZE_MULT,   # RS6 Avant C8: 591 hp, ~2100 kg, 0-100 ~3.6 s, 250 km/h (limiter) - real values; max_speed = speed limiter in m/s (top_kmh x 1.012), top_kmh = real top speed (springs / dampers scale with the mass by themselves)
	"exh_x": 0.52 * SIZE_MULT, "exh_y": 0.36 * SIZE_MULT, "exh_z": 0.035 * SIZE_MULT, "exh_r": 0.05}

# Audi RS6 Avant: the glb has NO door / hood / mirror / tailgate nodes, everything is cut out of the meshes Paint / Coloured / Base / Window by pieces (by "comp").
# Boxes are in BODY units (nb = all meshes except the wheels: x -1.056..1.057, y 0.145..1.496, z -2.570..2.423 m, measured on audi_rs6.glb). The mirrors come FIRST: a carved
# Part_* is skipped by the later rules, so the mirror pieces inside the front door box stay with the mirror.
# Front doors only (x 0.55..1.08 m, z -0.285..0.92 m): the rear doors stay part of the body. The Paint piece of one side holds the front AND the rear door skin (one piece):
# tri_min z 0.458 (= -0.285 m, the B-pillar gap) takes only the front door. The hood = the big Paint piece in front of the windscreen (the engine EngineA stays and shows when it is gone).
# The tailgate = the Paint piece at the back + its Coloured trim + the rear window glass + the window seal (the whole lid goes up / off with its glass).
const DAMAGE := {
	"Part_MirrorPX": {"kind": "single", "sign": -1.0, "mass": 2.0,
		"carve": [{"src": "Coloured", "by": "comp", "min": Vector3(0.757, 0.522, 0.595), "max": Vector3(9, 0.744, 0.665)},
			{"src": "Paint", "by": "comp", "min": Vector3(0.757, 0.522, 0.595), "max": Vector3(9, 0.744, 0.665)},
			{"src": "Window", "by": "comp", "min": Vector3(0.757, 0.522, 0.595), "max": Vector3(9, 0.744, 0.665)}],
		"anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorNX": {"kind": "single", "sign": 1.0, "mass": 2.0,
		"carve": [{"src": "Coloured", "by": "comp", "min": Vector3(-9, 0.522, 0.595), "max": Vector3(-0.757, 0.744, 0.665)},
			{"src": "Paint", "by": "comp", "min": Vector3(-9, 0.522, 0.595), "max": Vector3(-0.757, 0.744, 0.665)},
			{"src": "Window", "by": "comp", "min": Vector3(-9, 0.522, 0.595), "max": Vector3(-0.757, 0.744, 0.665)}],
		"anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
	"Driver_Door": {"kind": "door", "hole": true, "mass": 38.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9), "tri_min": Vector3(-9, -9, 0.458)},
			{"src": "Coloured", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Base", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 38.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9), "tri_min": Vector3(-9, -9, 0.458)},
			{"src": "Coloured", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Base", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	# REAR doors: the same pieces the front doors leave behind (cut after them: the Paint piece of a side holds both door skins, the front one is already gone,
	# so what is left of it IS the rear door; x >= 0.60 keeps the roof-rail trim strip, which is not part of the door, out). Box z 0.26..0.455 = -1.27..-0.30 m: the door glass / trim / handle pieces of that span; the rear quarter window (z < -1.27 m) stays.
	"Rear_Door_L": {"kind": "door", "hole": true, "mass": 34.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Coloured", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Rear_Door_R": {"kind": "door", "hole": true, "mass": 34.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Coloured", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Part_Hood": {"kind": "hood", "shape": true, "mass": 30.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-0.82, 0.47, 0.745), "max": Vector3(0.82, 9, 9), "max_size": Vector3(1.6, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	"Part_Tailgate": {"kind": "door", "mass": 26.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-0.85, 0.596, 0.0), "max": Vector3(0.85, 9, 0.194), "max_size": Vector3(1.4, 9, 9)},
			{"src": "Coloured", "by": "comp", "min": Vector3(-0.85, 0.596, 0.0), "max": Vector3(0.85, 9, 0.194), "max_size": Vector3(1.4, 9, 9)},
			{"src": "Base", "by": "comp", "min": Vector3(-0.85, 0.596, 0.0), "max": Vector3(0.85, 9, 0.194), "max_size": Vector3(1.4, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(-0.85, 0.596, 0.0), "max": Vector3(0.85, 9, 0.194), "max_size": Vector3(1.4, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 420.0}]},
}

## الأودي RS6: "Paint" = دهان الهيكل. "Coloured" (اسمها بالـglb: AAudi_RS6AvantRewardRecycled_2020Coloured_Material1) = خامة textured من atlas ألوان، معظمها تفاصيل سوداء/رمادية (سقف وصدامات وأطراف).
## نصبغها بالضرب (albedo_color × texture): التفاصيل الداكنة تبقى داكنة وما تتحول للون الهيكل. "Wheel1A" = إطار + رقعة بمش واحد لكل عجلة (مثل السوبرا): الصبغ يلوّن الجنط ويبقى المطاط أسود.
const LOOK_MATS := {"body": ["Paint", "Coloured", "AAudi_RS6AvantRewardRecycled_2020Coloured_Material1"], "rim": ["Wheel1A"], "caliper": ["CaliperColor"], "light": ["Lights"]}

const DEFAULT_COLORS := {"body": Color(0.38, 0.38, 0.40), "rim": Color(0.88, 0.88, 0.88), "caliper": Color(0.62, 0.0, 0.0), "light": Color(1.0, 1.0, 1.0), "neon": Color(0.20, 0.95, 1.0)}

const SEATS := [["driver", 1, 0.0], ["front", -1, 0.0], ["rear", 1, REAR_DZ], ["rear", -1, REAR_DZ]]

const DECAL_ZONES := {
	"hood": {"from_end": 0.15, "hv": 0.14},
	"roof": {"dz": -0.155, "hv": 0.20},
	"trunk": {"from_start": 0.05, "hv": 0.04},
}
