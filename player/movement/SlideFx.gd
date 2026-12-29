extends Node
const GameSfx = preload("res://audio/GameSfx.gd")
## Slide feel: a start scrape, then a soft seamless loop (faded in / out) while the slide goes on, dust at the feet, camera shake by speed and hits.
## Drives itself from the player's animation state (local and remote players). All numbers are here.

const MIN_SPEED: float = 2.0        # m/s: slower = no dust / sound
const LOOP_DELAY: float = 0.25     # s: the start scrape plays alone first
const LOOP_FADE_IN: float = 0.25    # s
const LOOP_FADE_OUT: float = 0.18   # s
const SHAKE_MAX: float = 0.025      # at SHAKE_FULL m/s
const SHAKE_FULL: float = 10.0
const SHAKE_HIT: float = 0.012      # per m/s lost in a hit
const HIT_DROP: float = 1.5         # m/s lost in one physics frame = a hit

var player: CharacterBody3D
var _dust: CPUParticles3D
var _was: bool = false
var _last_pos := Vector3.ZERO
var _speed: float = 0.0
var _age: float = 0.0       # seconds since this slide started
var _loop: Node             # AudioStreamPlayer (local) / AudioStreamPlayer3D (remote)
var _loop_vol: float = 0.0  # fade 0..1


func _ready() -> void:
	_dust = CPUParticles3D.new()
	_dust.top_level = true
	_dust.emitting = false
	_dust.amount = 16          # small on purpose (phones)
	_dust.lifetime = 0.6
	_dust.local_coords = false
	_dust.direction = Vector3.UP
	_dust.spread = 55.0
	_dust.initial_velocity_min = 0.4
	_dust.initial_velocity_max = 1.4
	_dust.gravity = Vector3(0.0, -1.2, 0.0)
	_dust.scale_amount_min = 0.6
	_dust.scale_amount_max = 1.4
	var quad := QuadMesh.new()
	quad.size = Vector2(0.14, 0.14)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	var round_tex := GradientTexture2D.new()
	round_tex.fill = GradientTexture2D.FILL_RADIAL
	round_tex.fill_from = Vector2(0.5, 0.5)
	round_tex.fill_to = Vector2(1.0, 0.5)
	round_tex.gradient = Gradient.new()
	round_tex.gradient.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	mat.albedo_texture = round_tex
	quad.material = mat
	_dust.mesh = quad
	var fade := Gradient.new()
	fade.colors = PackedColorArray([Color(0.62, 0.56, 0.47, 0.55), Color(0.62, 0.56, 0.47, 0.0)])
	_dust.color_ramp = fade
	add_child(_dust)


func _physics_process(delta: float) -> void:
	if player == null or delta <= 0.0:
		return
	var sliding: bool = StringName(player.get("_last_state")) == &"running_slide" and player.get("_dead") != true \
		and player.get("puppet_dead") != true
	var knocked: bool = player.get("_knocked") == true or int(player.get("puppet_fall_state") or 0) != 0
	var pos: Vector3 = player.global_position
	var moved: float = Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z).length() / delta
	_last_pos = pos
	var local: bool = player.get("is_puppet") != true
	if not sliding or knocked:
		if _was and knocked and local:
			_shake(_speed * SHAKE_HIT)   # the slide ended in a fall
		_was = false
		_dust.emitting = false
		_update_loop(false, local, pos, delta)
		return
	if not _was:
		_was = true
		_age = 0.0
		_speed = 0.0 if not local else Vector2(player.velocity.x, player.velocity.z).length()
		if not local:   # the local player's sound is played by MovementSystem
			GameSfx.play_at(player, "player_slide", pos)
			return
	var real: Vector3 = player.get_real_velocity()
	var now: float = Vector2(real.x, real.z).length() if local else lerpf(_speed, minf(moved, 12.0), 1.0 - exp(-10.0 * delta))
	if local and _speed - now > HIT_DROP:
		_shake((_speed - now) * SHAKE_HIT)
	_speed = now
	var on: bool = _speed > MIN_SPEED and (not local or player.is_on_floor())
	_dust.emitting = on
	_age += delta
	_update_loop(on and _age >= LOOP_DELAY, local, pos, delta)
	if not on:
		return
	_dust.global_position = pos + Vector3.UP * 0.05
	if local:
		_shake(SHAKE_MAX * clampf(_speed / SHAKE_FULL, 0.0, 1.0) ** 2)


## The loop is one player that keeps running: only its volume and pitch move, so nothing restarts and nothing clicks.
func _update_loop(want: bool, local: bool, pos: Vector3, delta: float) -> void:
	if _loop == null:
		if not want:
			return
		var stream: AudioStream = GameSfx.looped("player_slide_loop")
		if stream == null:
			return
		var def: Dictionary = GameSfx.DEFS["player_slide_loop"]
		if local:
			_loop = AudioStreamPlayer.new()
		else:
			var p3 := AudioStreamPlayer3D.new()
			p3.unit_size = float(def["unit"])
			p3.max_distance = float(def["far"])
			p3.max_db = 0.0
			_loop = p3
		_loop.set("stream", stream)
		_loop.set("bus", GameSfx.bus_name())
		add_child(_loop)
	_loop_vol = move_toward(_loop_vol, 1.0 if want else 0.0, delta / (LOOP_FADE_IN if want else LOOP_FADE_OUT))
	if _loop_vol <= 0.0:
		_loop.call("stop")
		return
	var k: float = clampf(_speed / SHAKE_FULL, 0.0, 1.0)
	_loop.set("volume_db", float(GameSfx.DEFS["player_slide_loop"]["db"]) + lerpf(-7.0, 0.0, k) + linear_to_db(_loop_vol))
	_loop.set("pitch_scale", lerpf(0.9, 1.1, k))
	if not local:
		(_loop as AudioStreamPlayer3D).global_position = pos
	if _loop.get("playing") != true:
		_loop.call("play", randf() * 1.5)


func _shake(amount: float) -> void:
	if player.get("camera_shake_enabled") != true:
		return
	var scale: float = float(player.get("camera_shake_scale"))
	player.set("_camera_shake_strength", maxf(float(player.get("_camera_shake_strength")), minf(amount, 0.1) * scale))
