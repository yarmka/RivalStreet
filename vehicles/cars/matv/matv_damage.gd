extends RefCounted
## ضرر المدرعة M-ATV: كل ما يخص كسر هذي السيارة في هذا الملف (المحرك المشترك في vehicles/damage/).

const MAX_HP := 6000.0
const CRUSH_STIFFNESS := 3.5   # 1 = سيارة عادية، أكبر = تنطعج أقل
const BUMPERS_BREAK := true
const SOFT_BODY := false   # قفص التشوه + الحطام من جسم السيارة (CarSoftBody)
const BODY_PANELS: Array[String] = []   # ألواح منفصلة تبقى ضمن تصادم الجسم
const SWAY_CLAMP: Array[float] = []
const DEBRIS_GLB := ""
const TRIM := []

# ── القطع القابلة للكسر ──
# the M-ATV: only HP
const PARTS := {}
