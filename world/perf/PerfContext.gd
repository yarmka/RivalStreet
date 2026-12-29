extends RefCounted
## سياق اللعب (السيناريو والطقس والسرعة) + أقسام التقرير للاقتراحات 11-20. تكلفته مرة كل ثانية أو وقت الحفظ فقط.
const GS = preload("res://ui/GameSettings.gd")
const HISTORY := "user://perf_history.json"
const CSV := "user://perf_compare.csv"
const KEYS: Array[String] = ["avg_ms", "p99_ms", "under30_pct", "jank_pct", "hitches_min", "draws"]


static func scenario(tree: SceneTree, cam: Vector3) -> String:
	var tag: String = "مشي"
	if false:
		tag = "كهف"
	for h in tree.get_nodes_in_group("helicopters"):
		if bool(h.get("piloted")):
			tag = "هلي"
	var ds: Node = tree.get_first_node_in_group("drone_system")
	if ds != null and ds.call("view") != null and bool(ds.call("view").call("is_piloting")):
		tag = "درون"
	for c in tree.get_nodes_in_group("cars"):
		if c.has_method("_local_control"):
			var seat: Variant = c.get("_pass_phase")
			if bool(c.call("_local_control")) or (seat != null and int(seat) > 0):
				tag = "سيارة"
	for p in tree.get_nodes_in_group("police"):
		if p is Node3D and (p as Node3D).global_position.distance_to(cam) < 80.0:
			return tag + "+شرطة قريبة"
	return tag


static func weather(tree: SceneTree) -> String:
	var w: Node = tree.get_first_node_in_group("weather_controller")
	return str(w.get("condition")) if w != null else "?"


static func hour(tree: SceneTree) -> float:
	var d: Node = tree.get_first_node_in_group("day_night")
	return float(d.get("hours")) if d != null else -1.0


static func windows(samples: Array) -> PackedStringArray:
	var rows: Array = []
	for start in range(0, samples.size(), 10):
		var part: Array = samples.slice(start, start + 10)
		var sum: float = 0.0
		var worst: float = 0.0
		for s in part:
			sum += float(s["avg_ms"])
			worst = maxf(worst, float(s["max_ms"]))
		rows.append([sum / float(part.size()), worst, float(part[0]["t"]), str(part[0]["scenario"])])
	var o := PackedStringArray(["---- نوافذ 10 ثواني (الوقت | متوسط ms | أسوأ ms | السيناريو) ----"])
	for r in rows:
		o.append("t=%.0f | %.1f | %.0f | %s" % [r[2], r[0], r[1], r[3]])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	if not rows.is_empty():
		o.append("أسوأ نافذة: تبدأ عند t=%.0f (متوسط %.1f ms، %s)" % [rows[0][2], rows[0][0], rows[0][3]])
	return o


static func heatmap(samples: Array) -> PackedStringArray:
	var cells: Dictionary = {}
	for s in samples:
		var k := Vector2i(floori(float(s["cam_x"]) / 50.0), floori(float(s["cam_z"]) / 50.0))
		var c: Vector2 = cells.get(k, Vector2.ZERO)
		cells[k] = c + Vector2(float(s["avg_ms"]), 1.0)
	var keys: Array = cells.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return cells[a].x / cells[a].y > cells[b].x / cells[b].y)
	var o := PackedStringArray(["---- أسوأ أماكن الخريطة (مربعات 50م) ----"])
	for k in keys.slice(0, 10):
		o.append("x %d..%d, z %d..%d: %.1f ms (%d ثانية)" % [k.x * 50, k.x * 50 + 50, k.y * 50, k.y * 50 + 50, cells[k].x / cells[k].y, int(cells[k].y)])
	return o


static func correlations(samples: Array) -> PackedStringArray:
	var o := PackedStringArray(["---- الارتباط مع زمن الإطار (من -1 إلى 1) ----"])
	var n: float = float(samples.size())
	if n < 10.0:
		o.append("العيّنة قليلة")
		return o
	for key in ["npc", "traffic", "police"]:
		var mx: float = 0.0
		var my: float = 0.0
		for s in samples:
			mx += float(s[key]) / n
			my += float(s["avg_ms"]) / n
		var xy: float = 0.0
		var xx: float = 0.0
		var yy: float = 0.0
		for s in samples:
			var dx: float = float(s[key]) - mx
			var dy: float = float(s["avg_ms"]) - my
			xy += dx * dy
			xx += dx * dx
			yy += dy * dy
		o.append("%s: %s" % [key, "%.2f" % (xy / sqrt(xx * yy)) if xx > 0.0 and yy > 0.0 else "ثابت، ما ينحسب"])
	return o


## يقارن بالتسجيل السابق (A/B)، ينبّه لتغيّر الإعدادات، ويقيس الضجيج من تسجيلين مسار آلي بنفس الإعدادات.
static func compare(id: String, auto_path: bool, frames: PackedFloat32Array, samples: Array, hitches: int) -> PackedStringArray:
	var o := PackedStringArray(["---- المقارنة مع التسجيل السابق ----"])
	if frames.is_empty() or samples.is_empty():
		o.append("العيّنة قليلة")
		return o
	GS.ensure_loaded()
	var sorted: PackedFloat32Array = frames.duplicate()
	sorted.sort()
	var median: float = sorted[sorted.size() >> 1]
	var total: float = 0.0
	var slow: float = 0.0
	var jank: int = 0
	for ms in frames:
		total += ms
		if ms > 33.8:
			slow += ms
		if ms > maxf(median * 2.0, 25.0):
			jank += 1
	var draws: float = 0.0
	for s in samples:
		draws += float(s["draws"]) / float(samples.size())
	var settings: Dictionary = {}
	for k in GS.data:
		settings[str(k)] = str(GS.data[k])
	var cur: Dictionary = {"id": id, "path": auto_path, "settings": settings, "avg_ms": total / float(frames.size()),
		"p99_ms": sorted[int(float(sorted.size() - 1) * 0.99)], "under30_pct": 100.0 * slow / total,
		"jank_pct": 100.0 * float(jank) / float(frames.size()), "hitches_min": float(hitches) * 60000.0 / total, "draws": draws}
	var hist: Dictionary = {}
	if FileAccess.file_exists(HISTORY):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(HISTORY))
		if parsed is Dictionary:
			hist = parsed
	# حفظ نفس التسجيل مرتين ما يقارنه بنفسه
	if hist.has("last") and str(hist["last"]["id"]) != id:
		hist["prev"] = hist["last"]
	hist["last"] = cur
	if not hist.has("prev"):
		o.append("ما فيه تسجيل سابق. هذا صار المرجع")
	else:
		var prev: Dictionary = hist["prev"]
		var changed := PackedStringArray()
		for k in settings:
			if str(prev["settings"].get(k, "")) != settings[k]:
				changed.append("%s: %s → %s" % [k, prev["settings"].get(k, "-"), settings[k]])
		if not changed.is_empty():
			o.append("⚠ الإعدادات تغيّرت: " + "، ".join(changed))
		var noise_run: bool = auto_path and bool(prev["path"]) and changed.is_empty()
		if noise_run:
			var a0: float = float(prev["avg_ms"])
			hist["noise_pct"] = absf(float(cur["avg_ms"]) - a0) / maxf(a0, 0.001) * 100.0
			o.append("قياس الضجيج (مسارين بنفس الإعدادات): %.1f%% في متوسط الإطار" % hist["noise_pct"])
		var csv := "metric,A_previous,B_current,diff_pct\n"
		for k in KEYS:
			var a: float = float(prev[k])
			var b: float = float(cur[k])
			var pct: float = (b - a) / a * 100.0 if a != 0.0 else 0.0
			var note: String = ""
			if k == "avg_ms" and not noise_run and hist.has("noise_pct") and absf(pct) <= float(hist["noise_pct"]):
				note = " (ضمن الضجيج)"
			o.append("%s: %.2f → %.2f (%+.1f%%)%s" % [k, a, b, pct, note])
			csv += "%s,%.3f,%.3f,%.1f\n" % [k, a, b, pct]
		var cf := FileAccess.open(CSV, FileAccess.WRITE)
		if cf != null:
			cf.store_string(csv)
		o.append("CSV:\n" + csv)
	var f := FileAccess.open(HISTORY, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(hist))
	return o
