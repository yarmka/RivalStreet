extends RefCounted
## ضرر BMW M5: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.0   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = []   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# نودات حقيقية في الـ glb: أبواب 4، كبوت، شنطة (تنفتح من الأمام)، صدام أمامي/خلفي، مرايا
const PARTS := {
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
	# ── قطع مفصولة داخل sedan_m5.glb بمفصلتين (M5Hinge.gd) ──
	"Part_FenderFL": {"kind": "flap", "axis": "z", "mass": 6.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 230.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 320.0}]},
	"Part_FenderFR": {"kind": "flap", "axis": "z", "mass": 6.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 230.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 320.0}]},
	"Part_FenderRL": {"kind": "flap", "axis": "z", "mass": 9.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 480.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 380.0}]},
	"Part_FenderRR": {"kind": "flap", "axis": "z", "mass": 9.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 480.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 380.0}]},
	"Part_SkirtL": {"kind": "flap", "axis": "z", "mass": 4.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 190.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 210.0}]},
	"Part_SkirtR": {"kind": "flap", "axis": "z", "mass": 4.0, "anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 190.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 210.0}]},
	"Part_Splitter": {"kind": "flap", "axis": "x", "mass": 3.0, "anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 140.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 140.0}]},
	"Part_Diffuser": {"kind": "flap", "axis": "x", "mass": 3.0, "anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 160.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 160.0}]},
	"Part_GrilleF": {"kind": "flap", "axis": "top", "mass": 1.5, "anchors": [{"n": Vector3(0.5, 1.0, 0.5), "limit": 200.0}]},
}
