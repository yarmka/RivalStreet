extends RefCounted
## ضرر أودي RS6: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.0   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# Audi RS6 Avant: the glb has NO door / hood / mirror / tailgate nodes, everything is cut out of the meshes Paint / Coloured / Base / Window by pieces (by "comp").
# Boxes are in BODY units (nb = all meshes except the wheels: x -1.056..1.057, y 0.145..1.496, z -2.570..2.423 m, measured on audi_rs6.glb). The mirrors come FIRST: a carved
# Part_* is skipped by the later rules, so the mirror pieces inside the front door box stay with the mirror.
# Front doors only (x 0.55..1.08 m, z -0.285..0.92 m): the rear doors stay part of the body. The Paint piece of one side holds the front AND the rear door skin (one piece):
# tri_min z 0.458 (= -0.285 m, the B-pillar gap) takes only the front door. The hood = the big Paint piece in front of the windscreen (the engine EngineA stays and shows when it is gone).
# The tailgate = the Paint piece at the back + its Coloured trim + the rear window glass + the window seal (the whole lid goes up / off with its glass).
const PARTS := {
	# قطع صغيرة مركبة على الصدامات (لازم تكون قبلها: تنقص أول)
	"Part_GrilleF": {"kind": "door", "mass": 1.5, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-0.34, 0.13, 0.935), "max": Vector3(0.34, 0.36, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Splitter": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-0.34, -9, 0.92), "max": Vector3(0.34, 0.13, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Diffuser": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperR",
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-0.34, -9, -9), "max": Vector3(0.34, 0.18, 0.07)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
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
			{"src": "InteriorA", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Base", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(0.52, 0.0, 0.453), "max": Vector3(9, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 38.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9), "tri_min": Vector3(-9, -9, 0.458)},
			{"src": "Coloured", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "InteriorA", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Base", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(-9, 0.0, 0.453), "max": Vector3(-0.52, 0.95, 0.70), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	# REAR doors: the same pieces the front doors leave behind (cut after them: the Paint piece of a side holds both door skins, the front one is already gone,
	# so what is left of it IS the rear door; x >= 0.60 keeps the roof-rail trim strip, which is not part of the door, out). Box z 0.26..0.455 = -1.27..-0.30 m: the door glass / trim / handle pieces of that span; the rear quarter window (z < -1.27 m) stays.
	"Rear_Door_L": {"kind": "door", "hole": true, "mass": 34.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Coloured", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "InteriorA", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Window", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Carbon1M", "by": "comp", "min": Vector3(0.60, 0.0, 0.26), "max": Vector3(9, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Rear_Door_R": {"kind": "door", "hole": true, "mass": 34.0,
		"carve": [{"src": "Paint", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "Coloured", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
			{"src": "InteriorA", "by": "comp", "min": Vector3(-9, 0.0, 0.26), "max": Vector3(-0.60, 0.95, 0.455), "max_size": Vector3(0.8, 9, 9)},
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
	# ── نفس أقسام الـ M4: تنقص من ميشات المجسم وقت التحميل ──
	"Part_BumperF": {"kind": "bar", "shape": true, "dir_z": 1.0, "mass": 22.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-9, -9, 0.905), "max": Vector3(9, 0.4, 9)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300}]},
	"Part_BumperR": {"kind": "bar", "shape": true, "dir_z": -1.0, "mass": 20.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-9, -9, -9), "max": Vector3(9, 0.45, 0.11)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330}]},
	"Part_FenderL": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(0.62, 0.2, 0.705), "max": Vector3(9, 0.62, 0.905)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-9, 0.2, 0.705), "max": Vector3(-0.62, 0.62, 0.905)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(0.62, -9, 0.3), "max": Vector3(9, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Paint", "Coloured", "Base", "Carbon1", "Grille*"], "body": true, "min": Vector3(-9, -9, 0.3), "max": Vector3(-0.62, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
}
