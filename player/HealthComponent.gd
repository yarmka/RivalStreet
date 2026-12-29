extends Node
class_name HealthComponent
## Real health system: damage, healing, optional regeneration, fall damage, death.
## Player.gd owns one of these; the UI listens to the signals.

signal health_changed(current: float, maximum: float)
signal damaged(amount: float, hit_direction: Vector3)
signal healed(amount: float)
signal died(hit_direction: Vector3)
signal revived
signal bleeding_changed(active: bool)

@export var max_health: float = 100.0
@export var regen_enabled: bool = true
## Seconds without damage before healing starts, then every regen_interval seconds the player recovers
## regen_percent % of max health (stepwise, not a smooth ramp).
@export var regen_delay: float = 4.0
@export var regen_interval: float = 1.5
@export var regen_percent: float = 4.0
## A fall from at least this height (m) makes the player bleed for bleed_duration seconds (health slowly drops, never below 1,
## and there is no regeneration until the bleeding stops). A medkit (non-silent heal) stops it at once.
@export var bleed_fall_height: float = 9.0
@export var bleed_duration: float = 180.0
@export var bleed_per_second: float = 0.25
## Falls shorter than this (m) hurt nothing; at lethal_fall_height the fall kills.
@export var safe_fall_height: float = 4.0
@export var lethal_fall_height: float = 20.0

var health: float = 100.0
var is_dead: bool = false
## True during the map-entry cinematic (Player.begin_map_intro): no damage at all.
var invulnerable: bool = false
var _since_damage: float = 999.0
var _regen_timer: float = 0.0
var bleed_left: float = 0.0
var _bleed_acc: float = 0.0
var _bleed_rate: float = 0.25


func _ready() -> void:
	health = max_health
	health_changed.emit(health, max_health)


func _process(delta: float) -> void:
	if is_dead:
		return
	_since_damage += delta
	if bleed_left > 0.0:
		bleed_left -= delta
		_bleed_acc += delta
		_since_damage = 0.0
		if _bleed_acc >= 0.25:
			var loss := _bleed_rate * _bleed_acc
			_bleed_acc = 0.0
			if health > 1.0:
				health = maxf(1.0, health - loss)
				health_changed.emit(health, max_health)
		if bleed_left <= 0.0:
			bleed_left = 0.0
			_bleed_rate = bleed_per_second
			bleeding_changed.emit(false)
		return
	if regen_enabled and health < max_health and _since_damage >= regen_delay:
		_regen_timer += delta
		if _regen_timer >= regen_interval:
			_regen_timer = 0.0
			heal(max_health * regen_percent * 0.01, true)
	else:
		_regen_timer = 0.0


func take_damage(amount: float, hit_direction: Vector3 = Vector3.ZERO) -> void:
	if is_dead or amount <= 0.0 or invulnerable:
		return
	health = maxf(0.0, health - amount)
	_since_damage = 0.0
	damaged.emit(amount, hit_direction)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		is_dead = true
		var own := get_parent() as Node3D
		if own != null:
			DeathFlash.at(own, own.global_position)   # light white flash where a player dies
		died.emit(hit_direction)


func is_bleeding() -> bool:
	return bleed_left > 0.0


## rate = health lost per second while bleeding (default: bleed_per_second). A bullet wound passes a faster rate.
func start_bleeding(duration: float = -1.0, rate: float = -1.0) -> void:
	if is_dead:
		return
	var was := bleed_left > 0.0
	var r := rate if rate > 0.0 else bleed_per_second
	_bleed_rate = maxf(_bleed_rate if was else 0.0, r)
	bleed_left = maxf(bleed_left, duration if duration > 0.0 else bleed_duration)
	if not was:
		bleeding_changed.emit(true)


func stop_bleeding() -> void:
	if bleed_left > 0.0:
		bleed_left = 0.0
		_bleed_rate = bleed_per_second
		bleeding_changed.emit(false)


func heal(amount: float, silent: bool = false) -> void:
	if not silent and amount > 0.0:
		stop_bleeding()
	if is_dead or amount <= 0.0 or health >= max_health:
		return
	var before := health
	health = minf(max_health, health + amount)
	if not silent:
		healed.emit(health - before)
	health_changed.emit(health, max_health)


func kill(hit_direction: Vector3 = Vector3.ZERO) -> void:
	take_damage(health + 1.0, hit_direction)


func revive() -> void:
	is_dead = false
	stop_bleeding()
	health = max_health
	_since_damage = 999.0
	health_changed.emit(health, max_health)
	revived.emit()


func apply_fall(fall_height: float, impact_speed: float) -> void:
	if is_dead or fall_height <= safe_fall_height:
		return
	var t := clampf((fall_height - safe_fall_height) / maxf(lethal_fall_height - safe_fall_height, 0.1), 0.0, 1.0)
	take_damage(lerpf(8.0, max_health, t * t))


func ratio() -> float:
	return health / maxf(max_health, 0.001)
