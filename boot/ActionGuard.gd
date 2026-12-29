class_name ActionGuard
extends RefCounted
## حارس الأفعال: ما يشتغل إلا لما يصير فعل (مؤقت قصير ثم ينتهي). بدون _process.
##   verify(): بعد مدة يتأكد أن النتيجة صارت، وإلا يصلحها.
##   watch():  طول ما الفعل شغال يتأكد أنه يتقدم، ولو وقف / انقطع يصلحه (المحاولة 1 ثم 2 ثم 3).
## كل الدوال (Callable) تنادى فقط والمالك موجود داخل الشجرة. كل تدخل ينكتب في سجل الأخطاء.

const STEP := 0.25
const MAX_TRIES := 3

static var _gen: Dictionary = {}   # "owner:key" -> رقم آخر مراقبة (فعل جديد يلغي القديم)


static func verify(owner: Node, key: String, delay: float, ok: Callable, fix: Callable, tries: int = 2) -> void:
	var id := _claim(owner, key)
	if id == "":
		return
	var g: int = _gen[id]
	var tree := owner.get_tree()
	var ref: WeakRef = weakref(owner)
	for i in tries:
		await tree.create_timer(delay, false).timeout
		if not _alive(ref, id, g) or not ok.is_valid() or ok.call():
			break
		push_warning("ActionGuard: %s failed -> fix %d (%s)" % [key, i + 1, ref.get_ref().get_path()])
		fix.call()
	_release(id, g)


static func watch(owner: Node, key: String, busy: Callable, progress: Callable, stall_s: float, fix: Callable) -> void:
	var id := _claim(owner, key)
	if id == "":
		return
	var g: int = _gen[id]
	var tree := owner.get_tree()
	var ref: WeakRef = weakref(owner)
	var last: Variant = null
	var still := 0.0
	var tries := 0
	while tries < MAX_TRIES:
		await tree.create_timer(STEP, false).timeout   # يوقف مع إيقاف اللعبة
		if not _alive(ref, id, g) or not busy.call():
			break
		var now: Variant = progress.call()
		still = still + STEP if last != null and is_equal_approx(float(now), float(last)) else 0.0
		last = now
		if still >= stall_s:
			tries += 1
			still = 0.0
			push_warning("ActionGuard: %s stuck -> fix %d (%s)" % [key, tries, ref.get_ref().get_path()])
			fix.call(tries)
	_release(id, g)


static func _claim(owner: Node, key: String) -> String:
	if owner == null or not is_instance_valid(owner) or not owner.is_inside_tree():
		return ""
	var id := "%d:%s" % [owner.get_instance_id(), key]
	_gen[id] = int(_gen.get(id, 0)) + 1
	return id


static func _alive(ref: WeakRef, id: String, g: int) -> bool:
	var o: Node = ref.get_ref() as Node
	return o != null and o.is_inside_tree() and int(_gen.get(id, -1)) == g


static func _release(id: String, g: int) -> void:
	if int(_gen.get(id, -1)) == g:
		_gen.erase(id)
