extends RefCounted
## الاقتراحات 31-40: الشبكة، جهاز Android (بدون plugin)، التدهور الحراري، التشخيص والميزانية.

const EVERY := 10.0
const BUDGET_MS := 2.0               # ميزانية كل نظام بالإطار

static var chunk_times: PackedStringArray = PackedStringArray()   # يعبّيها ForestMesh وقت البناء

var lines: PackedStringArray = PackedStringArray()
var trims: PackedStringArray = PackedStringArray()
var _t: float = EVERY
var _clock: float = 0.0
var _hz: float = 0.0
var _batt_first: Vector2 = Vector2(-1, 0)   # (نسبة، وقت)
var _batt_last: Vector2 = Vector2(-1, 0)
var max_thermal: int = -1


func frame(ms: float, tree: SceneTree) -> void:
	_clock += ms / 1000.0
	_t += ms / 1000.0
	if _t < EVERY:
		return
	_t = 0.0
	var hz: float = DisplayServer.screen_get_refresh_rate()
	if _hz > 0.0 and absf(hz - _hz) > 1.0:
		lines.append("t=%.0f: معدل الشاشة تغيّر %.0f → %.0f Hz" % [_clock, _hz, hz])
	_hz = hz
	var text: String = "t=%.0f | %.0f Hz" % [_clock, hz]
	var net: Node = tree.get_first_node_in_group("lan_net")
	var mp: MultiplayerAPI = tree.get_multiplayer()
	var peer: MultiplayerPeer = mp.multiplayer_peer
	if peer != null and not (peer is OfflineMultiplayerPeer) and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		text += " | لاعبين بعيدين %d" % mp.get_peers().size()
		if net != null:
			text += " | ping %d ms" % int(net.call("ping_ms", 1))
		if peer is ENetMultiplayerPeer and (peer as ENetMultiplayerPeer).host != null:
			var host: ENetConnection = (peer as ENetMultiplayerPeer).host
			text += " | حزم مرسلة %d / مستلمة %d" % [int(host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)), int(host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS))]
	if OS.get_name() == "Android":
		text += _android()
	lines.append(text)


func _android() -> String:
	var freq: String = "غير متاح"
	var list: PackedStringArray = PackedStringArray()
	for i in OS.get_processor_count():
		var f := FileAccess.open("/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq" % i, FileAccess.READ)
		if f != null:
			list.append(str(int(f.get_line()) / 1000))
	if not list.is_empty():
		freq = "/".join(list) + " MHz"
	var out: String = " | CPU " + freq
	if not Engine.has_singleton("AndroidRuntime"):
		return out + " | حرارة/بطارية غير متاحة"
	var ctx: Variant = Engine.get_singleton("AndroidRuntime").getApplicationContext()
	var power: Variant = ctx.getSystemService("power")
	if power != null:
		var th: int = int(power.getCurrentThermalStatus())   # Android 10+
		max_thermal = maxi(max_thermal, th)
		out += " | thermal %d" % th
	var filters: Variant = JavaClassWrapper.wrap("android.content.IntentFilter")
	var batt: Variant = ctx.registerReceiver(null, filters.IntentFilter("android.intent.action.BATTERY_CHANGED"))
	if batt != null:
		var level: float = 100.0 * float(batt.getIntExtra("level", 0)) / maxf(float(batt.getIntExtra("scale", 100)), 1.0)
		out += " | بطارية %.0f%% %.1f°C" % [level, float(batt.getIntExtra("temperature", 0)) / 10.0]
		if _batt_first.x < 0.0:
			_batt_first = Vector2(level, _clock)
		_batt_last = Vector2(level, _clock)
	return out


func memory_warning(t: float) -> void:
	trims.append("t=%.0f: النظام حذّر من نقص الذاكرة" % t)


static func _avg(part: Array) -> float:
	var sum := 0.0
	for s in part:
		sum += float(s["avg_ms"])
	return sum / float(maxi(part.size(), 1))


## نسبة تغيّر زمن الإطار بين أول وآخر دقيقتين (NAN إذا التسجيل أقصر من 4 دقائق).
static func drift(samples: Array) -> float:
	if samples.size() < 240:
		return NAN
	var a: float = _avg(samples.slice(0, 120))
	return (_avg(samples.slice(samples.size() - 120)) - a) / maxf(a, 0.001) * 100.0


func report(samples: Array, sys_us: Dictionary, frames: int) -> PackedStringArray:
	var o := PackedStringArray(["---- زمن تحميل chunks الغابة (وقت البناء) ----"])
	o.append(", ".join(chunk_times) if not chunk_times.is_empty() else "ما انبنت chunks")
	o.append("")
	o.append("---- الشبكة والجهاز (كل %.0f ثواني) ----" % EVERY)
	o.append_array(lines)
	o.append_array(trims)
	if _batt_first.x >= 0.0 and _batt_last.y - _batt_first.y >= 60.0:
		o.append("استهلاك البطارية: %.2f%% بالدقيقة" % ((_batt_first.x - _batt_last.x) / (_batt_last.y - _batt_first.y) * 60.0))
	var d: float = drift(samples)
	o.append("أول دقيقتين مقابل آخر دقيقتين: " + ("يحتاج تسجيل 4 دقائق" if is_nan(d) else "%+.1f%% في زمن الإطار" % d))
	o.append("")
	o.append("---- ميزانية الأنظمة (%.1f ms لكل نظام بالإطار) ----" % BUDGET_MS)
	for k in sys_us:
		var per: float = float(sys_us[k]) / 1000.0 / float(maxi(frames, 1))
		if per >= 0.2:
			o.append("%s: %.2f ms %s" % [k, per, "✅" if per <= BUDGET_MS else "❌"])
	return o


## أهم 3 أسباب، مرتبة بوزن تقريبي.
func diagnosis(samples: Array, causes: Array, kind_of: Callable, sys_us: Dictionary, frames: int) -> PackedStringArray:
	var found: Array = []   # [الوزن، النص]
	var kinds: Dictionary = {}
	for c in causes:
		var k: String = kind_of.call(c)
		kinds[k] = int(kinds.get(k, 0)) + 1
	for k in kinds:
		var share: float = float(kinds[k]) / float(causes.size())
		if k != "غير معروف" and int(kinds[k]) >= 3:
			found.append([share * 60.0, "%.0f%% من التقطيعات سببها %s (%d)" % [share * 100.0, k, kinds[k]]])
	for k in sys_us:
		var per: float = float(sys_us[k]) / 1000.0 / float(maxi(frames, 1))
		if per > BUDGET_MS:
			found.append([per * 8.0, "%s فوق الميزانية: %.1f ms بالإطار" % [k, per]])
	var slow: Dictionary = {}
	for s in samples:
		var b: String = str(s["bottleneck"])
		if b != "سلس" and b != "غير معروف":
			slow[b] = int(slow.get(b, 0)) + 1
	for k in slow:
		var share: float = float(slow[k]) / float(samples.size())
		found.append([share * 80.0, "%.0f%% من الوقت بطيء وعنقه %s" % [share * 100.0, k]])
	var d: float = drift(samples)
	if not is_nan(d) and d > 15.0:
		found.append([d, "تدهور مع الوقت %+.0f%% (غالباً حرارة)" % d])
	if max_thermal >= 2:
		found.append([50.0, "الجهاز وصل thermal %d (خنق حراري)" % max_thermal])
	found.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var o := PackedStringArray(["---- التشخيص (أهم 3 أسباب) ----"])
	for i in mini(3, found.size()):
		o.append("%d) %s" % [i + 1, found[i][1]])
	if found.is_empty():
		o.append("ما فيه سبب واضح")
	return o
