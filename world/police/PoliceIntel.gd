class_name PoliceIntel
extends RefCounted
## What the police KNOW (shared by radio). While someone sees the player they know where he is. After that they drive / walk to
## where he was heading, then search a growing circle around it, each unit in its own direction.

const MEMORY_S: float = 3.0       # after the last sighting they still follow him exactly
const PREDICT_S: float = 4.0      # then: this far along his last velocity
const SEARCH_MIN: float = 10.0
const SEARCH_MAX: float = 70.0
const SEARCH_GROW: float = 2.0    # m per second

var last_pos := Vector3.ZERO
var last_vel := Vector3.ZERO
var unseen: float = 0.0
var hunt: bool = false   # after the player died while wanted: they keep tracking him wherever he respawns, until they get him


func see(p: Vector3, v: Vector3) -> void:
	last_pos = p
	last_vel = v
	unseen = 0.0


func tick(delta: float) -> void:
	unseen += delta


func known() -> bool:
	return hunt or unseen < MEMORY_S


## Where unit number `k` should go.
func target(real: Vector3, k: int) -> Vector3:
	if known():
		return real
	var guess: Vector3 = last_pos + Vector3(last_vel.x, 0.0, last_vel.z) * minf(unseen, PREDICT_S)
	if unseen < MEMORY_S + PREDICT_S:
		return guess
	var r: float = clampf(SEARCH_MIN + (unseen - MEMORY_S - PREDICT_S) * SEARCH_GROW, SEARCH_MIN, SEARCH_MAX)
	var a: float = float(k) * 2.4 + floorf(unseen / 9.0) * 1.3   # golden-angle spread, a new point every 9 s
	return guess + Vector3(cos(a), 0.0, sin(a)) * r
