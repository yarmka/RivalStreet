extends RefCounted
## ضرر لاند كروزر: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.3   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# Toyota Land Cruiser LC300: the glb (prepared for RivalStreet) has REAL nodes for the 4 doors, hood, tailgate and both mirrors, so nothing is carved. The bumpers are welded into the body (like the Audi): no bumper part.
# The tailgate is hinged at its TOP edge (vertical lid): it is lifted off like the Audi's (kind "door"), not flipped like a boot lid.
const PARTS := {
	# قطع صغيرة مركبة على الصدامات (لازم تكون قبلها: تنقص أول)
	"Part_GrilleF": {"kind": "door", "mass": 1.5, "off_dv": 9.0, "parent": "Part_BumperF",
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-0.34, 0.13, 0.935), "max": Vector3(0.34, 0.36, 9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_Diffuser": {"kind": "door", "mass": 3, "off_dv": 9.0, "parent": "Part_BumperR",
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-0.34, -9, -9), "max": Vector3(0.34, 0.18, 0.07)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Driver_Door": {"find": "Driver_Door", "kind": "door", "hole": true, "mass": 40.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Passenger_Door": {"find": "Passenger_Door", "kind": "door", "hole": true, "mass": 40.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Rear_Door_L": {"find": "Rear_Door_L", "kind": "door", "hole": true, "mass": 36.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Rear_Door_R": {"find": "Rear_Door_R", "kind": "door", "hole": true, "mass": 36.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 560.0}]},
	"Part_Hood": {"find": "Part_Hood", "kind": "hood", "shape": true, "mass": 32.0, "anchors": [
		{"n": Vector3(0.5, 0.5, 1.0), "limit": 280.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 500.0, "after": 0}]},
	"Part_Tailgate": {"find": "Part_Tailgate", "kind": "door", "mass": 30.0, "anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 460.0}]},
	"Part_MirrorPX": {"find": "Part_MirrorPX", "kind": "single", "sign": -1.0, "mass": 2.5, "anchors": [{"n": Vector3(0.0, 0.3, 0.5), "limit": 150.0}]},
	"Part_MirrorNX": {"find": "Part_MirrorNX", "kind": "single", "sign": 1.0, "mass": 2.5, "anchors": [{"n": Vector3(1.0, 0.3, 0.5), "limit": 150.0}]},
	# ── نفس أقسام الـ M4: تنقص من ميشات المجسم وقت التحميل ──
	"Part_BumperF": {"kind": "bar", "shape": true, "dir_z": 1.0, "mass": 22.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-9, -9, 0.905), "max": Vector3(9, 0.4, 9)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300}]},
	"Part_BumperR": {"kind": "bar", "shape": true, "dir_z": -1.0, "mass": 20.0, "seg": [4.0, 8.0],
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-9, -9, -9), "max": Vector3(9, 0.42, 0.11)}],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330}]},
	"Part_FenderL": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(0.62, 0.24, 0.7), "max": Vector3(9, 0.62, 0.905)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-9, 0.24, 0.7), "max": Vector3(-0.62, 0.62, 0.905)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(0.62, -9, 0.33), "max": Vector3(9, 0.24, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["*_CarPaint_0", "*_Chrome_0", "*_BlackPlastic_Shiny_0", "*_BlackPlastic_Shiny2_0", "*_BlackPlastic_Rough_0", "*_MetalBlack_0"], "body": true, "min": Vector3(-9, -9, 0.33), "max": Vector3(-0.62, 0.24, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
}
