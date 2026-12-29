extends RefCounted
## ضرر نيسان 4x4: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.15   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
const PARTS := {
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
	# ── نفس أقسام الـ M4: تنقص من ميشات المجسم وقت التحميل ──
	"Part_FenderL": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Body_Paint", "Body_Trim"], "body": true, "min": Vector3(0.62, 0.24, 0.755), "max": Vector3(9, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "off_dv": 14.0,
		"carve": [{"src": ["Body_Paint", "Body_Trim"], "body": true, "min": Vector3(-9, 0.24, 0.755), "max": Vector3(-0.62, 0.62, 0.9)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Body_Paint", "Body_Trim"], "body": true, "min": Vector3(0.62, -9, 0.34), "max": Vector3(9, 0.24, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "seg": [5.0, 9.0],
		"carve": [{"src": ["Body_Paint", "Body_Trim"], "body": true, "min": Vector3(-9, -9, 0.34), "max": Vector3(-0.62, 0.24, 0.72)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_Tailgate": {"kind": "door", "mass": 24.0,
		"carve": [{"src": ["Body_Paint", "Body_Trim"], "body": true, "min": Vector3(-0.74, 0.36, -9), "max": Vector3(0.74, 0.72, 0.035)}],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 420.0}]},
}
