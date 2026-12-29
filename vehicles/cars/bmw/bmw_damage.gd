extends RefCounted
## ضرر BMW M4: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 600.0
const CRUSH_STIFFNESS := 1.0   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := true   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = ["Part_FenderL", "Part_FenderR", "Part_QuarterL", "Part_QuarterR", "Part_Roof", "Part_Trunk", "Part_SkirtL", "Part_SkirtR"]   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := "res://vehicles/bmw_m4/bmw_m4_debris.glb"
# [node name, speed lost in the hit (m/s) that knocks it off]
const TRIM := [
	["LicensePlate_Front", 5.0], ["LicensePlate_Rear", 6.0],
	["grilles_BumperF*", 7.0], ["fgrllpiece_BumperF_C_4", 7.5],
	["Frontlogo", 9.0], ["rear_logo", 9.0], ["diffuser details", 8.5], ["rooffin", 13.0],
]

# ── القطع القابلة للكسر ──
# BMW M4: every body panel is its own node in the glb (Part_* made by the offline split), nothing is carved at load time.
# open_dv / off_dv = speed lost in the hit (m/s, x3.6 = km/h) AT THIS PART that opens its latch / tears it off (CarDamage._stage_parts).
const PARTS := {
	"Driver_Door": {"kind": "door", "mass": 38.0, "find": "Driver_Door", "hole": true, "open_dv": 10.0, "off_dv": 17.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"Passenger_Door": {"kind": "door", "mass": 38.0, "find": "Passenger_Door", "hole": true, "open_dv": 10.0, "off_dv": 17.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 520.0}]},
	"spoiler": {"kind": "door", "mass": 6.0, "find": "spoiler", "off_dv": 10.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 200.0}]},
	"Part_MirrorL": {"kind": "door", "mass": 1.5, "find": "Part_MirrorL", "off_dv": 7.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 90.0}]},
	"Part_MirrorR": {"kind": "door", "mass": 1.5, "find": "Part_MirrorR", "off_dv": 7.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 90.0}]},
	"Part_BumperF": {"kind": "bar", "mass": 24.0, "find": "Part_BumperF", "shape": true, "dir_z": 1.0, "seg": [4.0, 8.0],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 300.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 300.0}]},
	"Part_BumperR": {"kind": "bar", "mass": 20.0, "find": "Part_BumperR", "shape": true, "dir_z": -1.0, "seg": [4.0, 8.0],
		"anchors": [{"n": Vector3(1.0, 0.5, 0.5), "limit": 330.0}, {"n": Vector3(0.0, 0.5, 0.5), "limit": 330.0}]},
	"Part_Hood": {"kind": "hood", "mass": 28.0, "find": "Part_Hood", "shape": true, "open_dv": 13.0, "off_dv": 21.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 1.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 0.0), "limit": 480.0, "after": 0}]},
	"Part_Trunk": {"kind": "hood", "mass": 20.0, "find": "Part_Trunk", "flip": true, "open_dv": 12.0, "off_dv": 19.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.0), "limit": 260.0}, {"n": Vector3(0.5, 0.5, 1.0), "limit": 480.0, "after": 0}]},
	"Part_FenderL": {"kind": "door", "mass": 8.0, "find": "Part_FenderL", "off_dv": 14.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtL": {"kind": "door", "mass": 5.0, "find": "Part_SkirtL", "seg": [5.0, 9.0],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
	"Part_FenderR": {"kind": "door", "mass": 8.0, "find": "Part_FenderR", "off_dv": 14.0,
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 600.0}]},
	"Part_SkirtR": {"kind": "door", "mass": 5.0, "find": "Part_SkirtR", "seg": [5.0, 9.0],
		"anchors": [{"n": Vector3(0.5, 0.5, 0.5), "limit": 500.0}]},
}
# "seg": [crack_dv, off_dv] - the part is made of pieces (Seg_* nodes cut along jagged lines in the glb); each breaks on its own.
# Part_QuarterL / R and Part_Roof are separate nodes too but they are the welded safety cell: they dent, they never fall off.
