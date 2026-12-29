extends RefCounted
## الاقتراحات 21-30: GPU بالعيّنات، مسح المشهد كل 30 ثانية، التسريب، أثقل الأنظمة، وتحميل الـchunks.

const GPU_EVERY := 10.0
const SCAN_EVERY := 30.0

var gpu: PackedFloat32Array = PackedFloat32Array()
var scans: PackedStringArray = PackedStringArray()
var sys_us: Dictionary = {}
var frame_ms_sum: float = 0.0
var chunk_in: int = 0
var chunk_out: int = 0
var chunk_log: PackedStringArray = PackedStringArray()
var scan_cost_ms: float = 0.0
var _tree: SceneTree
var _gpu_t: float = 0.0
var _gpu_wait: int = -1
var _scan_t: float = SCAN_EVERY - 5.0
var _chunk_t: float = 0.0
var _clock: float = 0.0
var _groups_last: Dictionary = {}


func start(tree: SceneTree) -> void:
	_tree = tree
	tree.node_added.connect(_on_added)
	tree.node_removed.connect(_on_removed)


func stop() -> void:
	if _tree == null:
		return
	_tree.node_added.disconnect(_on_added)
	_tree.node_removed.disconnect(_on_removed)
	if _gpu_wait >= 0:
		RenderingServer.viewport_set_measure_render_time(_tree.root.get_viewport_rid(), false)
		_gpu_wait = -1
	_tree = null


func _on_added(n: Node) -> void:
	if str(n.name).begins_with("Chunk"):
		chunk_in += 1


func _on_removed(n: Node) -> void:
	if str(n.name).begins_with("Chunk"):
		chunk_out += 1


func frame(ms: float, timers: Dictionary) -> void:
	var dt: float = ms / 1000.0
	_clock += dt
	frame_ms_sum += ms
	for k in timers:
		sys_us[k] = int(sys_us.get(k, 0)) + int(timers[k])
	_chunk_t += dt
	if _chunk_t >= 1.0:
		if chunk_in + chunk_out > 0 and chunk_log.size() < 300:
			chunk_log.append("t=%.0f: دخل %d / خرج %d" % [_clock, chunk_in, chunk_out])
		chunk_in = 0
		chunk_out = 0
		_chunk_t = 0.0
	# قياس GPU: يشتغل 4 إطارات كل 10 ثواني ثم ينطفي
	var rid: RID = _tree.root.get_viewport_rid()
	_gpu_t += dt
	if _gpu_wait < 0 and _gpu_t >= GPU_EVERY:
		_gpu_t = 0.0
		_gpu_wait = 4
		RenderingServer.viewport_set_measure_render_time(rid, true)
	elif _gpu_wait > 0:
		_gpu_wait -= 1
	elif _gpu_wait == 0:
		var g: float = RenderingServer.viewport_get_measured_render_time_gpu(rid)
		if g > 0.0:
			gpu.append(g)
		RenderingServer.viewport_set_measure_render_time(rid, false)
		_gpu_wait = -1
	_scan_t += dt
	if _scan_t >= SCAN_EVERY:
		_scan_t = 0.0
		_scan()


func _transparent(m: MeshInstance3D) -> bool:
	if m.mesh == null:
		return false
	for i in m.mesh.get_surface_count():
		var mat: Material = m.get_active_material(i)
		if mat is BaseMaterial3D and (mat as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
	return false


func _scan() -> void:
	var t0: int = Time.get_ticks_usec()
	var lights := 0
	var particles := 0
	var transparent := 0
	var timers := 0
	var sounds := 0
	var groups: Dictionary = {}
	var awake: PackedStringArray = PackedStringArray()
	var awake_n := 0
	var stack: Array[Node] = [_tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		for g in n.get_groups():
			if not str(g).begins_with("_"):
				groups[g] = int(groups.get(g, 0)) + 1
		if n is Light3D and (n as Light3D).is_visible_in_tree():
			lights += 1
		elif (n is GPUParticles3D or n is CPUParticles3D) and (n as Node3D).is_visible_in_tree() and bool(n.get("emitting")):
			particles += 1
		elif n is MeshInstance3D and (n as MeshInstance3D).is_visible_in_tree() and _transparent(n as MeshInstance3D):
			transparent += 1
		elif n is Timer and not (n as Timer).is_stopped():
			timers += 1
		elif (n is AudioStreamPlayer or n is AudioStreamPlayer2D or n is AudioStreamPlayer3D) and bool(n.get("playing")):
			sounds += 1
		elif n is RigidBody3D:
			var b := n as RigidBody3D
			if not b.sleeping and not b.freeze and b.linear_velocity.length() < 0.05 and b.angular_velocity.length() < 0.05:
				awake_n += 1
				if awake.size() < 8:
					awake.append("%s/%s" % [b.get_parent().name, b.name])
	var diff: PackedStringArray = PackedStringArray()
	if not _groups_last.is_empty():
		var all: Dictionary = _groups_last.duplicate()
		all.merge(groups, true)
		for g in all:
			var d: int = int(groups.get(g, 0)) - int(_groups_last.get(g, 0))
			if d != 0:
				diff.append("%s %+d" % [g, d])
	_groups_last = groups
	var text: String = "t=%.0f | أضواء %d | جسيمات %d | مجسمات شفافة %d | Tweens %d | Timers %d | أصوات %d (تأخر %.0f ms)" % [
		_clock, lights, particles, transparent, _tree.get_processed_tweens().size(), timers, sounds, AudioServer.get_output_latency() * 1000.0]
	text += "\n   فرق المجموعات: " + (", ".join(diff) if not diff.is_empty() else "لا يوجد")
	text += "\n   أجسام فيزياء صاحية وهي واقفة: %d %s" % [awake_n, ", ".join(awake)]
	text += "\n   " + _orphans()
	scans.append(text)
	scan_cost_ms += float(Time.get_ticks_usec() - t0) / 1000.0


func _orphans() -> String:
	var count: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var kinds: Dictionary = {}
	if ClassDB.class_has_method("Node", "get_orphan_node_ids"):
		var ids: Variant = ClassDB.class_call_static("Node", "get_orphan_node_ids")
		for id in ids:
			var o: Object = instance_from_id(id)
			if o != null:
				kinds[o.get_class()] = int(kinds.get(o.get_class(), 0)) + 1
	return "orphans: %d %s" % [count, str(kinds) if not kinds.is_empty() else "(الأنواع تظهر بنسخة debug فقط)"]


func report(samples: Array) -> PackedStringArray:
	var o := PackedStringArray(["---- زمن GPU بالعيّنات (كل %.0f ثانية) ----" % GPU_EVERY])
	if gpu.is_empty():
		o.append("غير متاح على هذا الجهاز/الرندر")
	else:
		var sum := 0.0
		var worst := 0.0
		for g in gpu:
			sum += g
			worst = maxf(worst, g)
		o.append("متوسط %.1f ms | أسوأ %.1f ms | %d عيّنة" % [sum / float(gpu.size()), worst, gpu.size()])
	o.append("")
	o.append("---- الذاكرة ----")
	if samples.size() >= 30:
		var n: float = float(samples.size())
		var mx := 0.0
		var my := 0.0
		for s in samples:
			mx += float(s["t"]) / n
			my += float(s["ram_mb"]) / n
		var xy := 0.0
		var xx := 0.0
		for s in samples:
			xy += (float(s["t"]) - mx) * (float(s["ram_mb"]) - my)
			xx += pow(float(s["t"]) - mx, 2.0)
		var slope: float = xy / maxf(xx, 0.001) * 60.0
		o.append("ميل RAM: %+.2f MB بالدقيقة%s" % [slope, " — ⚠ احتمال تسريب" if slope > 5.0 else ""])
	else:
		o.append("العيّنة قليلة لحساب الميل")
	o.append("")
	o.append("---- مسح المشهد (تكلفته الكلية %.0f ms، وممكن يبان كتقطيعة) ----" % scan_cost_ms)
	o.append_array(scans)
	o.append("")
	o.append("---- أثقل 10 أنظمة (من المؤقتات) ----")
	var keys: Array = sys_us.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(sys_us[a]) > int(sys_us[b]))
	for k in keys.slice(0, 10):
		o.append("%s: %.1f%% من زمن الإطار" % [k, float(sys_us[k]) / 10.0 / maxf(frame_ms_sum, 1.0)])
	o.append("")
	o.append("---- دخول/خروج chunks بالثانية ----")
	if chunk_log.is_empty():
		o.append("ما صار تحميل أو إلغاء أثناء التسجيل")
	o.append_array(chunk_log)
	return o
