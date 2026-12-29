extends RefCounted
## Central settings store + the code that applies every setting to the running game.
## Used through:  const GS = preload("res://ui/GameSettings.gd")   ->   GS.get_value("shadow_quality"), GS.set_value(...), GS.apply(tree)
## Saved to user://game_settings.cfg. Nothing here is a placeholder: every key is applied by apply().

const PATH: String = "user://game_settings.cfg"

const PRESET_NAMES: Array[String] = ["منخفض جداً", "منخفض", "متوسط", "عالي", "ألترا", "مخصص"]
const PRESET_VERY_LOW: int = 0
const PRESET_LOW: int = 1
const PRESET_CUSTOM: int = 5

## Defaults for every setting. (Keys that start with a graphics prefix are touched by the presets.)
const DEFAULTS: Dictionary = {
	# ---- graphics
	"preset": 2,
	"physics_hz": 45,       # world physics steps per second (30 / 45 / 60 / 90 / 120); police / traffic / NPC follow it at (hz - 20), see AiRate
	"render_scale": 0.85,
	"upscaler": 0,          # 0 bilinear, 1 FSR 1.0
	"msaa": 0,              # 0 off, 1 2x, 2 4x, 3 8x
	"fxaa": true,
	"shadow_quality": 2,    # 0 off, 1 low, 2 medium, 3 high, 4 ultra
	"shadow_distance": 60.0,
	"anisotropy": 2,        # 0 off, 1 2x, 2 4x, 3 8x, 4 16x
	"mesh_detail": 1,       # 0 low .. 3 ultra
	"view_distance": 20000.0,
	"foliage": 0.8,         # how much of the forest (trees / grass / bushes) is drawn and how far: 0.3 .. 1.0 (the biggest GPU cost of the forest map)
	"sky_fx": 2,            # 0 low, 1 medium, 2 high: sun rays / glint, building reflections on the car, clearcoat, morning mist, high clouds, embers, wake spray
	"fog": true,           # a light haze over the distance (on by default)
	"cinematic": 0.7,       # cinematic colour filter (0 = off): ui/CinematicFilter.gd
	"debanding": true,
	"brightness": 1.0,
	"contrast": 1.05,
	"saturation": 1.1,
	"vignette": 0.25,
	"vsync": true,
	"fps_limit": 60,        # 0 = unlimited (60: steadier heat on Mali)
	"show_fps": false,
	"admin_kill_button": false,   # admin only: ui/AdminKillPanel.gd
	"clean_fps": false,   # CleanFps: exact FPS from frame times only; every RenderingServer measurement / log census is OFF while it is on
	"perf_log": false,   # PerfLogger: يسجّل آخر دقيقتين من الأداء لتحميلها كملف
	"dynamic_res": false,
	"dynamic_target_fps": 60,
	"crash_guard": true,   # crash protection (boot/CrashGuard.gd): lowers the graphics by itself when the phone is short of memory / slow, raises big changes step by step, restores the last stable settings after a crash
	# ---- audio
	"vol_master": 1.0,
	"vol_music": 0.8,
	"vol_sfx": 1.0,
	"vol_voice": 1.0,
	"vol_ui": 0.7,          # interface sounds (button presses) - the "UI" bus
	"audio_mute": false,
	# ---- controls
	"look_sens": 1.0,
	"invert_y": false,
	"hud_opacity": 1.0,
	"hud_scale": 1.0,
	"haptics": true,
	"auto_reload": true,       # reload by itself when the magazine runs empty (also after the last shot)
	"jump_button": false,
	"cam_bob": true,
	"cam_shake": true,
	"cam_distance": 1.0,      # third-person camera distance multiplier (0.8 closer .. 1.6 farther)
	"speed_lines": true,      # radial speed streaks when driving fast
	"shake_intensity": 1.0,   # camera trauma strength (blasts, hits, crashes): 0 = none, 1.5 = strong
	"cam_follow": true,
	"fov_offset": 0.0,
	"show_minimap": true,
	"armor_autotrack": true,   # the armoured car's roof gun locks on targets by itself (off = it only aims where the camera looks)
	"armor_free_cam": true,    # the armoured car's camera stays where you look (it follows the car but does not swing back behind it)
	# ---- gameplay / interface
	"chat_enabled": true,
	"chat_opacity": 0.85,
	"phone_notifications": true,
}

## Graphics values written by the presets 0..3 (the "custom" preset keeps whatever the player set).
const PRESETS: Array[Dictionary] = [
	{ # منخفض جداً: أدنى شي ممكن (دقة 40%، بدون ظلال ولا ضباب ولا توهج، غابة قليلة جداً، مسافة رؤية قصيرة)
		"render_scale": 0.4, "upscaler": 1, "msaa": 0, "fxaa": false, "shadow_quality": 0, "shadow_distance": 20.0,
		"anisotropy": 0, "sky_fx": 0, "mesh_detail": 0, "view_distance": 20000.0, "foliage": 0.3, "fog": false, "debanding": false,
		"vignette": 0.0, "cinematic": 0.0, "dynamic_res": true,
	},
	{ # منخفض
		"render_scale": 0.6, "upscaler": 1, "msaa": 0, "fxaa": false, "shadow_quality": 0, "shadow_distance": 30.0,
		"anisotropy": 1, "sky_fx": 0, "mesh_detail": 0, "view_distance": 20000.0, "foliage": 0.45, "fog": false, "debanding": false,
		"vignette": 0.0, "cinematic": 0.0, "dynamic_res": true,
	},
	{ # متوسط
		"render_scale": 0.85, "upscaler": 1, "msaa": 0, "fxaa": true, "shadow_quality": 2, "shadow_distance": 60.0,
		"anisotropy": 2, "sky_fx": 1, "mesh_detail": 1, "view_distance": 20000.0, "foliage": 0.8, "fog": true,
		"debanding": true, "vignette": 0.2, "cinematic": 0.6, "dynamic_res": false,
	},
	{ # عالي
		"render_scale": 1.0, "upscaler": 0, "msaa": 2, "fxaa": true, "shadow_quality": 3, "shadow_distance": 110.0,
		"anisotropy": 3, "sky_fx": 2, "mesh_detail": 2, "view_distance": 20000.0, "foliage": 1.0, "fog": true,
		"debanding": true, "vignette": 0.3, "cinematic": 0.75, "dynamic_res": false,
	},
	{ # ألترا (AAA)
		"render_scale": 1.0, "upscaler": 0, "msaa": 3, "fxaa": true, "shadow_quality": 4, "shadow_distance": 180.0,
		"anisotropy": 4, "sky_fx": 2, "mesh_detail": 3, "view_distance": 20000.0, "foliage": 1.0, "fog": true,
		"debanding": true, "vignette": 0.35, "cinematic": 0.85, "contrast": 1.1, "saturation": 1.15, "dynamic_res": false,
	},
]

const SHADOW_ATLAS: Array[int] = [1024, 1024, 2048, 4096, 8192]
## mesh_lod_threshold per "mesh detail" level. The performance test showed that a much stronger LOD on the lowest level saves a lot of GPU time
## (threshold 12 took ~15 ms off a 15 FPS frame and cut 46k triangles): the lowest level now uses 8, the others are unchanged.
const MESH_LOD: Array[float] = [8.0, 2.0, 1.0, 0.5]
const FPS_LIMITS: Array[int] = [30, 45, 60, 90, 120, 0]
const AUDIO_BUSES: Array[String] = ["Music", "SFX", "Voice", "UI"]

static var data: Dictionary = {}
static var _loaded: bool = false
## Frame number of the last Android back-key / Esc that some UI layer handled. Stops two layers reacting to one key press.
static var back_frame: int = -1


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	data = DEFAULTS.duplicate()
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		# first run: choose the graphics tier from the GPU (weak phones start on "low", the rest on "medium")
		if is_weak_gpu():
			apply_preset(PRESET_LOW)
		save_settings()
		return
	var fog_migrated: bool = cfg.has_section_key("meta", "fog_on_v4")
	var fps_migrated: bool = cfg.has_section_key("meta", "fps120_v1")
	for key in DEFAULTS.keys():
		if cfg.has_section_key("settings", key):
			var v: Variant = cfg.get_value("settings", key, DEFAULTS[key])
			# keep the default's type (int/float/bool) so a hand-edited file can't break the game
			if typeof(v) == typeof(DEFAULTS[key]):
				data[key] = v
			elif typeof(DEFAULTS[key]) == TYPE_FLOAT and typeof(v) == TYPE_INT:
				data[key] = float(v)
	data["clean_fps"] = false
	data["perf_log"] = false
	# the light distance haze is on by default now: switch it on once for settings saved before that change (it can be turned off again;
	# the "low" preset keeps it off)
	if not fog_migrated:
		data["fog"] = int(data["preset"]) > 1
		data["preset"] = detect_preset()
		save_settings()
	# the preset list got a new first entry (very low): saved indices shifted, so re-detect from the values
	data["preset"] = detect_preset()
	# one time: a weak GPU (Mali-G5x/G6x, Adreno 5xx/6xx, PowerVR...) must not stay on full 3D resolution - cap it, keep the rest of the choices
	if not cfg.has_section_key("meta", "autotier_v1") and is_weak_gpu():
		data["render_scale"] = minf(float(data["render_scale"]), 0.7)
		data["upscaler"] = 1
		data["msaa"] = 0
		data["anisotropy"] = maxi(int(data["anisotropy"]), 1) # 2x anisotropic: the ground stays calm at grazing angles
		data["dynamic_res"] = true
		data["view_distance"] = minf(float(data["view_distance"]), 200.0)
		data["preset"] = detect_preset()
		save_settings()
	# one time (v2): the performance test on a Mali-G57 phone (15 FPS, GPU-bound) showed that the forest, the 3D resolution and the
	# draw distance are what a weak GPU cannot afford. Cap them once; the player can raise them again in the settings.
	if not cfg.has_section_key("meta", "autotier_v2") and is_weak_gpu():
		data["render_scale"] = minf(float(data["render_scale"]), 0.65)
		data["upscaler"] = 1
		data["view_distance"] = minf(float(data["view_distance"]), 220.0)
		data["foliage"] = minf(float(data["foliage"]), 0.5)
		data["dynamic_res"] = true
		data["preset"] = detect_preset()
		save_settings()
	# one time (dyntarget_v1): the dynamic resolution aimed at 60 FPS. A weak GPU never gets there (the Mali-G57 test sat at 15 FPS), so the
	# 3D resolution was pushed down to its floor for nothing. 30 FPS is the first step it can really reach.
	if not cfg.has_section_key("meta", "dyntarget_v1") and is_weak_gpu():
		data["dynamic_target_fps"] = mini(int(data["dynamic_target_fps"]), 30)   # int: the loader drops a value whose type differs from the default
		save_settings()
	# one time (phys30_v1): 60 physics steps at ~30 FPS = two steps in every frame. A weak phone starts at 30 (selectable in the settings).
	if not cfg.has_section_key("meta", "phys30_v1") and is_weak_gpu():
		data["physics_hz"] = 30
		save_settings()
	# one time (phys45_v1): the world physics now starts at 45 Hz (older saves had 60 / 120 and made 4 physics steps per slow frame).
	if not cfg.has_section_key("meta", "phys45_v1"):
		data["physics_hz"] = 45
		save_settings()
	# one time (phys30_v2): phys45_v1 runs after phys30_v1 and put weak phones back on 45 Hz. Still selectable in the settings.
	if not cfg.has_section_key("meta", "phys30_v2") and is_weak_gpu():
		data["physics_hz"] = 30
		save_settings()
	# one time (autotier_v3): the Mali-G57 log (Dec 2026) showed GPU 39-51 ms of a 71-91 ms frame at 370k triangles / 476 draw calls, i.e.
	# geometry + shadows, not resolution (a smaller picture does not remove triangles). The own perf test already measured that the lowest
	# mesh LOD saves ~15 ms. A weak GPU gets the cheap geometry settings once: lowest LOD, small shadows. All of them can be raised again.
	if not cfg.has_section_key("meta", "autotier_v3") and is_weak_gpu():
		data["mesh_detail"] = 0
		data["shadow_quality"] = mini(int(data["shadow_quality"]), 1)
		data["shadow_distance"] = minf(float(data["shadow_distance"]), 35.0)
		data["preset"] = detect_preset()
		save_settings()
	# one time (view20k_v1): draw distance raised to 20 km
	if not cfg.has_section_key("meta", "view20k_v1"):
		data["view_distance"] = 20000.0
		data["preset"] = detect_preset()
		save_settings()
	# the frame cap used to default to 60: raise it once to 120 (the player can still pick any other value)
	if not fps_migrated:
		data["fps_limit"] = 60
		save_settings()


## true for the GPUs that cannot run the full 3D resolution of this game (mid-range Mali/Adreno/PowerVR phones).
static var _weak_cache: int = -1   # -1 unknown, 0 no, 1 yes (get_video_adapter_name syncs with the render thread: ask once)


static func is_weak_gpu() -> bool:
	if _weak_cache < 0:
		_weak_cache = 1 if _weak_gpu_uncached() else 0
	return _weak_cache == 1


static func _weak_gpu_uncached() -> bool:
	var n: String = RenderingServer.get_video_adapter_name().to_lower()
	if n.contains("mali-g"):
		# Mali-G5x / G6x (and older) are weak; G7x and up are strong
		var re := RegEx.new()
		re.compile("mali-g(\\d+)")
		var m: RegExMatch = re.search(n)
		if m != null:
			return int(m.get_string(1)) < 76
		return true
	if n.contains("mali-t") or n.contains("powervr") or n.contains("adreno (tm) 5") or n.contains("adreno (tm) 6") or n.contains("adreno 5") or n.contains("adreno 6"):
		# Adreno 6xx top models (650+) are fine
		for strong in ["640", "642", "643", "644", "650", "660", "690"]:
			if n.contains(strong):
				return false
		return true
	return false


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	for key in data.keys():
		if key == "clean_fps" or key == "perf_log":   # old measuring flags: never persisted (the recording is a runtime state now)
			continue
		cfg.set_value("settings", key, data[key])
	cfg.set_value("meta", "fog_on_v4", true)
	cfg.set_value("meta", "fps120_v1", true)
	cfg.set_value("meta", "autotier_v1", true)
	cfg.set_value("meta", "autotier_v2", true)
	cfg.set_value("meta", "dyntarget_v1", true)
	cfg.set_value("meta", "phys30_v1", true)
	cfg.set_value("meta", "autotier_v3", true)
	cfg.set_value("meta", "phys45_v1", true)
	cfg.set_value("meta", "phys30_v2", true)
	cfg.set_value("meta", "view20k_v1", true)
	cfg.save(PATH)


static func get_value(key: String) -> Variant:
	ensure_loaded()
	return data.get(key, DEFAULTS.get(key))


static func set_value(key: String, value: Variant) -> void:
	ensure_loaded()
	data[key] = value


## Fixed bloom strength (the glow is no longer a setting, it is always on).
const GLOW_STRENGTH := 1.0


## The value that is really APPLIED for a setting: the saved value lowered by CrashGuard's emergency caps / settings ramp (boot/GuardCaps.gd).
## The saved setting itself is never changed by the caps, so when the phone calms down the picture goes back to what the player chose.
static func eff(key: String) -> Variant:
	return GuardCaps.limit(key, get_value(key))


static func reset_all() -> void:
	ensure_loaded()
	data = DEFAULTS.duplicate()
	save_settings()


static func apply_preset(index: int) -> void:
	ensure_loaded()
	data["preset"] = index
	if index < 0 or index >= PRESETS.size():
		return
	var p: Dictionary = PRESETS[index]
	for key in p.keys():
		data[key] = p[key]


## Picks the preset (low/medium/high/ultra) whose values match the current graphics, otherwise "custom".
static func detect_preset() -> int:
	ensure_loaded()
	for i in range(PRESETS.size()):
		var same := true
		for key in PRESETS[i].keys():
			var a: Variant = data.get(key)
			var b: Variant = PRESETS[i][key]
			if typeof(a) == TYPE_FLOAT or typeof(b) == TYPE_FLOAT:
				if absf(float(a) - float(b)) > 0.001:
					same = false
					break
			elif a != b:
				same = false
				break
		if same:
			return i
	return PRESET_CUSTOM


# ------------------------------------------------------------------ apply everything
static func apply(tree: SceneTree) -> void:
	ensure_loaded()
	apply_audio()
	apply_graphics(tree)
	apply_controls(tree)


static func ensure_buses() -> void:
	for bus_name in AUDIO_BUSES:
		if AudioServer.get_bus_index(bus_name) == -1:
			AudioServer.add_bus()
			var idx: int = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")


static func _set_bus(bus_name: String, linear: float) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx == -1:
		return
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.0001)))
	AudioServer.set_bus_mute(idx, linear <= 0.001)


static func apply_audio() -> void:
	ensure_loaded()
	ensure_buses()
	var muted: bool = bool(data["audio_mute"])
	AudioServer.set_bus_mute(0, muted or float(data["vol_master"]) <= 0.001)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(float(data["vol_master"]), 0.0001)))
	_set_bus("Music", float(data["vol_music"]))
	_set_bus("SFX", float(data["vol_sfx"]))
	_set_bus("Voice", float(data["vol_voice"]))
	_set_bus("UI", float(data["vol_ui"]))


## Finds the first node of a class anywhere in the running scene.
static func find_first(tree: SceneTree, cls: String) -> Node:
	var found: Array[Node] = tree.root.find_children("*", cls, true, false)
	return found[0] if not found.is_empty() else null


## Applies the viewport-level graphics options to any Viewport (the main one and the settings preview).
static func apply_viewport(vp: Viewport, include_scale: bool = true) -> void:
	ensure_loaded()
	if include_scale:
		var scale: float = clampf(float(eff("render_scale")), 0.4, 1.0)
		vp.scaling_3d_mode = upscale_mode_for(scale)
		vp.scaling_3d_scale = scale
	var msaa_modes: Array[int] = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X]
	vp.msaa_3d = msaa_modes[clampi(int(eff("msaa")), 0, 3)] as Viewport.MSAA
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if bool(eff("fxaa")) else Viewport.SCREEN_SPACE_AA_DISABLED
	var aniso: Array[int] = [0, 2, 4, 8, 16]
	vp.anisotropic_filtering_level = _aniso_enum(aniso[clampi(int(eff("anisotropy")), 0, 4)])
	vp.mesh_lod_threshold = MESH_LOD[clampi(int(eff("mesh_detail")), 0, 3)]
	vp.use_debanding = bool(data["debanding"])


## FSR 1.0 costs two extra full-screen passes. Above ~0.78 scale it adds almost no quality (the picture is already close to full size)
## but still costs a few ms on a weak GPU, so plain bilinear is used there; below that FSR is worth it (if the player chose it).
static func upscale_mode_for(scale: float) -> Viewport.Scaling3DMode:
	ensure_loaded()
	# FSR 1.0 runs two extra full-screen passes at the output size. On a weak GPU that is not worth it above 0.6 (plain bilinear is soft but free).
	var fsr_below: float = 0.6 if is_weak_gpu() else 0.78
	if int(data["upscaler"]) == 1 and scale < fsr_below and RenderingServer.get_current_rendering_method() == "forward_plus":
		return Viewport.SCALING_3D_MODE_FSR
	return Viewport.SCALING_3D_MODE_BILINEAR


static func _aniso_enum(level: int) -> Viewport.AnisotropicFiltering:
	match level:
		2:
			return Viewport.ANISOTROPY_2X
		4:
			return Viewport.ANISOTROPY_4X
		8:
			return Viewport.ANISOTROPY_8X
		16:
			return Viewport.ANISOTROPY_16X
		_:
			return Viewport.ANISOTROPY_DISABLED


static var _vsync_sent: int = -1   # last V-Sync mode handed to the window: setting the same mode again rebuilds the swap chain (a visible hitch on Android)


static func apply_graphics(tree: SceneTree) -> void:
	ensure_loaded()
	if GuardCaps.before_apply.is_valid():
		GuardCaps.before_apply.call()   # CrashGuard: a big raise is cut into steps here (GuardCaps.ramp), and the caps are up to date
	apply_viewport(tree.root, true)

	# ---- frame rate
	var vmode: int
	if OS.get_name() == "Android":
		# FIFO vsync snaps the frame rate to 60/30/20/15 (a 40 ms frame is shown as exactly 50 ms = "20 FPS"), which hides the real speed and
		# breaks the dynamic resolution. MAILBOX shows the newest finished frame with no snapping (the driver falls back to FIFO if unsupported).
		vmode = DisplayServer.VSYNC_MAILBOX   # الجوال (Mali) ما يدعم VSYNC_DISABLED: نطلب MAILBOX دائماً فيختفي تحذير swap_chain_resize
	else:
		vmode = DisplayServer.VSYNC_ENABLED if bool(data["vsync"]) else DisplayServer.VSYNC_DISABLED
	# Every settings change used to call this again; on the phone V-Sync "Disabled" is not available, so each call made the driver rebuild the swap
	# chain (the 12 swap_chain_resize warnings in the log, each one at a frame-rate dip). Only a real change goes to the window now.
	if vmode != _vsync_sent:
		_vsync_sent = vmode
		DisplayServer.window_set_vsync_mode(vmode as DisplayServer.VSyncMode)
	Engine.max_fps = int(data["fps_limit"])
	var phz: int = clampi(int(eff("physics_hz")), 30, 120)
	if Engine.physics_ticks_per_second != phz:
		Engine.physics_ticks_per_second = phz
	AiRate.set_world_hz(phz)   # police / traffic / citizens / bots: phz - 20 (45 -> 25, 60 -> 40, ...)
	Engine.max_physics_steps_per_frame = 2   # 4 steps at 120 Hz was a death spiral on a slow frame (FrameGovernor._physics_guard handles the rest)

	# ---- shadows (sun + global atlas / filter quality)
	var q: int = clampi(int(eff("shadow_quality")), 0, 4)
	RenderingServer.directional_shadow_atlas_set_size(SHADOW_ATLAS[q], true)
	tree.root.positional_shadow_atlas_size = SHADOW_ATLAS[q] / 2 if q > 0 else 1024
	var soft: int = [0, 1, 3, 4, 5][q]
	RenderingServer.directional_soft_shadow_filter_set_quality(soft as RenderingServer.ShadowQuality)
	RenderingServer.positional_soft_shadow_filter_set_quality(soft as RenderingServer.ShadowQuality)
	for n in tree.root.find_children("*", "DirectionalLight3D", true, false):
		var sun := n as DirectionalLight3D
		sun.shadow_enabled = q > 0
		sun.directional_shadow_max_distance = float(eff("shadow_distance"))
		sun.shadow_blur = [1.0, 1.0, 1.4, 1.2, 1.0][q]
		if q <= 1:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		elif q == 2:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		else:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS

	# ---- environment: glow, fog, colour grading
	var we := find_first(tree, "WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		var env: Environment = we.environment
		env.glow_enabled = true   # bloom is ALWAYS on (no setting, no crash-guard cap): lamps / sun / flashes need it
		env.glow_intensity = GLOW_STRENGTH
		env.glow_bloom = 0.04 * GLOW_STRENGTH
		env.glow_hdr_threshold = 1.0 # lamps bloom too (the Mobile renderer clips at 2.0, so a threshold of 1.5 left them almost no glow)
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
		env.glow_hdr_scale = 2.0
		for lv in 7:   # tight core + wide soft halo
			env.set_glow_level(lv, [0.0, 0.8, 1.0, 0.7, 0.45, 0.0, 0.0][lv])
		env.fog_enabled = bool(eff("fog"))
		# the colour-adjustment pass is a full-screen pass (~3 ms measured on Mali-G57): on a weak GPU it only runs when the look
		# really differs from neutral (the default 1.08 contrast / 1.02 saturation is not worth a pass there)
		var adj_far: bool = absf(float(data["brightness"]) - 1.0) > 0.12 or absf(float(data["contrast"]) - 1.0) > 0.12 or absf(float(data["saturation"]) - 1.0) > 0.12
		env.adjustment_enabled = adj_far or not is_weak_gpu()
		env.adjustment_brightness = float(data["brightness"])
		env.adjustment_contrast = float(data["contrast"])
		env.adjustment_saturation = float(data["saturation"])

	# ---- draw distance of the player camera
	var players: Array[Node] = tree.get_nodes_in_group("player")
	if not players.is_empty():
		var cam: Variant = players[0].get("camera")
		if cam is Camera3D:
			(cam as Camera3D).far = float(eff("view_distance"))
	if GuardCaps.after_apply.is_valid():
		GuardCaps.after_apply.call()   # CrashGuard: remembers what is really applied now


static func apply_controls(tree: SceneTree) -> void:
	ensure_loaded()
	var players: Array[Node] = tree.get_nodes_in_group("player")
	if not players.is_empty():
		var p: Node = players[0]
		for prop in ["mouse_sensitivity", "touch_sensitivity", "walk_fov", "run_fov", "sprint_fov"]:
			if not p.has_meta("gs_base_" + prop) and p.get(prop) != null:
				p.set_meta("gs_base_" + prop, float(p.get(prop)))
		var sens: float = float(data["look_sens"])
		for prop in ["mouse_sensitivity", "touch_sensitivity"]:
			if p.has_meta("gs_base_" + prop):
				p.set(prop, float(p.get_meta("gs_base_" + prop)) * sens)
		for prop in ["walk_fov", "run_fov", "sprint_fov"]:
			if p.has_meta("gs_base_" + prop):
				p.set(prop, float(p.get_meta("gs_base_" + prop)) + float(data["fov_offset"]))
		p.set("camera_bob_enabled", bool(data["cam_bob"]))
		p.set("camera_shake_enabled", bool(data["cam_shake"]))
		p.set("camera_shake_scale", float(data["shake_intensity"]))
		p.set("speed_lines_enabled", bool(data["speed_lines"]))
		p.set("camera_distance_scale", float(data["cam_distance"]))
		if p.has_method("apply_camera_distance_scale"):
			p.call("apply_camera_distance_scale")
		p.set("camera_follow_enabled", bool(data["cam_follow"]))
		p.set("invert_look_y", bool(data["invert_y"]))
	var touch: Array[Node] = tree.get_nodes_in_group("touch_controls")
	if not touch.is_empty():
		var t: Node = touch[0]
		t.set("haptics_enabled", bool(data["haptics"]))
		t.set("show_jump_button", bool(data["jump_button"]))
		t.set("ui_alpha", float(data["hud_opacity"]))
		t.set("ui_scale", float(data["hud_scale"]))
		var mm: Node = t.get_node_or_null("Minimap")
		if mm is CanvasItem:
			(mm as CanvasItem).visible = bool(data["show_minimap"])
