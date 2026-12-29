extends "res://world/npc/actor/NpcSync.gd"
class_name NpcActor
## One citizen. Section 2: model (assets/npc/npc_XX.glb), converted Mixamo clips (NpcAnimBank), walking along a sidewalk route (NpcPathData);
## animation speed = real speed / measured stance-foot speed of the clip, so the feet do not slide.
## Section 3 (AI), this file now also decides what the citizen does:
##  * walks on its own route (open routes: walks to the end, waits, walks back; closed routes: loops), keeps to the right-hand side of the
##    sidewalk (LANE) so two citizens walking towards each other pass each other;
##  * stops at the restaurants / street corners of its route (NpcPoi), turns to the restaurant while waiting, then walks on;
##  * small random behaviour every 10-28 s: stand for a moment, turn around, hurry (jog/run) for a few seconds, stroll slowly;
##  * avoids the other citizens, the player, remote players and cars (NpcWorld): slows down and stops in front of them; if the way stays
##    blocked it first steps to the other side of the sidewalk (overtake), and if that does not work it turns around.
## Section 4 (reaction to a pointed weapon): when the player holds a weapon in aim mode and the aim ray passes through the citizen (NpcWorld, max 45 m,
## not through a wall), it picks one of two behaviours at random (50 / 50):
##  * SURRENDER: hands up (the "surrender" clip built by NpcAnimBank), stops dead, turns to the player and stays like that as long as it can SEE
##    the player (within 35 m, in its field of view, no wall in between). When the player is gone for 0.8 s it waits 3-5 s more and walks on.
##  * FLEE: runs away along its route in the direction that leads away from the player (run clip of its gender: women jog, men run), avoiding
##    obstacles as before; stops running when the player is 45 m away or has been out of sight for 6 s, catches its breath and walks on.
##    A dead end where the only way leads towards the player makes it surrender instead.
## Section 5 (performance + bullets, this update):
##  * LOD by distance (NpcManager.set_lod): NEAR = full speed, MID = same as NEAR (reserved),
##    FAR = hidden, no animation, the AI/route runs at 2 Hz (it keeps walking/standing on its route, so it is where it should be when you come back).
##  * Shot at: NpcHitBox (zones head/chest/abdomen/arm/leg, damage per zone from WeaponController.ZONE_DAMAGE, 100 hp) -> NpcHitReact flinch per
##    zone, stagger, leg hit = limp; a wounded citizen runs away. At 0 hp: limp ragdoll (RagdollController), the corpse vanishes after 60-120 s.
## Gaits: IDLE (the player's idle), WALK (Walking.fbx), RUN (women: Jogging.fbx, men: the player's slow run).

## الكود مقسم في world/npc/actor/ (سلسلة وراثة)


## Parking (NpcManager): a spare citizen waits UNDER the map (hidden, no processing, not in the "npc" group) and comes back from there,
## so a replacement citizen is never built in the middle of the game.
func park(at: Vector3) -> void:
	remove_from_group("npc")
	global_position = at
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED


## CrowdPromoter: the player does not look at this (hurt) citizen: frozen completely until he is looked at again (nothing of his state is lost).
func sleep() -> void:
	remove_from_group("npc")
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	if _hitbox != null and is_instance_valid(_hitbox):
		_hitbox.call("set_alive", false)


func wake() -> void:
	add_to_group("npc")
	process_mode = Node.PROCESS_MODE_INHERIT
	visible = _lod != Lod.FAR
	if _hitbox != null and is_instance_valid(_hitbox) and not _dead:
		_hitbox.call("set_alive", true)
	_logic_acc = 0.0
	_far_acc = 0.0


func unpark(route_index: int, start_s: float, rng: RandomNumberGenerator) -> void:
	_rng = rng
	_speed_factor = rng.randf_range(0.92, 1.08)
	_persona = PersonaScript.make(rng)
	_set_route(route_index, start_s)
	_dir = 1.0 if rng.randf() < 0.5 else -1.0
	_event_t = rng.randf_range(4.0, 20.0)
	_scan_t = rng.randf_range(0.0, 0.12)
	add_to_group("npc")
	process_mode = Node.PROCESS_MODE_INHERIT
	visible = true
	_apply_transform(0.0, true)
	_play_for_speed(true)
