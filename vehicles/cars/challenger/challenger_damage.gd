extends RefCounted
## ضرر دودج تشالنجر: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.0   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# Challenger: door + spoiler exist in the glb; mirrors (one mesh for both sides) and the front / rear fascia are cut out
const PARTS := {
	# قطع صغيرة مركبة على الصدامات (لازم تكون قبلها: تنقص أول)
	"Part_GrilleF": {"kind": "door", "mass": 1.5, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["Grille", "Black_metal", "Metal_front", "Carbon_lower", "Rear_black", "Exhaust_tips"], "body": true, "min": Vector3(-0.34, 0.13, 0.935), "max": Vector3(0.34, 0.36, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Splitter": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["Grille", "Black_metal", "Metal_front", "Carbon_lower", "Rear_black", "Exhaust_tips"], "body": true, "min": Vector3(-0.34, -9, 0.92), "max": Vector3(0.34, 0.13, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Diffuser": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperR",
		"carve": [{"src": ["Grille", "Black_metal", "Metal_front", "Carbon_lower", "Rear_black", "Exhaust_tips"], "body": true, "min": Vector3(-0.34, -9, -9), "max": Vector3(0.34, 0.18, 0.07)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Exhaust": {"kind": "door", "mass": 6.0, "off_dv": 9.0, "parent": "Part_BumperR",
		"carve": [{"src": "Exhaust_tips", "by": "all"}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Driver_Door": {"find": "Driver_Door", "kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "hole": true, "mass": 38.0,
		"carve": [{"src": "Body_paint", "by": "mirror", "mirror_of": "Driver_Door", "max_z": 0.62}, {"src": "Chrome_trim", "by": "mirror", "mirror_of": "Driver_Door"},
			{"src": "Window_glass", "by": "mirror", "mirror_of": "Driver_Door"}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Spoiler": {"find": "Spoiler", "kind": "door", "mass": 8.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_MirrorPX": {"kind": "single", "sign": -1.0, "mass": 2.0,
		"carve": [{"src": "Mirrors_shell", "by": "tri", "min": Vector3(0.0, -9, -9)}, {"src": "Mirrors_glass", "by": "tri", "min": Vector3(0.0, -9, -9)}],
		"anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorNX": {"kind": "single", "sign": 1.0, "mass": 2.0,
		"carve": [{"src": "Mirrors_shell", "by": "tri"}, {"src": "Mirrors_glass", "by": "tri"}],
		"anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_BumperF": {"kind": "bar", "dir_z": 1.0, "mass": 20.0, "seg": [4.0, 8.0],
		"carve": [{"src": "Grille", "by": "all"}, {"src": "Metal_front", "by": "all"}, {"src": "Black_metal", "by": "tri", "min": Vector3(-9, -9, 0.9)},
			{"src": "Carbon_lower", "by": "tri", "min": Vector3(-9, -9, 0.88)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300.0}]},
	"Part_BumperR": {"kind": "bar", "dir_z": -1.0, "mass": 18.0, "seg": [4.0, 8.0],
		"carve": [{"src": "Rear_black", "by": "all"}, {"src": "Carbon_lower", "by": "tri", "max": Vector3(9, 9, 0.1)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330.0}]},
	# the hood: the carbon panel in front of the windshield + the painted strips beside it (found from the mesh layout of the glb)
	"Part_Hood": {"kind": "hood", "shape": true, "mass": 28.0,
		"carve": [{"src": "Carbon_upper", "by": "tri", "min": Vector3(-9, -9, 0.743)},
			{"src": "Body_paint", "by": "tri", "min": Vector3(-0.875, 0.46, 0.739), "max": Vector3(0.875, 9, 0.943)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	# ── نفس أقسام الـ M4: تنقص من ميشات المجسم وقت التحميل ──
	"Part_FenderL": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Body_paint", "Carbon_lower"], "body": true, "min": Vector3(0.62, 0.2, 0.655), "max": Vector3(9, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Body_paint", "Carbon_lower"], "body": true, "min": Vector3(-9, 0.2, 0.655), "max": Vector3(-0.62, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Body_paint", "Carbon_lower"], "body": true, "min": Vector3(0.62, -9, 0.3), "max": Vector3(9, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Body_paint", "Carbon_lower"], "body": true, "min": Vector3(-9, -9, 0.3), "max": Vector3(-0.62, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_Trunk": {"kind": "hood", "flip": true, "mass": 20.0, "open_dv": 12.0, "off_dv": 19.0, "extra": ["Spoiler"],
		"carve": [{"src": ["Body_paint", "Carbon_lower"], "body": true, "min": Vector3(-0.75, 0.56, -9), "max": Vector3(0.75, 9, 0.16)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 1.0), "limit": 480.0, "after": 0}]},
}
