extends RefCounted
## ضرر تويوتا سوبرا: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.0   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = [0.008, 0.020, -0.012, 0.030]   # أقصى ميلان/هبوط للبدي (مجرد ~0.12 م تحته)
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# Supra: doors, hood and trunk are real nodes of the glb (hood stays / pistons go with the lid)
const PARTS := {
	# قطع صغيرة مركبة على الصدامات (لازم تكون قبلها: تنقص أول)
	"Part_GrilleF": {"kind": "door", "mass": 1.5, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0"], "body": true, "min": Vector3(-0.34, 0.13, 0.935), "max": Vector3(0.34, 0.36, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Diffuser": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperR",
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0"], "body": true, "min": Vector3(-0.34, -9, -9), "max": Vector3(0.34, 0.18, 0.07)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Driver_Door": {"find": "Driver_Door", "kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"DoorRF": {"find": "DoorRF", "kind": "door", "hole": true, "mass": 38.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Hood": {"find": "Hood", "kind": "hood", "shape": true, "mass": 30.0,
		"extra": ["Hood_ArmLower_Paint", "Hood_ArmUpper_Paint", "Hood_PistonLowerL_Engine", "Hood_PistonLowerR_Engine"], "anchors": [
		{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	"Trunk": {"find": "Trunk", "kind": "hood", "flip": true, "mass": 24.0,
		"extra": ["Trunk_PistonLowerL_Interior", "Trunk_PistonLowerR_Interior", "Trunk_Shelf_Interior"], "anchors": [
		{"n": Vector3(0.5, 0.5, 0.0), "limit": 240.0}, {"n": Vector3(0.5, 0.5, 1.0), "limit": 440.0, "after": 0}]},
	# ── نفس أقسام الـ M4: تنقص من ميشات المجسم وقت التحميل ──
	"Part_BumperF": {"kind": "bar", "shape": true, "dir_z": 1.0, "mass": 22.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(-9, -9, 0.9), "max": Vector3(9, 0.4, 9)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300}]},
	"Part_BumperR": {"kind": "bar", "shape": true, "dir_z": -1.0, "mass": 20.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(-9, -9, -9), "max": Vector3(9, 0.46, 0.1)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330}]},
	"Part_FenderL": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(0.62, 0.2, 0.615), "max": Vector3(9, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(-9, 0.2, 0.615), "max": Vector3(-0.62, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(0.62, -9, 0.31), "max": Vector3(9, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Paint_Paint_0", "Coloured_Coloured_0", "Grille1_Grille1A_0", "Base_Base_0", "LicensePlate_*"], "body": true, "min": Vector3(-9, -9, 0.31), "max": Vector3(-0.62, 0.2, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_MirrorL": {"find": "Part_MirrorL", "kind": "single", "sign": -1.0, "mass": 2.0, "off_dv": 7.0, "anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 140.0}]},
	"Part_MirrorR": {"find": "Part_MirrorR", "kind": "single", "sign": 1.0, "mass": 2.0, "off_dv": 7.0, "anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 140.0}]},
}
