class_name CrashGuard
extends Node
## Crash protection (one node, installed once by Boot; Boot also calls CrashGuard.boot_check() first thing).
## The aim: the game should not throw the player out when the phone gets heavy, when the graphics are raised suddenly or when another app
## squeezes the phone. Android kills a game for three reasons (memory, a GPU / driver failure, no answer for too long), and a script cannot
## "catch" any of them. So this layer works BEFORE the kill:
##  1. PRESSURE LADDER: every 0.5 s it reads the free memory of the phone (/proc/meminfo), the memory of the game itself and the real frame time.
##     When memory runs low, another app grabs memory quickly, or the game runs at a crawl, it caps the heavy graphics step by step
##     (levels 1..3, see LEVEL_CAPS: 3D resolution, MSAA, shadows, draw distance, forest, physics rate). The saved settings are NEVER changed by
##     this: GameSettings applies GS.eff(key) = the setting lowered by the caps (boot/GuardCaps.gd). When the phone calms down, the level falls back
##     one step at a time and the picture rises again with the ramp (see 2).
##  2. SETTINGS RAMP: a big raise (a preset, MSAA 8x, shadows ultra, resolution 100%) used to be applied in ONE frame: new render buffers + shadow
##     atlas in the same moment = the memory spike that killed the game. Now a raise bigger than one notch goes up step by step (every 0.5 s),
##     and every step first checks that the phone has the memory for it (and is not already struggling). No room = it waits and tells the player.
##  3. JOURNAL (user://crash_guard.cfg): the state of the app (fg / bg / clean), a "pending raise" mark with the settings from before the raise,
##     and the last settings that ran stable. If the game dies while a raise is pending, the next start puts the old settings back. Two or three
##     deaths in a row on screen start the next session in a careful mode (a level floor) and, at three, on the Low preset. A death while the
##     game was in the background (the system killed it for another app) is told apart from a crash and only makes the next start careful.
##  4. LIFECYCLE: on resume the frame-time sensor is reset (the first frames after a return are slow by nature) and the memory is read at once.
## Every decision is logged with push_warning (it shows in the error report). The player can switch it all off: Settings > Performance.

const GS = preload("res://ui/GameSettings.gd")

const PATH := "user://crash_guard.cfg"
const SAMPLE := 0.5               # s between two readings
const SLOW_MS := 100.0            # a smoothed frame longer than this = "slow" (10 FPS)
const VSLOW_MS := 200.0           # ... "crawling" (5 FPS)
const SLOW_SECS := 6.0            # slow for this long in a row = level 1
const VSLOW_SECS := 4.0           # crawling for this long = level 2
const DROP_MB := 350.0            # free memory fell by this much in 4 s = another app is grabbing memory
const CALM_FROM_HEAVY := 12.0     # s of calm before level 2/3 steps down
const CALM_FROM_LIGHT := 20.0     # s of calm before level 1 steps down
const MIN_AFTER_STEP_MB := 320.0  # a ramp step must leave at least this much free memory
const STABLE_PENDING_S := 8.0     # a raise counts as safe after this many calm seconds
const STABLE_GOOD_S := 60.0       # the settings count as "last known good" after this many calm seconds
const STABLE_FORGIVE_S := 180.0   # this long without trouble = the careful mode of a past crash ends

## Settings that can cost memory / GPU time and are raised step by step: in the order they are stepped (cheap first, MSAA last).
const RAMP_KEYS: Array[String] = ["anisotropy", "mesh_detail", "foliage", "view_distance", "shadow_quality", "render_scale", "msaa"]
## One step of each (the type matches the setting: int for the levels, float for the rest).
const NOTCH: Dictionary = {
	"anisotropy": 1, "mesh_detail": 1, "foliage": 0.25, "view_distance": 120.0, "shadow_quality": 1, "render_scale": 0.1, "msaa": 1,
}
## Everything the journal remembers of the graphics.
const SNAP_KEYS: Array[String] = ["render_scale", "upscaler", "msaa", "fxaa", "shadow_quality", "shadow_distance", "anisotropy", "mesh_detail",
	"view_distance", "foliage", "fog", "dynamic_res"]

## Caps by level. A number = ceiling, false = switched off (see GuardCaps).
const LEVEL_CAPS: Array[Dictionary] = [
	{},
	{ # 1: careful
		"render_scale": 0.75, "msaa": 0, "shadow_quality": 2, "anisotropy": 2, "view_distance": 300.0,
	},
	{ # 2: heavy
		"render_scale": 0.55, "msaa": 0, "fxaa": false, "shadow_quality": 1, "shadow_distance": 30.0, "anisotropy": 0, "mesh_detail": 0,
		"view_distance": 150.0, "foliage": 0.45, "physics_hz": 30,
	},
	{ # 3: last resort
		"render_scale": 0.42, "msaa": 0, "fxaa": false, "shadow_quality": 0, "shadow_distance": 20.0, "anisotropy": 0, "mesh_detail": 0,
		"fog": false, "view_distance": 90.0, "foliage": 0.3, "physics_hz": 30,
	},
]

# ---- journal state (static: boot_check() fills it before the node exists)
static var _inst: CrashGuard = null
static var _state: String = "clean"     # fg = on screen, bg = in the background, clean = closed normally
static var _crashes: int = 0            # deaths on screen in a row (reset after STABLE_FORGIVE_S of calm)
static var _bg_kills: int = 0
static var _pending: bool = false       # a settings raise was started and not yet proven safe
static var _prev: Dictionary = {}       # the settings from before that raise
static var _good: Dictionary = {}       # the last settings that ran stable
static var _notice: String = ""         # what to tell the player once the game is up
static var _floor: int = 0              # the lowest level for this session (careful mode)

# ---- readings
var _total_mb: float = -1.0
var _avail_mb: float = -1.0
var _rss_mb: float = -1.0
var _no_proc: bool = false
var _hist: Array[float] = []
var _drop_mb: float = 0.0
var _ms: float = 16.0                   # smoothed real frame time
var _last_us: int = 0
var _slow_s: float = 0.0
var _vslow_s: float = 0.0
var _settle_t: float = 0.0              # after a resume the frame time is ignored for a moment
var _paused_flag: bool = false
var _alive_t: float = 0.0
var _t: float = 0.0
var _rss_t: float = 0.0

# ---- decisions
var _level: int = 0
var _calm_t: float = 0.0
var _stable_t: float = 0.0
var _floor_inst: int = 0

# ---- thermal (Android only): RivalStreetUpdater.get_thermal_status() / get_thermal_headroom() feed the same ladder as memory / frame time.
# PowerManager status: 0 none, 1 light, 2 moderate, 3 severe, 4 critical, 5 emergency, 6 shutdown. Headroom: 1.0 = the throttling threshold, -1 = unknown.
const THERMAL_PLUGIN := "RivalStreetUpdater"
const THERMAL_POLL := 2.0              # s between two status reads (a cheap call)
const THERMAL_HEADROOM_POLL := 10.0    # s between two headroom reads (Android asks for at most one call per second; we use 10 s)
const THERMAL_HEAD_L1 := 0.85          # headroom to enter level 1 / 2 ...
const THERMAL_HEAD_L2 := 1.0
const THERMAL_HEAD_HYST := 0.12        # ... and how far below it must fall before the level may be left (no flicker)
var _th: Object = null                 # the plugin singleton (null on the editor / desktop / a build without the thermal methods)
var _th_t: float = 0.0
var _th_head_t: float = THERMAL_HEADROOM_POLL
var _th_status: int = 0
var _th_head: float = -1.0
var _thermal_want: int = 0             # the level the heat asks for (0..3)
var _applied: Dictionary = {}           # RAMP_KEYS -> the value that is really applied now
var _target: Dictionary = {}            # RAMP_KEYS -> the value the player asked for, not reached yet
var _busy: bool = false                 # true while this node itself calls apply_graphics (the hook must not plan again)
var _relaxing: bool = false             # true while the caps are being lifted (not a player raise: no journal)
var _last_step_ms: int = 0
var _blocked_s: float = 0.0
var _blocked_told: bool = false
var _scene_t: float = 0.0

# ---- the small message on the screen
var _layer: CanvasLayer = null
var _label: Label = null
var _toast_left: float = 0.0
var _toast_cool: float = 0.0


# ======================================================================== boot (static)
## Call first thing at start. Reads the journal, works out how the last session ended and fixes the settings BEFORE anything heavy is built.
static func boot_check() -> void:
	GS.ensure_loaded()
	var cfg := ConfigFile.new()
	var had: bool = cfg.load(PATH) == OK
	if had:
		_state = str(cfg.get_value("s", "state", "clean"))
		_crashes = int(cfg.get_value("s", "crashes", 0))
		_bg_kills = int(cfg.get_value("s", "bg_kills", 0))
		_pending = bool(cfg.get_value("s", "pending", false))
		var p: Variant = cfg.get_value("s", "prev", {})
		if p is Dictionary:
			_prev = p
		var g: Variant = cfg.get_value("s", "good", {})
		if g is Dictionary:
			_good = g
	var on: bool = bool(GS.get_value("crash_guard"))
	GuardCaps.enabled = on
	_notice = ""
	_floor = 0
	if on and had and _state == "fg":
		# the game died while it was on screen
		_crashes += 1
		if _pending and not _prev.is_empty():
			_restore(_prev)
			_notice = "revert"
			push_warning("CrashGuard: the game died after a settings raise -> the settings from before it are back")
		elif _crashes >= 2 and not _good.is_empty():
			_restore(_good)
			_notice = "revert"
			push_warning("CrashGuard: %d deaths in a row -> the last stable settings are back" % _crashes)
		else:
			_notice = "crash"
			push_warning("CrashGuard: the last session died on screen -> careful mode")
		if _crashes >= 3:
			GS.apply_preset(GS.PRESET_LOW)
			GS.save_settings()
			_notice = "safe"
			push_warning("CrashGuard: 3 deaths in a row -> Low preset")
		_pending = false
		_prev = {}
	elif on and had and _state == "bg":
		# the system closed the game while it was in the background (another app needed the memory): not a crash of ours
		_bg_kills += 1
		_notice = "bg"
		_pending = false
		_prev = {}
		push_warning("CrashGuard: the last session was closed in the background (memory) -> careful start")
	if on:
		if _crashes > 0:
			_floor = mini(_crashes, 2)
		elif _notice == "bg":
			_floor = 1
	GuardCaps.level = _floor
	GuardCaps.caps = LEVEL_CAPS[_floor].duplicate()
	_state = "fg"
	_save()


## Puts the node under `host` (call once; the node adds itself deferred, so it is safe inside _ready).
static func install(host: Node) -> void:
	if _inst != null and is_instance_valid(_inst):
		return
	_inst = CrashGuard.new()
	_inst.name = "CrashGuard"
	_inst.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child.call_deferred(_inst)


## One line for the error report / logs.
static func report() -> String:
	var inst: CrashGuard = _inst if _inst != null and is_instance_valid(_inst) else null
	if inst == null:
		return "CrashGuard: not running."
	return "CrashGuard: level %d (floor %d) | free %d MB of %d | game %d MB | frame %.0f ms | crashes in a row %d | background kills %d | pending raise: %s" % [
		inst._level, _floor, int(inst._avail_mb), int(inst._total_mb), int(inst._rss_mb), inst._ms, _crashes, _bg_kills, str(_pending)]


static func _restore(d: Dictionary) -> void:
	for k in d.keys():
		var key: String = str(k)
		if not GS.DEFAULTS.has(key):
			continue
		var v: Variant = d[k]
		var def: Variant = GS.DEFAULTS[key]
		if typeof(def) == TYPE_FLOAT and typeof(v) == TYPE_INT:
			v = float(v)
		if typeof(v) != typeof(def):
			continue
		GS.set_value(key, v)
	GS.set_value("preset", GS.detect_preset())
	GS.save_settings()


static func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("s", "state", _state)
	cfg.set_value("s", "crashes", _crashes)
	cfg.set_value("s", "bg_kills", _bg_kills)
	cfg.set_value("s", "pending", _pending)
	cfg.set_value("s", "prev", _prev)
	cfg.set_value("s", "good", _good)
	cfg.save(PATH)


static func _set_state(s: String) -> void:
	if _state == s:
		return
	_state = s
	_save()


static func _snapshot() -> Dictionary:
	var d: Dictionary = {}
	for key in SNAP_KEYS:
		d[key] = GS.get_value(key)
	return d


# ======================================================================== node
func _ready() -> void:
	_floor_inst = _floor
	_level = GuardCaps.level
	_last_us = Time.get_ticks_usec()
	_read_mem()
	_read_rss()
	GuardCaps.before_apply = _on_before_apply
	GuardCaps.after_apply = _on_after_apply
	if OS.get_name() == "Android" and Engine.has_singleton(THERMAL_PLUGIN):   # guarded: the editor / desktop / an old build simply have no thermal input
		var p: Object = Engine.get_singleton(THERMAL_PLUGIN)
		if p != null and p.has_method("get_thermal_status"):
			_th = p
	push_warning("CrashGuard: on. free memory %d MB of %d | level %d | %s" % [int(_avail_mb), int(_total_mb), _level, "enabled" if GuardCaps.enabled else "DISABLED by the player"])


func _exit_tree() -> void:
	ErrorLog.flush_now()
	GuardCaps.before_apply = Callable()
	GuardCaps.after_apply = Callable()
	_set_state("clean")
	if _inst == self:
		_inst = null


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			ErrorLog.flush_now()   # PERF: ErrorLog flushes on a timer now; push the tail out before Android may kill the app in the background
			_paused_flag = true
			_stable_t = 0.0
			_set_state("bg")
		NOTIFICATION_APPLICATION_RESUMED:
			_paused_flag = false
			_set_state("fg")
			# the first frames after a return are slow by nature (the surface is rebuilt): do not count them, but look at the memory at once
			_settle_t = 2.0
			_slow_s = 0.0
			_vslow_s = 0.0
			_ms = 16.0
			_last_us = Time.get_ticks_usec()
			_read_mem()
			if GuardCaps.enabled:
				_decide_level()
		NOTIFICATION_WM_CLOSE_REQUEST:
			ErrorLog.flush_now()
			if get_tree().auto_accept_quit:
				_set_state("clean")


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_usec()
	var rdt: float = clampf(float(now - _last_us) / 1000000.0, 0.0, 1.0)   # real time (the game's time scale does not matter here)
	_last_us = now
	_alive_t += rdt
	if _settle_t > 0.0:
		_settle_t -= rdt
	else:
		_ms = lerpf(_ms, clampf(rdt * 1000.0, 0.0, 400.0), 0.06)
		if _ms > SLOW_MS:
			_slow_s += rdt
		else:
			_slow_s = maxf(_slow_s - rdt * 2.0, 0.0)
		if _ms > VSLOW_MS:
			_vslow_s += rdt
		else:
			_vslow_s = maxf(_vslow_s - rdt * 2.0, 0.0)
	if _toast_left > 0.0:
		_toast_left -= rdt
		if _label != null:
			_label.modulate.a = clampf(_toast_left, 0.0, 1.0)
			if _toast_left <= 0.0:
				_label.visible = false
	if _toast_cool > 0.0:
		_toast_cool -= rdt
	_t += rdt
	if _t >= SAMPLE:
		_t = 0.0
		_sample()


func _sample() -> void:
	var on: bool = bool(GS.get_value("crash_guard"))
	if on != GuardCaps.enabled:
		# the player switched the protection on / off in the settings
		GuardCaps.enabled = on
		GuardCaps.ramp.clear()
		_target.clear()
		if not on:
			_level = 0
			GuardCaps.level = 0
			GuardCaps.caps = {}
		_reapply(true)
	if _loading_active():
		_settle_t = maxf(_settle_t, 1.5)   # loading is slow by nature: its frames do not count as "the phone is struggling"
		_slow_s = 0.0
		_vslow_s = 0.0
	_read_mem()
	_rss_t += SAMPLE
	if _rss_t >= 2.0:
		_rss_t = 0.0
		_read_rss()
	if _avail_mb >= 0.0:
		_hist.append(_avail_mb)
		if _hist.size() > 8:
			_hist.remove_at(0)
		var top: float = 0.0
		for v in _hist:
			top = maxf(top, v)
		_drop_mb = top - _avail_mb
	if on and not _paused_flag:
		_thermal_tick()
		_decide_level()
		_ramp_tick()
	_journal_tick()
	_scene_tick()


# ======================================================================== pressure ladder
func _decide_level() -> void:
	var k: float = 1.0 if _level == 0 else 1.4   # leaving a level needs more room than entering it (no flicker)
	var want: int = 0
	if _avail_mb >= 0.0 and _total_mb > 0.0:
		var warn: float = minf(maxf(400.0, _total_mb * 0.08), 700.0) * k
		var crit: float = minf(maxf(200.0, _total_mb * 0.04), 350.0) * k
		if _avail_mb < crit * 0.5:
			want = 3
		elif _avail_mb < crit:
			want = 2
		elif _avail_mb < warn:
			want = 1
		elif _drop_mb >= DROP_MB and _avail_mb < warn * 1.8:
			want = 1   # something else is taking the memory fast: get lighter before the system picks a victim
	if _rss_mb > 0.0 and _total_mb > 0.0:
		var frac: float = _rss_mb / _total_mb * (1.0 if _level == 0 else 1.1)
		if frac > 0.78:
			want = maxi(want, 2)
		elif frac > 0.62:
			want = maxi(want, 1)
	if _slow_s > SLOW_SECS:
		want = maxi(want, 1)
	if _vslow_s > VSLOW_SECS:
		want = maxi(want, 2)
	want = maxi(want, _thermal_want)
	want = maxi(want, _floor_inst)
	if want > _level:
		_calm_t = 0.0
		_set_level(want)
	elif want < _level:
		_calm_t += SAMPLE
		if _calm_t >= (CALM_FROM_HEAVY if _level >= 2 else CALM_FROM_LIGHT):
			_calm_t = 0.0
			_set_level(_level - 1)
	else:
		_calm_t = 0.0


## Reads the phone's heat (status every THERMAL_POLL s, headroom every THERMAL_HEADROOM_POLL s) and turns it into the level the heat asks for.
## Moderate = 1, severe = 2, critical or worse = 3. Headroom (API 30+) can ask earlier than the status. The way back down is the normal calm timer
## of _decide_level (12 / 20 s per step), and the saved settings are never touched (only GuardCaps).
func _thermal_tick() -> void:
	if _th == null:
		return
	_th_t += SAMPLE
	if _th_t < THERMAL_POLL:
		return
	var dt: float = _th_t
	_th_t = 0.0
	_th_head_t += dt
	var old_want: int = _thermal_want
	_th_status = int(_th.call("get_thermal_status"))
	if _th_head_t >= THERMAL_HEADROOM_POLL:
		_th_head_t = 0.0
		_th_head = float(_th.call("get_thermal_headroom"))
	var want: int = 0
	if _th_status >= 4:
		want = 3
	elif _th_status == 3:
		want = 2
	elif _th_status == 2:
		want = 1
	if _th_head >= 0.0:
		var h: float = _th_head + (THERMAL_HEAD_HYST if _thermal_want > 0 else 0.0)   # already throttled by heat: it must cool down clearly first
		if h >= THERMAL_HEAD_L2:
			want = maxi(want, 2)
		elif h >= THERMAL_HEAD_L1:
			want = maxi(want, 1)
	_thermal_want = want
	if _thermal_want != old_want:
		push_warning("CrashGuard: thermal status %d headroom %.2f -> heat asks for level %d" % [_th_status, _th_head, _thermal_want])


func _set_level(lv: int) -> void:
	var old: int = _level
	_level = clampi(lv, 0, 3)
	if _level == old:
		return
	GuardCaps.level = _level
	GuardCaps.caps = LEVEL_CAPS[_level].duplicate()
	push_warning("CrashGuard: level %d -> %d | free %d MB | game %d MB | frame %.0f ms | slow %.1fs" % [old, _level, int(_avail_mb), int(_rss_mb), _ms, _slow_s])
	if _level > old and _thermal_want >= _level:
		_toast("الجوال سخن: خففنا الجرافيك مؤقتاً لتبريده")
	elif _level > old:
		if _level >= 2:
			_toast("ذاكرة الجوال قليلة: نزّلنا الجرافيك مؤقتاً لحماية اللعبة من الإغلاق")
		else:
			_toast("الجوال ضاغط: خففنا الجرافيك شوي عشان اللعبة ما تسكّر")
	elif _level == 0:
		_toast("ثبت الجوال: نرجّع الجرافيك لإعداداتك تدريجياً")
	_reapply(_level < old)


## Applies the graphics again with the new caps. When the caps got TIGHTER the lower values go in at once; when they got LOOSER the picture
## is raised step by step by the settings ramp (the hook plans it).
func _reapply(relaxing: bool) -> void:
	_relaxing = relaxing
	GS.apply_graphics(get_tree())
	_relaxing = false


# ======================================================================== settings ramp
## Runs at the start of GameSettings.apply_graphics. Compares what the player now asks for with what is on screen; a raise bigger than one
## notch is cut into steps (GuardCaps.ramp holds the limit of the step).
func _on_before_apply() -> void:
	if _busy or not GuardCaps.enabled or _applied.is_empty():
		return   # (the first apply of the session has nothing to compare with: the boot settings go through as they are)
	var was_empty: bool = _target.is_empty()
	for key in RAMP_KEYS:
		var want: Variant = GuardCaps.limit_caps_only(key, GS.get_value(key))
		var cur: Variant = _applied.get(key, want)
		if float(want) > float(cur) + 0.0001:
			_target[key] = want
			GuardCaps.ramp[key] = cur   # hold at what is on screen; _advance_ramp() raises it
		else:
			_target.erase(key)
			GuardCaps.ramp.erase(key)
	if _target.is_empty():
		return
	if was_empty and Time.get_ticks_msec() - _last_step_ms >= 350:
		_advance_ramp()   # the first step goes in at once (a small raise is finished here); the timer does the rest
	if not _target.is_empty() and not _relaxing:
		_journal_begin()


## Runs at the end of apply_graphics: remembers what is really applied now.
func _on_after_apply() -> void:
	for key in RAMP_KEYS:
		_applied[key] = GS.eff(key)


## Raises ONE setting by one notch (the first one in RAMP_KEYS that is not at its target yet). false = nothing could be raised (no room).
func _advance_ramp() -> bool:
	for key in RAMP_KEYS:
		if not _target.has(key):
			continue
		var tgt: Variant = _target[key]
		var cur: Variant = GuardCaps.ramp.get(key, tgt)
		var nxt: Variant
		if typeof(tgt) == TYPE_INT:
			nxt = mini(int(tgt), int(cur) + int(NOTCH[key]))
		else:
			# draw distance doubles each step (up to 20 km: fixed 120 m steps would take minutes)
			var step: float = maxf(float(NOTCH[key]), float(cur)) if key == "view_distance" else float(NOTCH[key])
			nxt = minf(float(tgt), float(cur) + step)
		if not _headroom_ok(_step_cost(key, nxt)):
			return false
		if float(nxt) >= float(tgt) - 0.0001:
			_target.erase(key)
			GuardCaps.ramp.erase(key)
		else:
			GuardCaps.ramp[key] = nxt
		_last_step_ms = Time.get_ticks_msec()
		return true
	return false


func _ramp_tick() -> void:
	if _target.is_empty():
		_blocked_s = 0.0
		_blocked_told = false
		return
	_busy = true
	var moved: bool = _advance_ramp()
	if moved:
		_blocked_s = 0.0
		GS.apply_graphics(get_tree())
	else:
		_blocked_s += SAMPLE
		if _blocked_s >= 6.0 and not _blocked_told:
			_blocked_told = true
			_toast("الجوال ما عنده مساحة كافية لرفع كل الإعدادات الحين، نرفعها أول ما تتوفر ذاكرة", true)
			push_warning("CrashGuard: the raise waits for memory (free %d MB, frame %.0f ms)" % [int(_avail_mb), _ms])
	_busy = false


## Is it safe to add `cost_mb` of render memory right now?
func _headroom_ok(cost_mb: float) -> bool:
	if _ms > 130.0 and _alive_t > 8.0:
		return false   # the phone is struggling already: no new load
	_read_mem()
	if _avail_mb < 0.0:
		return true    # memory cannot be read on this device: do not block
	if _level >= 2:
		return false
	return _avail_mb - cost_mb >= MIN_AFTER_STEP_MB and cost_mb <= _avail_mb * 0.4


## Rough memory of the 3D buffers + shadow maps for a combination (MB). Only used to compare a step with the free memory.
func _cost_mb(res_scale: float, msaa: int, shadow_q: int) -> float:
	var sz: Vector2i = DisplayServer.window_get_size()
	var px: float = float(sz.x) * float(sz.y) * res_scale * res_scale
	var samples: float = [1.0, 2.0, 4.0, 8.0][clampi(msaa, 0, 3)]
	var mb: float = px * (12.0 * samples + 16.0) / 1048576.0   # colour + depth per sample, plus the resolve / post buffers
	var atlas: float = float(GS.SHADOW_ATLAS[clampi(shadow_q, 0, 4)])
	mb += atlas * atlas * 2.0 / 1048576.0                        # sun shadow map (16 bit)
	var pos: float = atlas * 0.5 if shadow_q > 0 else 1024.0
	mb += pos * pos * 2.0 / 1048576.0                            # lamp shadow atlas
	return mb


func _step_cost(key: String, nxt: Variant) -> float:
	var rs: float = float(GS.eff("render_scale"))
	var ms: int = int(GS.eff("msaa"))
	var sq: int = int(GS.eff("shadow_quality"))
	var before: float = _cost_mb(rs, ms, sq)
	match key:
		"render_scale":
			rs = float(nxt)
		"msaa":
			ms = int(nxt)
		"shadow_quality":
			sq = int(nxt)
		_:
			return 0.0
	return maxf(_cost_mb(rs, ms, sq) - before, 0.0)


# ======================================================================== journal
func _journal_begin() -> void:
	if _pending:
		return
	var prev: Dictionary = {}
	if not _good.is_empty():
		prev = _good.duplicate()
	else:
		for key in RAMP_KEYS:
			if _applied.has(key):
				prev[key] = _applied[key]
	_prev = prev
	_pending = true
	_save()


func _journal_tick() -> void:
	var calm: bool = _level == 0 and _target.is_empty() and _ms < 60.0 and not _paused_flag and _settle_t <= 0.0
	if calm:
		_stable_t += SAMPLE
	else:
		_stable_t = 0.0
		return
	if _pending and _stable_t >= STABLE_PENDING_S:
		_pending = false
		_prev = {}
		_save()
	if not _pending and _stable_t >= STABLE_GOOD_S:
		var snap: Dictionary = _snapshot()
		if snap.hash() != _good.hash():
			_good = snap
			_save()
	if _stable_t >= STABLE_FORGIVE_S and (_crashes > 0 or _floor_inst > 0):
		_crashes = 0
		_floor_inst = 0
		_floor = 0
		_save()
		push_warning("CrashGuard: stable for %d s -> the careful mode of the past crash is over" % int(STABLE_FORGIVE_S))


# ======================================================================== messages
func _loading_active() -> bool:
	for n in get_tree().get_nodes_in_group("loading_screen"):
		if n.get("active") == true:
			return true
	return false


func _scene_tick() -> void:
	var cs: Node = get_tree().current_scene
	if cs == null or cs.scene_file_path == "res://boot/Boot.tscn":
		return
	_scene_t += SAMPLE
	if _notice != "" and _scene_t >= 6.0:
		var text: String = ""
		match _notice:
			"revert":
				text = "اللعبة سكّرت بعد رفع الإعدادات، رجّعنا لك آخر إعدادات ثابتة. ارفعها بالتدريج."
			"crash":
				text = "اللعبة سكّرت المرة الماضية، شغّلنا وضع الحماية مؤقتاً وبنرجّع الجرافيك لما يثبت الجوال."
			"bg":
				text = "الجوال سكّر اللعبة وهي بالخلفية (ذاكرة قليلة)، فبدأنا بجرافيك أخف شوي."
			"safe":
				text = "اللعبة سكّرت أكثر من مرة، رجّعنا الجرافيك على «منخفض». تقدر ترفعه من الإعدادات."
		_notice = ""
		if text != "":
			_toast(text, true)


func _toast(text: String, force: bool = false) -> void:
	if _toast_cool > 0.0 and not force:
		return
	_toast_cool = 20.0
	if _layer == null:
		_layer = CanvasLayer.new()
		_layer.layer = 127
		add_child(_layer)
		_label = Label.new()
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var font := SystemFont.new()   # the same Arabic fonts the loading screen uses
		font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial"])
		font.font_weight = 700
		_label.add_theme_font_override("font", font)
		_label.add_theme_font_size_override("font_size", 22)
		_label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.6))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.0, 0.0, 0.0, 0.74)
		sb.set_corner_radius_all(14)
		sb.content_margin_left = 18.0
		sb.content_margin_right = 18.0
		sb.content_margin_top = 10.0
		sb.content_margin_bottom = 10.0
		_label.add_theme_stylebox_override("normal", sb)
		_layer.add_child(_label)
		_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 80)
		_label.offset_top = 16.0
	_label.text = text
	_label.modulate.a = 1.0
	_label.visible = true
	_toast_left = 5.0


# ======================================================================== readings
func _read_mem() -> void:
	if not _no_proc:
		var f: FileAccess = FileAccess.open("/proc/meminfo", FileAccess.READ)
		if f == null:
			_no_proc = true
		else:
			var got: int = 0
			var tot: float = -1.0
			var av: float = -1.0
			while not f.eof_reached() and got < 2:
				var line: String = f.get_line()
				if line.begins_with("MemTotal:"):
					tot = _kb(line)
					got += 1
				elif line.begins_with("MemAvailable:"):
					av = _kb(line)
					got += 1
			f.close()
			if tot > 0.0 and av >= 0.0:
				_total_mb = tot / 1024.0
				_avail_mb = av / 1024.0
				return
			_no_proc = true
	var mi: Dictionary = OS.get_memory_info()
	var phys: int = int(mi.get("physical", -1))
	var avl: int = int(mi.get("available", -1))
	if phys > 0 and avl >= 0:
		_total_mb = float(phys) / 1048576.0
		_avail_mb = float(avl) / 1048576.0


func _read_rss() -> void:
	if _no_proc:
		return
	var f: FileAccess = FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return
	while not f.eof_reached():
		var line: String = f.get_line()
		if line.begins_with("VmRSS:"):
			_rss_mb = _kb(line) / 1024.0
			break
	f.close()


func _kb(line: String) -> float:
	var parts: PackedStringArray = line.split(" ", false)
	if parts.size() < 2:
		return -1.0
	return float(parts[1])
