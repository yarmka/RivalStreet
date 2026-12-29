extends RefCounted
## القسم 4: خبز مسارات المرور (السيارات) ومسارات المشاة على الجهاز. بديل bake_lanes.py وgraph.py وبيانات NpcPathData المخبوزة.
## ما فيه أداة ولا ملف مولَّد: الرسم يتولّد من خطة المدينة نفسها (CityNet: NewCity.HZ / VX / river_x) أول ما تنقرأ TrafficLanes.NODES / EDGES
## وNpcPathData.ROUTES، يعني المسارات دايماً على نفس الأسفلت والرصيف اللي يرسمهم الشيدر. هذا الملف يشغّلها على شاشة التحميل (BakeManager)
## ويجهّز كل الكاش (جيران العقد، المسارات المنعّمة، حدود المسارات) عشان ما يتحسب شي أثناء اللعب، ويتحقق منها ويكتب النتيجة في BakeStatus:
##   lanes: كل شارع له مسارين صالحين (محدودين، غير معكوسين، أطول من MIN_LANE_M) + كل العقد متصلة ببعض (ولا عقدة معزولة).
##   walks: كل مسار مشاة فيه نقاط كافية وإحداثيات صالحة وطول موجب، ويكون فيه مسار واحد صالح على الأقل.
## ما يُحفظ على القرص: كل الحساب ~86 عقدة و120 شارع و40 مسار (أجزاء من الميلي ثانية)، فأي ملف محفوظ يكلّف قراءة أكثر من الحساب نفسه
## وممكن يتعفّن لو تغيّرت ثوابت الشوارع. لو فشل فحص: الحالة تصير "fail" في شريط المطور مع السبب، واللعبة تكمل على نفس البيانات (ما ينكسر شي).

const BakeStatus = preload("res://boot/BakeStatus.gd")
const _NewCity = preload("res://world/city2/NewCity.gd")

const SLICE_USEC := 8000     # أقصى زمن بالإطار الواحد (شاشة التحميل تبقى تتحرك)
const MIN_LANE_M: float = 0.5
const MAX_NOTED := 3         # كم مشكلة تنكتب في الملاحظة (الباقي في اللوق)

static var lanes_ready: bool = false
static var walks_ready: bool = false


## progress: Callable(p: float) من 0 إلى 1 لهذا القسم كله.
static func run(tree: SceneTree, progress: Callable = Callable()) -> void:
	if not _NewCity.active:
		BakeStatus.put("lanes", "skip", "للمدينة فقط")
		BakeStatus.put("walks", "skip", "للمدينة فقط")
		return
	await _lanes(tree, progress, 0.0, 0.5)
	await _walks(tree, progress, 0.5, 1.0)
	_report(progress, 1.0)


static func _report(progress: Callable, p: float) -> void:
	if progress.is_valid():
		progress.call(clampf(p, 0.0, 1.0))


static func _finish(id: String, problems: PackedStringArray, ok_note: String) -> bool:
	if problems.is_empty():
		BakeStatus.put(id, "done", ok_note)
		return true
	for k in mini(problems.size(), 8):
		push_warning("[PathBake] %s: %s" % [id, problems[k]])
	var shown: PackedStringArray = problems.slice(0, MAX_NOTED)
	BakeStatus.put(id, "fail", "%d مشكلة: %s" % [problems.size(), " | ".join(shown)])
	return false


# ---------------------------------------------------------------- cars
static func _lanes(tree: SceneTree, progress: Callable, lo: float, hi: float) -> void:
	if lanes_ready:
		BakeStatus.put("lanes", "done", "جاهز في الذاكرة")
		return
	BakeStatus.put("lanes", "run")
	var t0: int = Time.get_ticks_usec()
	var slice0: int = t0
	var problems := PackedStringArray()
	var n: int = TrafficLanes.node_count()
	var m: int = TrafficLanes.edge_count()
	if n <= 0 or m <= 0:
		problems.append("الرسم فاضي (عقد %d، شوارع %d)" % [n, m])
		lanes_ready = _finish("lanes", problems, "")
		return
	# العقد: إحداثيات صالحة + لها جار واحد على الأقل (نفس الاستدعاء يبني جدول الجيران لمرة وحدة)
	for i in n:
		var p: Vector2 = TrafficLanes.node_pos(i)
		if not (is_finite(p.x) and is_finite(p.y)):
			problems.append("عقدة %d إحداثياتها غير صالحة" % i)
		elif (TrafficLanes.neighbours(i) as Array).is_empty():
			problems.append("عقدة %d معزولة" % i)
	# الشوارع: لكل اتجاه مسار نهايته بعد بدايته باتجاه الشارع (مو معكوس ولا صفر)
	for k in m:
		var e: Vector2i = TrafficLanes.edge_ends(k)
		if e.x < 0 or e.y < 0 or e.x >= n or e.y >= n or e.x == e.y:
			problems.append("شارع %d يشير لعقدة غلط (%d ← %d)" % [k, e.x, e.y])
			continue
		for dir in 2:
			var a: int = e.x if dir == 0 else e.y
			var b: int = e.y if dir == 0 else e.x
			var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
			var along: Vector2 = lane[1] - lane[0]
			var want: Vector2 = TrafficLanes.node_pos(b) - TrafficLanes.node_pos(a)
			if not (is_finite(along.x) and is_finite(along.y)) or along.dot(want) <= 0.0 or along.length() < MIN_LANE_M:
				problems.append("مسار %d ← %d معكوس أو قصير أو غير صالح" % [a, b])
		if Time.get_ticks_usec() - slice0 > SLICE_USEC:
			_report(progress, lo + (hi - lo) * 0.8 * float(k) / float(m))
			await tree.process_frame
			slice0 = Time.get_ticks_usec()
	# الاتصال: كل العقد توصل لبعض (وإلا سيارات تتعلّق بجزيرة معزولة)
	if n > 0:
		var seen := PackedByteArray()
		seen.resize(n)
		seen[0] = 1
		var reached: int = 1
		var stack: Array[int] = [0]
		while not stack.is_empty():
			var u: int = stack.pop_back()
			for v in (TrafficLanes.neighbours(u) as Array):
				var vi: int = int(v)
				if vi >= 0 and vi < n and seen[vi] == 0:
					seen[vi] = 1
					reached += 1
					stack.append(vi)
		if reached != n:
			problems.append("الرسم منقسم: %d من %d عقدة متصلة" % [reached, n])
	var ms: int = roundi(float(Time.get_ticks_usec() - t0) / 1000.0)
	lanes_ready = _finish("lanes", problems, "%d عقدة / %d شارع / %d مسار (%d ms)" % [n, m, m * 2, ms])
	_report(progress, hi)


# ---------------------------------------------------------------- citizens
static func _walks(tree: SceneTree, progress: Callable, lo: float, hi: float) -> void:
	if walks_ready:
		BakeStatus.put("walks", "done", "جاهز في الذاكرة")
		return
	BakeStatus.put("walks", "run")
	var t0: int = Time.get_ticks_usec()
	var slice0: int = t0
	var problems := PackedStringArray()
	var c: int = NpcPathData.count()
	if c <= 0:
		problems.append("ما فيه ولا مسار مشاة")
		walks_ready = _finish("walks", problems, "")
		return
	var usable: int = 0
	var total_len: float = 0.0
	for i in c:
		var raw: PackedVector2Array = NpcPathData.raw_points(i)
		var closed: bool = NpcPathData.is_closed(i)
		if raw.size() < (3 if closed else 2):
			problems.append("مسار %d نقاطه قليلة (%d)" % [i, raw.size()])
			continue
		var finite: bool = true
		for p in raw:
			if not (is_finite(p.x) and is_finite(p.y)):
				finite = false
				break
		if not finite:
			problems.append("مسار %d فيه إحداثيات غير صالحة" % i)
			continue
		# هنا يتجهّز كاش التنعيم والحدود (NpcManager والخريطة المصغرة وCrowdField تقرأ منه بدون حساب)
		var r: Dictionary = NpcPathData.smooth_route(i)
		var length: float = float(r["length"])
		if not is_finite(length) or length <= 0.0:
			problems.append("مسار %d طوله غير صالح" % i)
			continue
		NpcPathData.bounds(i)
		total_len += length
		if length >= NpcPathData.MIN_ROUTE_LENGTH:
			usable += 1
		if Time.get_ticks_usec() - slice0 > SLICE_USEC:
			_report(progress, lo + (hi - lo) * 0.9 * float(i) / float(c))
			await tree.process_frame
			slice0 = Time.get_ticks_usec()
	if usable == 0:
		problems.append("ما فيه مسار صالح للمشي (كلها أقصر من %d م)" % int(NpcPathData.MIN_ROUTE_LENGTH))
	var ms: int = roundi(float(Time.get_ticks_usec() - t0) / 1000.0)
	walks_ready = _finish("walks", problems, "%d مسار (%d صالح، %d م) (%d ms)" % [c, usable, roundi(total_len), ms])
	_report(progress, hi)
