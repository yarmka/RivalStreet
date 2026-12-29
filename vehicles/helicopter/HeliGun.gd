extends Node3D
## The helicopter's two bullet guns (the gun barrels on both sides of the cockpit; the rocket pods were removed from the model).
## Helicopter.gd sets `firing` every frame while the pilot holds the FIRE button (touch h_fire / key X); the guns shoot one after the other.
## Each round is a HeliBullet (slow, glowing red / orange, destroys what it hits). The other devices get the shot through LanNet.send_heli_gun.

const HeliBullet = preload("res://weapons/HeliBullet.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const FireFx = preload("res://weapons/FireFx.gd")

const MUZZLES: Array[Vector3] = [Vector3(0.975, 0.66, 1.06), Vector3(-0.975, 0.66, 1.06)]   # model space (nose = +Z): the barrel ends
const RATE := 9.0              # rounds per second (both guns together, alternating)
const FLASH_RGB := Color(1.0, 0.45, 0.1)
const SPIN_UP := 0.6           # s between pressing FIRE and the first round: the barrels spin up (the length of the whir in minigun_start.ogg; 0 = no delay)
const REMOTE_HOLD := 0.30      # s: another player's gun keeps sounding this long after the last round we received

# minigun sound: start (barrels spin up + first rounds) -> seamless loop while firing -> end (spin down). Cut from 1-minigun.mp3.
static var SND_START: AudioStream = (load("res://audio/minigun/minigun_start.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_start.ogg") else null)
static var SND_LOOP: AudioStream = (load("res://audio/minigun/minigun_loop.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_loop.ogg") else null)
static var SND_END: AudioStream = (load("res://audio/minigun/minigun_end.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_end.ogg") else null)
const SND_POS := Vector3(0.0, 0.7, 1.0)   # model space, between the two guns
const SND_DB := 2.0

var heli: Node3D               # Helicopter.gd (set before add_child)
var firing := false
var _cool := 0.0
var _side := 0
var _spin := 0.0               # time the FIRE button has been held (the guns shoot once it passes SPIN_UP)
var _remote_t := 0.0           # puppet helicopters: time left of the sound after the last received round
var _snd := 0                  # 0 = silent, 1 = start clip, 2 = loop
var _p_start: AudioStreamPlayer3D
var _p_loop: AudioStreamPlayer3D
var _p_end: AudioStreamPlayer3D


func _ready() -> void:
	_p_start = _player(SND_START)
	_p_loop = _player(SND_LOOP)
	_p_end = _player(SND_END)
	if SND_LOOP is AudioStreamOggVorbis:
		var lp: AudioStreamOggVorbis = SND_LOOP.duplicate()
		lp.loop = true
		_p_loop.stream = lp


func _player(st: AudioStream) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	p.volume_db = SND_DB
	p.unit_size = 14.0
	p.max_distance = 400.0
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.position = SND_POS
	add_child(p)    # this node sits on the helicopter, so the sound follows it
	return p


## A round of another player's helicopter arrived over the network: keeps (or starts) its gun sound going.
func remote_round() -> void:
	_remote_t = REMOTE_HOLD


func _sound(want: bool) -> void:
	if want:
		if _snd == 0:
			_p_end.stop()
			_p_loop.volume_db = SND_DB
			if bool(heli.get("net_puppet")):
				_snd = 2
				_p_loop.play()
			else:
				_snd = 1
				_p_start.play()
		elif _snd == 1 and _p_start.playing and _p_start.get_playback_position() >= (SND_START.get_length() if SND_START != null else 0.0) - 0.04:
			_snd = 2                   # hand over to the loop a few ms before the clip ends: no gap, no click
			_p_loop.play()
		elif _snd == 1 and not _p_start.playing:
			_snd = 2
			_p_loop.play()
	elif _snd != 0:
		var was_firing := _snd == 2 or (_p_start.playing and _p_start.get_playback_position() > SPIN_UP)
		_snd = 0
		_p_start.stop()
		if _p_loop.playing:
			var tw := create_tween()   # a very short fade so the loop never cuts with a click
			tw.tween_property(_p_loop, "volume_db", -40.0, 0.05)
			tw.tween_callback(_p_loop.stop)
		if was_firing:
			_p_end.play()              # spin-down / last rounds


func _physics_process(delta: float) -> void:
	_cool = maxf(_cool - delta, 0.0)
	if heli == null:
		return
	var puppet := bool(heli.get("net_puppet"))
	if puppet:
		_remote_t = maxf(_remote_t - delta, 0.0)
		_sound(_remote_t > 0.0)
		return
	var on := firing and heli.get("_pilot") != null and not bool(heli.get("exploded"))
	if on:
		_spin += delta
	else:
		_spin = 0.0
		firing = false
	_sound(on)
	if not on or _spin < SPIN_UP or _cool > 0.0:
		return
	var ch: RigidBody3D = heli.get("chassis")
	if ch == null:
		return
	_cool = 1.0 / RATE
	var xf: Transform3D = ch.global_transform
	var from: Vector3 = xf * MUZZLES[_side]
	_side = 1 - _side
	var dir: Vector3 = xf.basis.z.normalized()      # the nose
	var root := get_tree().current_scene
	if root == null:
		return
	var excl: Array = [ch.get_rid()]
	for r in heli.get("_pilot_rids"):
		excl.append(r)
	var peer := multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 0
	HeliBullet.spawn(root, from, dir, excl, true, peer)
	flash(root, from, dir)
	var lan := get_tree().get_first_node_in_group("lan_net")
	if lan != null and lan.has_method("send_heli_gun"):
		lan.call("send_heli_gun", from, dir)


## Muzzle flash (also used for the other players' helicopters by LanNet). The sound is the minigun loop above, not one sound per round.
static var _flash_lights: Array[OmniLight3D] = []   # pool: the gun fires 9 rounds/s, one new light per round was churn


static func flash(root: Node, from: Vector3, dir: Vector3) -> void:
	BulletFx.muzzle_flash(root, from, dir)
	var l: OmniLight3D = null
	while not _flash_lights.is_empty() and l == null:
		var c = _flash_lights.pop_back()
		if is_instance_valid(c):
			l = c as OmniLight3D
	if l == null:
		l = OmniLight3D.new()
		l.light_color = FLASH_RGB
		l.light_energy = 2.5
		l.omni_range = 9.0
		l.shadow_enabled = false
	root.add_child(l)
	l.light_energy = 2.5 * FireFx.light_mul()
	l.global_position = from + dir * 0.3
	root.get_tree().create_timer(0.05).timeout.connect(func() -> void:
		if not is_instance_valid(l):
			return
		if l.get_parent() != null:
			l.get_parent().remove_child(l)
		if _flash_lights.size() < 4:
			_flash_lights.append(l)
		else:
			l.queue_free())
