extends RefCounted
## Central player of the RECORDED sound effects (res://audio/sfx/**, Ogg Vorbis). One table, one place to tune everything.
##
## Why a table instead of loose play() calls:
##   * takes: an id can have several recordings; one is picked at random and never the same twice in a row (no "machine gun" feel)
##   * variation: every play gets a small random pitch / volume change, so repeated sounds do not sound copy-pasted
##   * limits: "gap" (min seconds between two plays of the id) and "voices" (max at the same time) stop an auto-fire / a pile-up
##     from filling the mixer; "prio" sounds (death) steal the oldest voice instead of being dropped
##   * 3D: positional sounds are skipped completely when the camera is further away than the sound can be heard
##   * safety: a missing file never crashes anything: has()/stream() return false/null and the caller keeps its old sound
##
## Use through:  const GameSfx = preload("res://audio/GameSfx.gd")
##   GameSfx.play(host, "player_hurt")                      2D (the player's own sounds)
##   GameSfx.play_at(host, "impact_car", world_pos)         3D at a place
##   GameSfx.voice(npc, "npc_scream_f")                     3D, ONE voice per owner (a new voice cuts the old one: scream -> death)
##   GameSfx.stop_fade(player_node, 0.12)                   fade a long sound out (the fall scream when the player lands)
##
## Table fields (all optional): f = files under ROOT (takes) | db = base volume | pitch = [min, max] | jit = random +- dB
##   gap = seconds | voices = max at once | unit = 3D unit size (bigger = carries further) | far = 3D max distance (m)
##   filter = 3D low-pass cutoff (Hz) | prio = steal the oldest voice when full

const ROOT := "res://audio/sfx/"

const DEFS: Dictionary = {
	# ---------------------------------------------------------------- weapons
	"m4_shot": {"f": ["weapons/m4_shot.ogg"], "pitch": [0.96, 1.04], "voices": 12},
	"m4_shot_mid": {"f": ["weapons/m4_shot_mid.ogg"], "pitch": [0.96, 1.04], "voices": 6},      # baked: 30-80 m (duller + light echo)
	"m4_shot_far": {"f": ["weapons/m4_shot_far.ogg"], "pitch": [0.96, 1.04], "voices": 6},      # baked: > 80 m (muffled + long echo)
	"sniper_shot": {"f": ["weapons/sniper_shot.ogg"], "pitch": [0.97, 1.03], "voices": 3},
	"sniper_shot_mid": {"f": ["weapons/sniper_shot_mid.ogg"], "pitch": [0.97, 1.03], "voices": 3},
	"sniper_shot_far": {"f": ["weapons/sniper_shot_far.ogg"], "pitch": [0.97, 1.03], "voices": 3},
	"beretta_shot": {"f": ["weapons/beretta_shot.ogg"], "pitch": [0.97, 1.03], "voices": 8},
	"beretta_shot_mid": {"f": ["weapons/beretta_shot_mid.ogg"], "pitch": [0.97, 1.03], "voices": 4},
	"beretta_shot_far": {"f": ["weapons/beretta_shot_far.ogg"], "pitch": [0.97, 1.03], "voices": 4},
	"shotgun_shot": {"f": ["weapons/shotgun_shot.ogg"], "pitch": [0.97, 1.03], "voices": 4},   # ready for a shotgun (none in the game yet)
	"whiz_close": {"f": ["weapons/whiz_1.ogg", "weapons/whiz_2.ogg"], "pitch": [0.94, 1.08], "voices": 4},
	"whiz": {"f": ["weapons/whiz_2.ogg", "weapons/whiz_1.ogg"], "pitch": [0.94, 1.08], "voices": 4},
	"impact_car": {"f": ["weapons/impact_car.ogg"], "db": -2.0, "pitch": [0.92, 1.08], "jit": 1.0, "gap": 0.05, "voices": 4, "unit": 7.0, "far": 90.0},
	"impact_metal": {"f": ["weapons/impact_metal.ogg"], "db": -3.0, "pitch": [0.9, 1.1], "jit": 1.0, "gap": 0.04, "voices": 5, "unit": 6.0, "far": 80.0},
	"impact_hard": {"f": ["weapons/impact_hard.ogg"], "db": -5.0, "pitch": [0.88, 1.12], "jit": 1.0, "gap": 0.04, "voices": 5, "unit": 5.0, "far": 60.0},
	# ---------------------------------------------------------------- the player
	"player_hurt": {"f": ["player/hurt_1.ogg", "player/hurt_2.ogg"], "db": -3.0, "pitch": [0.95, 1.05], "gap": 0.18, "voices": 2},
	"player_death": {"f": ["player/death.ogg"], "db": -1.0, "pitch": [0.97, 1.03], "voices": 3, "prio": true, "unit": 8.0, "far": 70.0},
	"scream_fall_short": {"f": ["player/scream_fall_1.ogg"], "db": -2.0, "pitch": [0.97, 1.03], "voices": 2, "prio": true},
	"scream_fall_long": {"f": ["player/scream_fall_2.ogg"], "db": -2.0, "pitch": [0.97, 1.03], "voices": 2, "prio": true},
	"player_slide": {"f": ["player/slide.ogg"], "db": -4.0, "pitch": [0.96, 1.04], "gap": 0.3, "voices": 2},   # running slide (MovementSystem.try_slide)
	"player_slide_loop": {"f": ["player/slide_loop.ogg"], "db": -8.0, "unit": 4.0, "far": 30.0},   # seamless scrape, looped by SlideFx.gd while the slide goes on
	"player_scream": {"f": ["player/scream_2.ogg"], "db": -2.0, "pitch": [0.96, 1.04], "gap": 0.5, "voices": 2},
	# ---------------------------------------------------------------- citizens (NPC)
	"npc_scream_m": {"f": ["npc/scream_m_1.ogg", "player/scream_2.ogg"], "db": -3.0, "pitch": [0.9, 1.08], "gap": 0.25, "voices": 4, "unit": 7.0, "far": 55.0, "filter": 9000.0},
	"npc_scream_f": {"f": ["npc/scream_f_1.ogg", "npc/scream_f_2.ogg", "npc/scream_f_3.ogg", "npc/scream_f_4.ogg"], "db": -3.0, "pitch": [0.95, 1.06], "gap": 0.25, "voices": 4, "unit": 7.0, "far": 55.0, "filter": 9000.0},
	"npc_death_m": {"f": ["player/death.ogg"], "db": -2.0, "pitch": [0.82, 0.94], "voices": 3, "prio": true, "unit": 7.0, "far": 55.0},
	"npc_death_f": {"f": ["npc/death_f.ogg"], "db": -2.0, "pitch": [0.95, 1.06], "voices": 3, "prio": true, "unit": 7.0, "far": 55.0},
	# ---------------------------------------------------------------- cars
	"tyre_hiss": {"f": ["car/tyre_hiss.ogg"], "db": -2.0, "pitch": [0.97, 1.03], "voices": 3, "unit": 6.0, "far": 50.0},
	"tyre_blowout": {"f": ["car/tyre_blowout.ogg"], "db": 0.0, "pitch": [0.96, 1.04], "voices": 2, "prio": true, "unit": 12.0, "far": 140.0},
	"tyre_scrub": {"f": ["car/tyre_scrub.ogg"], "db": -3.0},                       # looped per flat tyre by Car.gd
	"car_door_open": {"f": ["car/door_open.ogg"], "db": -2.0, "pitch": [0.97, 1.03], "voices": 3, "unit": 5.0, "far": 45.0},
	"car_door_close": {"f": ["car/door_close.ogg"], "db": -1.0, "pitch": [0.97, 1.03], "voices": 3, "unit": 5.0, "far": 45.0},
	"car_crash_xl": {"f": ["car/crash_xl.ogg"], "db": -1.0, "pitch": [0.96, 1.04], "voices": 2, "prio": true, "unit": 12.0, "far": 140.0},
	"car_rollover": {"f": ["car/rollover.ogg"], "db": -1.0, "pitch": [0.97, 1.03], "gap": 3.0, "voices": 1, "prio": true},   # played once when the car flips (CarDriving)
	"car_scrape": {"f": ["car/scrape_loop.ogg"], "db": -4.0},                       # looped by CrashSfx.gd (not played one-shot)
	"tyre_burn": {"f": ["car/tyre_burn.ogg"], "db": -4.0, "pitch": [0.94, 1.06], "gap": 0.7, "voices": 2, "unit": 8.0, "far": 80.0},
	"tyre_turn": {"f": ["car/tyre_turn.ogg"], "db": -4.0, "pitch": [0.94, 1.06], "gap": 0.7, "voices": 2, "unit": 8.0, "far": 80.0},
	"horn_npc": {"f": ["car/horn_npc.wav"], "db": -4.0},                           # looped tone for citizens' cars (no NPC cars yet)
	# ---------------------------------------------------------------- air
	"heli_startstop": {"f": ["misc/heli_startstop.ogg"], "db": -2.0, "voices": 2, "unit": 30.0, "far": 400.0},
	"heli_start": {"f": ["misc/heli_start.ogg"], "db": -2.0, "voices": 2, "unit": 30.0, "far": 400.0, "prio": true},
	"heli_stop": {"f": ["misc/heli_stop.ogg"], "db": -2.0, "voices": 2, "unit": 30.0, "far": 400.0, "prio": true},
	"heli_loop": {"f": ["misc/heli_loop.ogg"], "db": -3.0, "unit": 30.0, "far": 400.0},   # looped by Helicopter.gd while the rotor turns (seamless cut of the steady part)
	"heli_blades": {"f": ["misc/heli_blades.ogg"], "db": -3.0, "unit": 30.0, "far": 400.0},   # rotor slap layer, looped by Helicopter.gd (louder when flying forward / diving)
	"heli_wind": {"f": ["misc/heli_wind.ogg"], "db": -3.0, "unit": 30.0, "far": 400.0},       # air-flow layer, looped by Helicopter.gd (follows the air speed)
	"heli_blade_hit": {"f": ["misc/heli_hit_1.ogg", "misc/heli_hit_2.ogg", "misc/heli_hit_3.ogg"], "db": -1.0, "pitch": [0.9, 1.08], "jit": 1.5, "gap": 0.09, "voices": 5, "unit": 14.0, "far": 180.0},   # blade strike: recorded metal clang + thud + scrape
	"heli_warning": {"f": ["misc/heli_warning.ogg"], "db": 0.0},                               # sink-rate warning tone, looped by Helicopter.gd while the pilot drops fast
}

static var _cache: Dictionary = {}      # file path -> AudioStream (null = checked and missing)
static var _last_take: Dictionary = {}  # id -> index of the last take played
static var _last_ms: Dictionary = {}    # id -> tick of the last play
static var _live: Dictionary = {}       # id -> Array of nodes that are playing now


## True when the id is in the table AND at least one of its files exists.
static func has(id: String) -> bool:
	if not DEFS.has(id):
		return false
	for f in (DEFS[id] as Dictionary).get("f", []):
		if _load(ROOT + String(f)) != null:
			return true
	return false


## One take of the id (random, never the same twice in a row), or null. `take` >= 0 picks a specific one.
static func stream(id: String, take: int = -1) -> AudioStream:
	var d: Dictionary = DEFS.get(id, {})
	var files: Array = d.get("f", [])
	if files.is_empty():
		return null
	var n: int = files.size()
	var i: int = take
	if i < 0 or i >= n:
		i = randi() % n
		if n > 1 and i == int(_last_take.get(id, -1)):
			i = (i + 1 + randi() % (n - 1)) % n          # a different take than last time
	_last_take[id] = i
	return _load(ROOT + String(files[i]))


## A copy of the sound that loops forever (for the engine idle / scrape / horn style sounds).
static func looped(id: String) -> AudioStream:
	var s: AudioStream = stream(id, 0)
	if s == null:
		return null
	s = s.duplicate() as AudioStream
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = true
	elif s is AudioStreamWAV:
		var w := s as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	return s


## Loads the files of these ids now (the first shot / scream must not stutter while the file is read).
static func warm_up(ids: PackedStringArray) -> void:
	for id in ids:
		var d: Dictionary = DEFS.get(id, {})
		for f in d.get("f", []):
			_load(ROOT + String(f))


static func bus_name() -> StringName:
	return &"SFX" if AudioServer.get_bus_index("SFX") != -1 else &"Master"


# ------------------------------------------------------------------------------------------------ playing

## 2D sound (heard the same everywhere): the player's own hurt / death / scream.
static func play(host: Node, id: String, vol_db: float = 0.0, pitch: float = 1.0) -> AudioStreamPlayer:
	var d: Dictionary = _prepare(host, id)
	if d.is_empty():
		return null
	var p := AudioStreamPlayer.new()
	p.stream = d["stream"]
	p.volume_db = float(d["db"]) + vol_db
	p.pitch_scale = pitch * float(d["pitch"])
	p.bus = bus_name()
	host.add_child(p)
	_track(id, p)
	p.finished.connect(p.queue_free)
	p.play()
	return p


## 3D sound at a world position. Quieter and duller with distance; nothing is created if it could not be heard anyway.
static func play_at(host: Node, id: String, pos: Vector3, vol_db: float = 0.0, pitch: float = 1.0, max_db: float = 0.0) -> AudioStreamPlayer3D:
	var def: Dictionary = DEFS.get(id, {})
	if not _heard_from(host, pos, float(def.get("far", 60.0))):
		return null
	var d: Dictionary = _prepare(host, id)
	if d.is_empty():
		return null
	var p := _make_3d(def, d, vol_db, pitch)
	p.max_db = max_db   # 0 = the usual cap; a boosted sound (Challenger doors) raises it, otherwise the cap would swallow the boost
	host.add_child(p)
	p.global_position = pos
	_track(id, p)
	p.finished.connect(p.queue_free)
	p.play()
	return p


## 3D sound that belongs to `owner` (a citizen): the owner has ONE voice, a new voice replaces the one before
## (a scream is cut by the death sound). `height` = where the mouth is above the owner's origin.
static func voice(owner: Node3D, id: String, vol_db: float = 0.0, pitch: float = 1.0, height: float = 1.55) -> AudioStreamPlayer3D:
	if owner == null or not is_instance_valid(owner) or not owner.is_inside_tree():
		return null
	var def: Dictionary = DEFS.get(id, {})
	if not _heard_from(owner, owner.global_position, float(def.get("far", 60.0))):
		return null
	var d: Dictionary = _prepare(owner, id, false)
	if d.is_empty():
		return null
	var p := owner.get_node_or_null("SfxVoice") as AudioStreamPlayer3D
	if p == null:
		p = _make_3d(def, d, vol_db, pitch)
		p.name = "SfxVoice"
		owner.add_child(p)
		p.position = Vector3(0.0, height, 0.0)
	else:
		p.stop()
		var np := _make_3d(def, d, vol_db, pitch)   # (only used as a settings holder)
		p.stream = np.stream
		p.volume_db = np.volume_db
		p.pitch_scale = np.pitch_scale
		p.unit_size = np.unit_size
		p.max_distance = np.max_distance
		p.attenuation_filter_cutoff_hz = np.attenuation_filter_cutoff_hz
		np.free()
	p.play()
	return p


## Is this owner's voice playing right now?
static func voice_playing(owner: Node) -> bool:
	if owner == null or not is_instance_valid(owner):
		return false
	var p := owner.get_node_or_null("SfxVoice") as Node
	if p == null:
		return false
	return bool(p.get("playing"))


## Fades a playing sound (AudioStreamPlayer / AudioStreamPlayer3D) out and stops it.
static func stop_fade(p: Node, seconds: float = 0.12) -> void:
	if p == null or not is_instance_valid(p) or not p.is_inside_tree():
		return
	if not bool(p.get("playing")):
		return
	var tw := p.create_tween()
	tw.tween_property(p, "volume_db", -45.0, maxf(seconds, 0.02))
	tw.tween_callback(p.stop)


# ------------------------------------------------------------------------------------------------ internals

static func _make_3d(def: Dictionary, d: Dictionary, vol_db: float, pitch: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = d["stream"]
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = float(def.get("unit", 5.0))
	p.max_distance = float(def.get("far", 60.0))
	p.max_db = 0.0
	p.attenuation_filter_cutoff_hz = float(def.get("filter", 20500.0))
	p.volume_db = float(d["db"]) + vol_db
	p.pitch_scale = pitch * float(d["pitch"])
	p.bus = bus_name()
	return p


## Checks the limits and picks the take. Returns {} when the sound must not be played now.
static func _prepare(host: Node, id: String, count_voices: bool = true) -> Dictionary:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return {}
	var def: Dictionary = DEFS.get(id, {})
	if def.is_empty():
		return {}
	var now: int = Time.get_ticks_msec()
	var gap_ms: int = int(float(def.get("gap", 0.0)) * 1000.0)
	if gap_ms > 0 and now - int(_last_ms.get(id, -100000)) < gap_ms:
		return {}
	if count_voices:
		var live: Array = _live.get(id, [])
		var alive: Array = []
		for n in live:
			if is_instance_valid(n):
				alive.append(n)
		_live[id] = alive
		if alive.size() >= int(def.get("voices", 4)):
			if not bool(def.get("prio", false)):
				return {}
			var oldest: Node = alive.pop_front()
			oldest.queue_free()
	var s: AudioStream = stream(id)
	if s == null:
		return {}
	_last_ms[id] = now
	var pr: Array = def.get("pitch", [1.0, 1.0])
	var jit: float = float(def.get("jit", 0.0))
	return {
		"stream": s,
		"db": float(def.get("db", 0.0)) + (randf_range(-jit, jit) if jit > 0.0 else 0.0),
		"pitch": randf_range(float(pr[0]), float(pr[1])),
	}


static func _track(id: String, n: Node) -> void:
	var live: Array = _live.get(id, [])
	live.append(n)
	_live[id] = live


static func _heard_from(host: Node, pos: Vector3, far: float) -> bool:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return false
	var cam: Camera3D = host.get_viewport().get_camera_3d()
	return cam == null or cam.global_position.distance_to(pos) <= far * 1.1


static func _load(path: String) -> AudioStream:
	if _cache.has(path):
		return _cache[path]
	var s: AudioStream = null
	if ResourceLoader.exists(path):
		s = ResourceTrace.load_res(path) as AudioStream
	if s == null and path.begins_with(ROOT + "car/"):   # tyre_hiss / tyre_blowout / tyre_scrub live in res://audio/car/
		var alt := "res://audio/car/" + path.get_file()
		if ResourceLoader.exists(alt):
			s = ResourceTrace.load_res(alt) as AudioStream
	if s == null:
		push_warning("GameSfx: missing sound " + path)
	_cache[path] = s
	return s
