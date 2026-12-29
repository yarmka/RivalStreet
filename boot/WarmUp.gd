extends RefCounted
## "Load everything BEFORE the map opens" so nothing hitches during play.
## MainMenu calls  await WarmUp.run(self, report)  while the loading screen is still up (after the map and the player are built).
## Everything that used to be created the first time it was needed (first explosion, first shot, first window crack, first death screen,
## first sound, first car model on screen) is created / drawn once here instead:
##   1) every sound file (res://audio/**) and every UI icon (res://ui/icons/**) is loaded and kept in memory
##   2) the shot / hit / blood / spark / muzzle effects are spawned once in a tiny hidden viewport far below the map (the GPU builds their shaders now)
##   3) glass: the crack pictures are drawn and the shatter particles + crack quad + shard material are rendered once
##   4) the full-screen shaders (death grey, damage vignette, camera blur, drone vision / jam, cinematic filter) are drawn once
##   5) every car, the drone, the player skins and the citizens are instanced once in the hidden viewport (their materials / textures reach the GPU)
##   6) footstep sounds and the weapon sounds are built (as many as the time cap allows; the rest continues in the background like before)
## The rocket / explosion / weapon models warm-up lives in WeaponController._warm_all (it needs the running player): MainMenu waits for it too.
## report is a Callable(progress 0..1, text). It only runs once per game session (second map entry returns at once).
##
## ONE STEP AT A TIME: every step here (one file, one effect, one shader, one model, one car, one cop, one footstep) runs alone, and then
## the same pause (LoadConfig.pace) passes before the next step starts. Nothing is requested in a batch and nothing is built in the same frame as
## something else, so the phone never has two loads at once and the work is spread evenly over the whole loading time.

const GameSfx = preload("res://audio/GameSfx.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const MeshBank = preload("res://boot/MeshBank.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const BloodStains = preload("res://world/BloodStains.gd")
const FootstepSfx = preload("res://audio/FootstepSfx.gd")
const Prefetch = preload("res://boot/Prefetch.gd")
const LProf = preload("res://boot/LoadProfiler.gd")
const LoadConfig = preload("res://boot/LoadConfig.gd")

const WARM_POS := Vector3(0.0, -700.0, 0.0)   # far under the map (ExplosionFx uses -500)
const FOOTSTEP_CAP_MS := 600000                 # everything is built on the loading screen (no background leftovers); the loop ends by itself when done
const TRAFFIC_WARM_COUNT: int = 18              # traffic cars built on the loading screen (= max_active)
const LATER_SOUND_PARTS: Array[String] = []   # armored turret / drone only: loaded in the background after the map opened
const SKIP_SOUND_PARTS: Array[String] = ["/music/"]                      # the menu music is already loaded by the menu

static var _lap_t: int = 0
static var _later_sounds: Array = []


## Logs how long each stage of the loading took (in the log: "[WARM] stage ..."): read it to see what is still slow.
static func _lap(name: String) -> void:
	var now: int = Time.get_ticks_msec()
	if _lap_t > 0:
		push_warning("[WARM] stage %s: %d ms" % [name, now - _lap_t])
		LProf.record("warm-up: " + name, now - _lap_t)
	_lap_t = now


## Sounds that only a rare feature needs are loaded one per frame after the map opened (no loading-screen time, no stutter).
static func _bg_sounds(host: Node, files: Array) -> void:
	for p in files:
		if not is_instance_valid(host) or not host.is_inside_tree():
			return
		if ResourceLoader.exists(String(p)):
			var r: Resource = ResourceLoader.load(String(p))
			if r != null:
				_hold.append(r)
		await host.get_tree().process_frame
		await host.get_tree().process_frame

const SOUND_DIRS: Array[String] = ["res://audio/"]
const SOUND_EXT: Array[String] = ["ogg", "wav", "mp3"]
const ICON_DIRS: Array[String] = ["res://ui/icons/"]
const ICON_EXT: Array[String] = ["png", "jpg", "jpeg", "webp", "svg"]

## Full-screen 2D shaders (drawn once so they are compiled).
const SHADERS_2D: Array[String] = [
	"res://ui/damage_vignette.gdshader",
	"res://ui/death_grayscale.gdshader",
	"res://ui/camera_transition_blur.gdshader",
	"res://ui/drone_vision.gdshader",
	"res://ui/drone_jam.gdshader",
	"res://ui/cinematic_filter.gdshader",
	"res://ui/speed_lines.gdshader",
]

## 3D models drawn once (cars, drone, player skins, citizens).
const MODELS: Array[String] = [
	"res://vehicles/drone/fpv_drone.glb",
	"res://assets/weapons/beretta.glb",
	"res://assets/weapons/benelli_m4.glb",
	"res://assets/weapons/uzi.glb",
	"res://assets/weapons/akm.glb",
]
## مجسمات المدينة فقط (مواطنين + سيارات مرور): تُجهَّز فقط عند لعب المدينة.
const CITY_MODELS: Array[String] = [
	"res://assets/npc/npc_01.glb",
	"res://assets/npc/npc_02.glb",
	"res://assets/npc/npc_03.glb",
	"res://assets/npc/npc_04.glb",
]
const TRAFFIC_MODELS: Array[String] = ["compact", "coupe", "hatchback", "minivan", "offroad", "pickup", "sedan", "sport", "suv", "wagon"]

static var _hold: Array = []     # everything loaded here stays referenced (the resource cache forgets what nobody holds)
static var _hold_city: Array = []   # city-only models (citizens, traffic): released when a non-city map opens
static var done := false
static var _city_done := false


## City only: the traffic cars are built NOW (one per frame) and parked under the map, so TrafficManager never has to build a model while
## the game runs (that was the sudden spikes). The time is capped; whatever is missing is built later by TrafficManager's own idle fill.
const TRAFFIC_WARM_CAP_MS: int = 600000   # كانت 20 ثانية. الباقي يبنيه TrafficManager._idle_fill بالخلفية

static func _warm_traffic(host: Node, report: Callable) -> void:
	if not is_instance_valid(host) or not host.is_inside_tree() or _locked("traffic"):
		return
	var mgr: Node = host.get_tree().get_first_node_in_group("traffic_manager")
	if mgr == null:
		return
	if mgr.get("_map") == null:
		mgr.call("_check_map")
	var t0: int = Time.get_ticks_msec()
	var n: int = 0
	var want_n: int = TRAFFIC_WARM_COUNT if not LoadConfig.fast() else mini(TRAFFIC_WARM_COUNT, LoadConfig.TRAFFIC_LOADING_COUNT)
	while n < want_n and Time.get_ticks_msec() - t0 < TRAFFIC_WARM_CAP_MS and bool(mgr.call("prewarm_one")):
		n += 1
		_say(report, 0.95 + 0.04 * minf(float(n) / float(TRAFFIC_WARM_COUNT), 1.0), "تجهيز السيارات %d" % n)
		await LoadConfig.pace(host, true)
	push_warning("[WARM] traffic: %d cars parked in %d ms" % [n, Time.get_ticks_msec() - t0])


## LOAD: ملف واحد في كل مرة بالخلفية (نفس طابور Prefetch: ما فيه ملفين مع بعض، وبينهم وقفة ثابتة). يتقدم على السيارات/الهليكوبتر في الطابور.
static func _bg_load(host: Node, files: Array) -> void:
	if not is_instance_valid(host) or not host.is_inside_tree():
		return
	Prefetch.request(files, true)
	Prefetch.start_background(host.get_tree(), [])


## Loads sound files of GameSfx one file per step (GameSfx.warm_up used to read every file in one frame).
static func _warm_sfx(host: Node, ids: Array) -> void:
	for id in ids:
		var d: Dictionary = GameSfx.DEFS.get(id, {})
		for f in d.get("f", []):
			var p: String = GameSfx.ROOT + String(f)
			if GameSfx._cache.has(p):
				continue
			GameSfx._load(p)
			await LoadConfig.pace_io(host)


static func _frame(host: Node) -> void:
	if is_instance_valid(host) and host.is_inside_tree():
		await host.get_tree().process_frame


static func _say(report: Callable, p: float, text: String) -> void:
	if report.is_valid():
		report.call(clampf(p, 0.0, 1.0), text)


## Main entry. Await it.
static func run(host: Node, report: Callable, map_path: String = "") -> void:
	if host == null or not host.is_inside_tree():
		return
	var city: bool = Prefetch.is_city(map_path)
	if not city:
		_hold_city.clear()   # the forest does not need citizens / traffic cars: free them
		_city_done = false
		PoliceWarm.release(host)   # ... nor the parked police
	if done:
		# second map entry: only what the new map still needs (city models after a forest session)
		if city and not _city_done:
			_city_done = true
			for p in _city_paths():
				if ResourceLoader.exists(p):
					var r: Resource = ResourceLoader.load(p)
					if r != null:
						_hold_city.append(r)
			if not _locked("police"):
				_say(report, 0.90, "تجهيز الشرطة")
				await PoliceWarm.run(host, null, report)
			await _warm_traffic(host, report)
		return
	done = true
	_city_done = city
	var t0 := Time.get_ticks_msec()

	# 1) sounds + icons (kept in memory)
	_say(report, 0.00, "تحميل الأصوات")
	var sounds_all: Array = []
	for d in SOUND_DIRS:
		_collect(d, SOUND_EXT, sounds_all)
	var sounds: Array = []
	_later_sounds.clear()
	for sp in sounds_all:
		var sps: String = String(sp)
		var skip: bool = false
		for part in SKIP_SOUND_PARTS:
			if sps.contains(part):
				skip = true
		for part in LATER_SOUND_PARTS:
			if sps.contains(part):
				_later_sounds.append(sps)
				skip = true
		if not skip:
			sounds.append(sps)
	_lap("start")
	var icons: Array = []
	for d in ICON_DIRS:
		_collect(d, ICON_EXT, icons)
	if LoadConfig.fast() and LoadConfig.SOUNDS_IN_BACKGROUND:
		# LOAD: الأصوات والأيقونات تتحمل بالخيوط بدون ما شاشة التحميل تنتظرها (كانت 6 ثواني). لو صوت انطلب قبل جهوزه يتحمّل وقتها (ملف صغير).
		_bg_load(host, sounds + icons)
		_lap("sounds")
		_lap("icons")
	else:
		await _load_list(host, sounds, report, 0.00, 0.30, "تحميل الأصوات")
		_lap("sounds")
		await _load_list(host, icons, report, 0.30, 0.38, "تحميل الأيقونات")
		_lap("icons")
	await _warm_sfx(host, GameSfx.DEFS.keys())   # one sound file per step (this fills GameSfx's own cache)
	for w in WeaponDB.LIST:
		WeaponDB.icon(String(w["id"]))
		await LoadConfig.pace_io(host)

	# 2) the hidden viewport: effects + models are drawn here once
	_say(report, 0.38, "تجهيز المؤثرات")
	var vp := SubViewport.new()
	vp.size = Vector2i(160, 160)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.process_mode = Node.PROCESS_MODE_ALWAYS   # the menu may have the tree paused: the effects must still run and be drawn
	host.add_child(vp)
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.near = 0.05
	cam.far = 200.0
	vp.add_child(cam)
	cam.global_position = WARM_POS
	cam.current = true
	# two faint lights so surfaces are compiled in their "lit by omni lights" variants too (the real muzzle flash / rocket lights need them)
	for i in 2:
		var wl := OmniLight3D.new()
		wl.omni_range = 6.0
		wl.light_energy = 0.05
		wl.light_color = Color(1.0, 0.62, 0.28)
		vp.add_child(wl)
		wl.global_position = WARM_POS + Vector3(float(i) - 0.5, 0.5, -1.0)
	await _frame(host)

	await _warm_bullets(host, vp)
	if not LoadConfig.fast() or LoadConfig.WARM_GLASS_AND_WRECK:
		_say(report, 0.50, "تجهيز الزجاج")
		await _warm_glass(host, vp)
	_say(report, 0.62, "تجهيز الشاشات")
	await _warm_shaders_2d(host)
	_say(report, 0.70, "تجهيز المجسمات")
	_lap("effects+glass+shaders")
	await _warm_models(host, vp, report, 0.70, 0.90, city)
	_lap("models")

	# 2b) the police (city only): cars, siren, SWAT skin and the parked patrol cops are built now, not when the first star comes
	if city:
		if not _locked("police"):
			_say(report, 0.90, "تجهيز الشرطة")
			await PoliceWarm.run(host, vp, report)
		_lap("police")
		await _warm_traffic(host, report)
		_lap("traffic")

	# 2c) the REAL cars already in the map (final materials, same sun / shadows / fog): the first car entry compiles less
	await _warm_live_cars(host, vp, cam)
	_lap("live cars")

	# 3) the hidden viewport is not needed any more
	if is_instance_valid(vp):
		vp.queue_free()
	_clear_pools()
	await _frame(host)

	# 4) sounds that are built in code
	_say(report, 0.90, "تجهيز أصوات الأسلحة")
	await _warm_sfx(host, WeaponSfx.WARM_SOUND_IDS)
	for k in WeaponSfx.warm_kinds():
		WeaponSfx.stream(String(k))   # one generated weapon sound per step
		await LoadConfig.pace_io(host)
	_say(report, 0.94, "تجهيز أصوات الخطوات")
	var f0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - f0 < FOOTSTEP_CAP_MS:
		# PERF: as many footstep sounds as fit in one frame budget (was exactly one per frame = 165 frames of waiting); the bar still moves every frame
		var fb: int = Time.get_ticks_usec()
		var more: bool = true
		while more and Time.get_ticks_usec() - fb < LoadConfig.IO_BUDGET_US:
			more = FootstepSfx.warm_next()
		if not more:
			break
		await _frame(host)
	_lap("footsteps+weapon sounds")
	MeshBank.flush()   # يكتب أي بنك تغيّر في user://baked/<group>/bank_*.res (أول تشغيل ينخبز، وبعده يتقرأ جاهز) ويطبع hits/misses
	_say(report, 1.0, "اكتمل التجهيز")
	print("WarmUp: finished in %d ms" % (Time.get_ticks_msec() - t0))


# ───────────────────────────── 1) files ─────────────────────────────

static func _collect(dir_path: String, exts: Array[String], out: Array) -> void:
	var seen: Dictionary = {}
	for p in out:
		seen[p] = true
	_walk(dir_path, exts, out, seen, 0)


static func _walk(dir_path: String, exts: Array[String], out: Array, seen: Dictionary, depth: int) -> void:
	if depth > 6:
		return
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var f: String = d.get_next()
	while f != "":
		if d.current_is_dir():
			if not f.begins_with("."):
				_walk(dir_path.path_join(f), exts, out, seen, depth + 1)
		else:
			var n: String = f
			if n.ends_with(".import"):
				n = n.trim_suffix(".import")
			elif n.ends_with(".remap"):
				n = n.trim_suffix(".remap")
			if exts.has(n.get_extension().to_lower()):
				var full: String = dir_path.path_join(n)
				if not seen.has(full):
					seen[full] = true
					out.append(full)
		f = d.get_next()
	d.list_dir_end()


const LIST_LOOKAHEAD: int = 12   # PERF: was 6 (sound/icon files are small; more of them decode on the loader threads while the current one is collected)


## Loads the files ONE AT A TIME (never a batch): request one, wait until it is done, keep it in _hold, pause, then the next.
## The loading bar still moves every frame; if a threaded request fails, that file falls back to the old blocking load.
static func _load_list(host: Node, files: Array, report: Callable, p0: float, p1: float, text: String) -> void:
	var paths: Array = []
	for f in files:
		var path: String = String(f)
		if ResourceLoader.exists(path):
			paths.append(path)
	var n: int = paths.size()
	var asked: Dictionary = {}
	for i in n:
		if not is_instance_valid(host) or not host.is_inside_tree():
			return
		# look-ahead: the next few files are already loading on background threads while this one is collected (every file is still kept)
		for k in range(i, mini(i + LIST_LOOKAHEAD, n)):
			var pk: String = String(paths[k])
			if not asked.has(pk) and not ResourceLoader.has_cached(pk):
				asked[pk] = true
				ResourceTrace.threaded_request(pk, "", false)
		var path: String = String(paths[i])
		var r: Resource = null
		if ResourceLoader.has_cached(path):
			r = ResourceLoader.load(path)
		elif ResourceTrace.threaded_request(path, "", false) == OK:
			var t0: int = Time.get_ticks_msec()
			var st: int = ResourceLoader.THREAD_LOAD_IN_PROGRESS
			while st == ResourceLoader.THREAD_LOAD_IN_PROGRESS and Time.get_ticks_msec() - t0 < int(Prefetch.ITEM_TIMEOUT * 1000.0):
				await _frame(host)
				if not is_instance_valid(host) or not host.is_inside_tree():
					return
				st = ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				r = ResourceLoader.load_threaded_get(path)
			elif st != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				r = ResourceLoader.load(path)
		else:
			r = ResourceLoader.load(path)
		if r != null:
			_hold.append(r)
		_say(report, lerpf(p0, p1, float(i + 1) / float(maxi(n, 1))), text)
		await LoadConfig.pace_io(host)


# ───────────────────────────── 2) effects in the hidden viewport ─────────────────────────────

static func _warm_bullets(host: Node, vp: Node) -> void:
	if not is_instance_valid(vp):
		return
	var o := WARM_POS + Vector3(0.0, 0.0, -3.0)
	while BulletFx.warm_step():   # the bullet-mark textures of every surface, one per step (no freeze)
		await LoadConfig.pace(host)
	# one effect per step: each one is drawn alone for a moment, then the pause, then the next (they used to be spawned together in one frame)
	BulletFx.impact(vp, o, Vector3.BACK, vp)   # dust puff + mark
	await _frame(host)
	await LoadConfig.pace(host)
	BulletFx.blood(vp, o + Vector3(0.3, 0.0, 0.0), Vector3.FORWARD)
	await _frame(host)
	await LoadConfig.pace(host)
	BulletFx.tracer(vp, o + Vector3(0.0, 0.0, 2.0), o + Vector3(0.0, 0.0, -20.0), WARM_POS)
	await _frame(host)
	await LoadConfig.pace(host)
	BulletFx.muzzle_flash(vp, o + Vector3(-0.3, 0.0, 0.5))
	await _frame(host)
	await LoadConfig.pace(host)
	BulletFx.muzzle_smoke(vp, o + Vector3(-0.3, 0.0, 0.5), Vector3.FORWARD)
	await _frame(host)
	await LoadConfig.pace(host)
	BulletFx.eject_shell(vp, o + Vector3(0.2, 0.2, 0.5), Vector3.RIGHT, Vector3.UP)
	await _frame(host)
	await LoadConfig.pace(host)
	# sparks (a bullet on a car body and a car crash), blood stain on the ground
	CollisionSparks.burst(vp, o + Vector3(0.0, -0.5, 0.0), Vector3.UP, 0.6, true)
	await _frame(host)
	await _frame(host)
	await LoadConfig.pace(host)
	CollisionSparks.burst(vp, o + Vector3(0.5, -0.5, 0.0), Vector3.UP, 1.0, false)
	await _frame(host)
	await _frame(host)
	await LoadConfig.pace(host)
	BloodStains.add(vp, o + Vector3(0.0, -1.0, 0.0), Vector3.UP, 0.6, 4.0)
	await _frame(host)
	await _frame(host)
	await LoadConfig.pace(host)
	if LoadConfig.fast() and not LoadConfig.WARM_GLASS_AND_WRECK:
		return   # LOAD: الحريق/الانفجار يتجهز أول مرة ينطلب (وفّرنا 3-5 ثواني من شاشة التحميل)
	# burning wreck + flying-piece trail (the first exploding police car compiled these in the middle of a fight: 1-2.6 s of render CPU)
	var wreck := Node3D.new()
	vp.add_child(wreck)
	wreck.global_position = o + Vector3(0.0, 0.0, -2.0)
	PoliceWreckFx.start(wreck, 1.2, 1.0)
	await _frame(host)
	await LoadConfig.pace(host)
	PoliceWreckFx.trail(wreck)
	await _frame(host)
	await _frame(host)
	if is_instance_valid(wreck):
		wreck.queue_free()
	await LoadConfig.pace(host)


static func _warm_glass(host: Node, vp: Node) -> void:
	if not is_instance_valid(vp):
		return
	# the crack pictures (drawn by code: a few variants for each strength) - one per frame so the loading screen never stops
	var strengths: Array[float] = [0.0, 0.5, 1.0]
	for s in strengths:
		for v in CarGlass.CRACK_VARIANTS:
			var tex: ImageTexture = CarGlass._crack_texture(s)
			if v == 0 and tex != null:
				# draw one crack quad with the same material the real cracks use (alpha, no depth write, priority 8)
				var qm := QuadMesh.new()
				qm.size = Vector2(0.4, 0.4)
				var mat := StandardMaterial3D.new()
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				mat.cull_mode = BaseMaterial3D.CULL_DISABLED
				mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
				mat.render_priority = 8
				mat.albedo_texture = tex
				mat.roughness = 0.2
				qm.material = mat
				var mi := MeshInstance3D.new()
				mi.mesh = qm
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				vp.add_child(mi)
				mi.global_position = WARM_POS + Vector3(0.0, 0.0, -2.0)
				host.get_tree().create_timer(0.5).timeout.connect(mi.queue_free)   # bound to mi: dropped by itself if mi is freed first
			await LoadConfig.pace(host)
	# the shattering glass: jagged pieces material + the particle dust (same set-up as CarGlass._emit_shards)
	var pane := QuadMesh.new()
	pane.size = Vector2(0.5, 0.5)
	pane.material = CarGlass._shard_material()
	var pmi := MeshInstance3D.new()
	pmi.mesh = pane
	vp.add_child(pmi)
	pmi.global_position = WARM_POS + Vector3(0.6, 0.0, -2.0)
	for big in [true, false]:
		var c := CPUParticles3D.new()
		c.one_shot = true
		c.emitting = false
		c.amount = 24
		c.lifetime = 1.0
		c.explosiveness = 0.97
		c.local_coords = false
		c.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		c.emission_box_extents = Vector3(0.3, 0.3, 0.05)
		c.direction = Vector3.UP
		c.spread = 70.0
		c.initial_velocity_min = 0.6
		c.initial_velocity_max = 2.4
		c.gravity = Vector3(0.0, -9.8, 0.0)
		c.angle_max = 360.0
		c.scale_amount_min = 0.5
		c.scale_amount_max = 2.0 if big else 1.2
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1, 1, 1, 0.9))
		ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0.0))
		c.color_ramp = ramp
		var qm2 := QuadMesh.new()
		qm2.size = Vector2(0.05, 0.05)
		var m2 := StandardMaterial3D.new()
		m2.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m2.cull_mode = BaseMaterial3D.CULL_DISABLED
		m2.vertex_color_use_as_albedo = true
		m2.albedo_color = Color(0.78, 0.9, 1.0, 1.0)
		m2.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m2.billboard_keep_scale = true
		qm2.material = m2
		c.mesh = qm2
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		vp.add_child(c)
		c.global_position = WARM_POS + Vector3(0.6, 0.0, -2.0)
		c.restart()
		c.emitting = true
		host.get_tree().create_timer(1.4).timeout.connect(c.queue_free)   # bound to c: dropped by itself if c is freed first
		await LoadConfig.pace(host)   # the two shard emitters are drawn one after the other
	await _frame(host)
	await _frame(host)
	if is_instance_valid(pmi):
		pmi.queue_free()


## Draws every full-screen 2D shader once (a tiny canvas) so the first death / hit / drone use does not compile anything.
## One shader per step: it is drawn alone, removed, then the pause, then the next one.
static func _warm_shaders_2d(host: Node) -> void:
	var vp2 := SubViewport.new()
	vp2.size = Vector2i(96, 96)
	vp2.disable_3d = true
	vp2.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp2.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(vp2)
	var back := ColorRect.new()
	back.color = Color(0.35, 0.4, 0.45)
	back.size = Vector2(96, 96)
	vp2.add_child(back)
	for path in SHADERS_2D:
		if not ResourceLoader.exists(path):
			continue
		var sh := ResourceTrace.load_res(path) as Shader
		if sh == null or sh.get_mode() != Shader.MODE_CANVAS_ITEM:
			continue
		_hold.append(sh)
		var r := ColorRect.new()
		r.size = Vector2(96, 96)
		r.color = Color.WHITE
		var m := ShaderMaterial.new()
		m.shader = sh
		r.material = m
		vp2.add_child(r)
		await _frame(host)
		await _frame(host)
		if is_instance_valid(r):
			r.queue_free()
		await LoadConfig.pace(host)
	await _frame(host)
	if is_instance_valid(vp2):
		vp2.queue_free()


## Looks at every built car from the hidden viewport (it shares the game's World3D), from outside and from the cabin.
## Nothing is moved or changed: only the warm-up camera and one faint light go to the car.
static func _warm_live_cars(host: Node, vp: Node, cam: Camera3D) -> void:
	if not is_instance_valid(host) or not host.is_inside_tree() or not is_instance_valid(vp) or not is_instance_valid(cam):
		return
	var lamp := OmniLight3D.new()
	lamp.omni_range = 6.0
	lamp.light_energy = 0.05
	vp.add_child(lamp)
	for n in host.get_tree().get_nodes_in_group("cars"):
		if not is_instance_valid(n) or not (n is Node3D) or not (n as Node3D).is_inside_tree():
			continue
		var at: Vector3 = (n as Node3D).global_position
		lamp.global_position = at + Vector3(0.0, 2.5, 0.0)
		# [camera offset, look-at offset]: front quarter, rear quarter, cabin looking forward and backward
		for view in [[Vector3(4.0, 2.0, 4.0), Vector3(0.0, 0.7, 0.0)], [Vector3(-4.0, 2.0, -4.0), Vector3(0.0, 0.7, 0.0)],
				[Vector3(0.0, 1.2, 0.0), Vector3(0.0, 1.0, 3.0)], [Vector3(0.0, 1.2, 0.0), Vector3(0.0, 1.0, -3.0)]]:
			if not is_instance_valid(n) or not is_instance_valid(cam):
				break
			cam.look_at_from_position(at + (view[0] as Vector3), at + (view[1] as Vector3))
			await _frame(host)
			await _frame(host)
		await LoadConfig.pace(host, true)


## Every car / the drone / skins / citizens: instanced once in front of the hidden camera for two frames (nothing runs: no scripts, only meshes).
static func _city_paths() -> Array:
	var out: Array = CITY_MODELS.duplicate()
	if _locked("npc"):
		out = out.filter(func(q) -> bool: return not String(q).begins_with("res://assets/npc/"))   # locked citizens: not even loaded
	if not _locked("traffic"):
		for n in TRAFFIC_MODELS:
			out.append("res://vehicles/traffic/models/%s.glb" % n)
	return out


## World lock of the phone "world settings" app (world/AdminState.gd): a locked system is not loaded, warmed or built at all.
static func _locked(key: String) -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return false
	var adm: Node = tree.get_first_node_in_group("admin_state")
	return adm != null and adm.has_method("is_locked") and bool(adm.call("is_locked", key))


static func _warm_models(host: Node, vp: Node, report: Callable, p0: float, p1: float, city: bool = true) -> void:
	var paths: Array = MODELS.duplicate()
	if LoadConfig.fast() and not LoadConfig.WARM_VEHICLE_MODELS:
		paths = paths.filter(func(q) -> bool: return String(q).begins_with("res://assets/weapons/"))   # LOAD: السيارات/الدرون تتجهز لما تنبني (بالخلفية)
	paths.append(Prefetch.selected_skin_glb())   # only the character the player chose
	if city:
		paths.append_array(_city_paths())
	var total: int = paths.size()
	for i in total:
		if not is_instance_valid(vp):
			return
		var path: String = String(paths[i])
		var ps: PackedScene = Prefetch._hold.get(path) as PackedScene
		if ps == null and ResourceLoader.exists(path):
			ps = ResourceTrace.load_res(path) as PackedScene   # guarded: never a second load of a file that is loading in the background
		if ps != null:
			if path.begins_with("res://assets/npc/") or path.begins_with("res://vehicles/traffic/"):
				_hold_city.append(ps)
			else:
				_hold.append(ps)
			var inst := ps.instantiate() as Node3D
			if inst != null:
				vp.add_child(inst)
				inst.global_position = WARM_POS + Vector3(0.0, -1.0, -9.0)
				await _frame(host)
				await _frame(host)
				if is_instance_valid(inst):
					inst.queue_free()
		_say(report, lerpf(p0, p1, float(i + 1) / float(maxi(total, 1))), "تجهيز المجسمات")
		await LoadConfig.pace(host, true)


static func _clear_pools() -> void:
	# the spark emitters belonged to the hidden viewport (freed with it): forget them so the real sparks make their own pool
	CollisionSparks._pool.clear()
