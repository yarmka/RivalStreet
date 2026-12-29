extends Node
## CarDamage, ملف 0: كل الثوابت والمتغيرات، وتعريف الدوال اللي تكتب في ملفات أعلى السلسلة.
## الترتيب: State -> Carve -> Helpers -> Debris -> Fire -> Shapes -> Sway -> Wear -> Parts -> Crash -> Hits -> Net -> CarDamage.gd

# ───────────── TUNE HERE ─────────────
const FORCE := {"pistol": 55.0, "uzi": 40.0, "m4": 70.0, "akm": 85.0, "sniper": 210.0, "shotgun": 45.0, "rpg": 900.0}   # load per bullet
const FORCE_DEFAULT := 60.0
const DECAY := 0.55            # 1/s: how fast the shock load fades (a lone bullet is forgotten in ~2 s)
const KIND_STRENGTH := {"hood": 1.6, "bar": 2.0}   # per part kind: hood latch and bumpers are weaker so they open / hang in an ordinary crash (the rest keep STRENGTH)
const STRENGTH := 4.0          # every part holds this many times more load before it breaks (was 2.2: doors / hood / mirrors came off in ordinary crashes)
const WEAR_SHARE := 0.03       # share of every hit that stays for good (was 0.06: small bumps slowly weakened every part)
const REACH := 0.22            # model units around a part's box that still count as touching it
const CRASH_FREE_DV := 1.5     # m/s of speed lost in ONE physics step that is still harmless
const CRASH_GAIN := 60.0       # load per m/s above that
const CRASH_MIN_DV := 2.5      # m/s of SIDEWAYS / FORWARD speed lost in ONE physics step before it counts as a crash at all (bumps, kerbs, the ground
                               # edge of a bumper shape at 100+ km/h gave big contact impulses and broke the car apart for no reason)
const BLAST_R := 9.0           # m: a rocket blast loads every part closer than this
const BLAST_FORCE := 1400.0
const MAX_DEBRIS := 14
# ───────────── EXPLOSION (car health) ─────────────
## The car has HP. Bullets, crashes and blasts take it away. At BURN_HP the car catches fire (flames + smoke, HP keeps falling by itself), at 0 it EXPLODES
## like an RPG hit (ExplosionFx: kills the driver / people close by, throws the car, breaks the parts, the blast is sent to the other players) and
## stays as a charred wreck that cannot be driven until it is called again from the phone (CarSystem repairs it then).
const CAR_HP := 600.0
const HOOD_MAX_OPEN := 1.75      # rad (100 deg): how far a hood with a broken latch swings open before it hits its stop
const HOOD_BREAK_SPEED := 18.0   # m/s (80 km/h): a hood whose latch is broken (open) tears off at this speed
const BURN_HP := 30.0            # at or below this HP the car is on fire
const BURN_DRAIN := 3.0          # HP per second while it burns (30 HP = about 10 s to the explosion)
const HP_PER_FORCE := 0.04       # HP lost per point of bullet FORCE (m4 70 = 2.8 HP, akm 3.4, sniper 8.4, pistol 2.2): about 90 M4 bullets
const HP_BULLET := 5.0           # HP lost per bullet anywhere on the car
const HP_BULLET_FRONT := 8.0     # ... per bullet on the engine / hood / front part
const FRONT_FROM := 0.6          # the front zone starts at this share of the body length (0 = rear, 1 = nose)
const HP_PER_MS := 2.5           # crash: HP lost per m/s of speed lost in the hit (10 m/s = 25 HP, 30 m/s = 75 HP)
const HP_PER_CRASH := 0.02       # HP lost per point of crash load (a 10 m/s wall hit = about 9 HP)
const BLAST_HP := 475.0          # x k (0.2..1 by distance) of a close RPG: k > 0.67 destroys the car at once, further away it only sets it on fire
const FIRE_BIG_S := 45.0         # seconds the wreck burns with big flames
const FIRE_SMOKE_S := 150.0      # seconds the wreck smokes (then the fire node is removed)
const ExplosionFxS = preload("res://weapons/ExplosionFx.gd")
const FireFx = preload("res://weapons/FireFx.gd")
const GROUND_CLEAR := 0.05   # m (model space): the lowest a hanging part may sag
const DEBRIS_MAX_SPEED := 16.0   # m/s cap for a broken part (no more rockets)
const DEBRIS_MAX_SPIN := 9.0     # rad/s cap
const DEBRIS_LIFE := 25.0      # seconds a broken part stays on the ground
## kind: "bar" (2 anchors: +X end / -X end), "hood" (latch + hinge; "flip": true = a trunk lid, hinged at the FRONT), "single" (1 anchor, droops with the stress), "door" (1 anchor, no pose: Car.gd moves the driver door)
## "hole": true = once this part is gone its place is an opening that bullets fly through (real doors only, not spoilers)
## anchors: n = place inside the part's box (0..1 on MODEL x / y / z: x sideways, y up, z forward), limit = load that breaks it, after = anchor index that must be dead first
## find: node name pattern (default key + "*").  shape: true = own collision shape on the chassis (Car._add_part_shapes).  extra: loose nodes that go with the part.
## carve: [{src: mesh name pattern, by: "all" (move the whole mesh) | "tri" (triangles whose centre is in the box) | "comp" (connected pieces whose centre is in the box),
##          optional min_nx (by "tri"): only triangles with |normal.x| >= min_nx (sideways facing) are taken,
##          "mirror" (+ mirror_of: node name of the door on the other side): the triangles of the MIRRORED door box that have no twin on that side (see PASSENGER DOOR above),
##          min / max: box in BODY units (x -1..1 across the width, y 0..1 up, z 0..1 rear to front), max_size: biggest piece (same units),
##          optional tri_min / tri_max (by "comp" only): the pieces are chosen by their centre as usual, but only their triangles whose centre is inside this box are taken
##          (the Audi's front + rear door skin is ONE piece: tri_min z cuts the front door out of it)}]  (see prepare())
const MeshBank = preload("res://boot/MeshBank.gd")   # نتيجة القص تنقرأ مخبوزة بدل ما تنحسب كل تشغيل
## ملف كل سيارة: vehicles/cars/<id>/<id>_damage.gd (سيارة جديدة = ملف + سطرين هنا)
const CARS := {
	"matv": preload("res://vehicles/cars/matv/matv_damage.gd"),
	"landcruiser": preload("res://vehicles/cars/landcruiser/landcruiser_damage.gd"),
	"nissan": preload("res://vehicles/cars/nissan/nissan_damage.gd"),
	"supra": preload("res://vehicles/cars/supra/supra_damage.gd"),
	"bmw": preload("res://vehicles/cars/bmw/bmw_damage.gd"),
	"challenger": preload("res://vehicles/cars/challenger/challenger_damage.gd"),
	"audi": preload("res://vehicles/cars/audi/audi_damage.gd"),
	"m5": preload("res://vehicles/cars/m5/m5_damage.gd"),
}
const CFG := {
	"matv": CARS["matv"].PARTS,
	"landcruiser": CARS["landcruiser"].PARTS,
	"nissan": CARS["nissan"].PARTS,
	"supra": CARS["supra"].PARTS,
	"bmw": CARS["bmw"].PARTS,
	"challenger": CARS["challenger"].PARTS,
	"audi": CARS["audi"].PARTS,
	"m5": CARS["m5"].PARTS,
}
const MIRROR_CELL := 0.004   # m: two centres closer than about this are "the same triangle" on the two sides of the car
static var _debris: Array = []
static var _mat: PhysicsMaterial
var car: Node3D
var model: Node3D
var chassis: RigidBody3D
var car_id := ""
var _parts: Array[Dictionary] = []
var _mine: Array = []   # the debris bodies of THIS car (kept above the ground every physics step)
var hp := CAR_HP
var _replay := false      # true while an event from another device is replayed here (never sent back out)
var _originated := false  # this device decided a hit on this car (shooter / driver): it decides burn-down and the explosion
var _got_remote := false  # another device sent a hit on this car
var max_hp := CAR_HP   # the health ring (TouchControls) and the repair read this
var burning := false
var exploded := false
var _fire: Node3D
var _fire_parts: Array = []
var _fire_light: OmniLight3D
var _fire_t := 0.0
# ───────────── crumple + driving damage (cars section 3) ─────────────
## Every crash dents the zone it hit (front / rear / left / right) a little more, for good (until repair): the body is drawn shorter /
## narrower there, the bouncing back of the car shrinks (a crumple zone eats the energy), and the damage reaches the driving:
##   - front damage = a weaker engine and a lower top speed (power_factor),
##   - a hit near a wheel bends it: that wheel drags and grips less, and the car pulls towards the damaged side (pull_bias / wheel_damage).
const CRUMPLE_FORCE := 1400.0    # crash load (see CRASH_GAIN) that dents a zone completely: a 10 m/s hit is about a third of it
const DENT_LEN := 0.0            # share of the car's length a fully dented front / rear loses
const DENT_SIDE := 0.0           # share of the width a fully dented side loses
const DENT_ABSORB := 0.85        # how much of the bounce a fully dented zone takes away
const DENT_BOUNCE := 0.12        # the chassis' bounce on a clean car (CarCollision)
const WHEEL_TEAR_FORCE := 2800.0   # crash load of ONE contact that can tear a wheel off (about a 21 m/s hit), together with a badly bent wheel
const HEADLIGHT_FORCE := 650.0   # crash load of ONE contact that can smash a head lamp (about an 8 m/s hit) - and only if it lands right on that lamp
const STALL_FORCE := 300.0      # (not used any more: a crash never switches the engine off, it only weakens it, see ENG_WEAR_*)
const ENG_WEAR_FRONT := 1100.0   # crash load on the FRONT that wears the engine out completely (a 10 m/s front hit is about 0.45 of it)
const ENG_WEAR_OTHER := 2800.0   # the same for a hit anywhere else on the body
var eng_dmg := 0.0               # 0..1 engine wear from crashes (power_factor); repair() resets it
const PULL_MAX := 0.12           # rad of steering the pull of a fully damaged front corner adds
var dent := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])        # 0 front, 1 rear, 2 left (+X), 3 right: 0..1
var wheel_dmg := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])   # 0..1 per wheel: FL, FR, RL, RR (the order of the car's wheels)
var _vis := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])        # the dent as drawn (it eases towards `dent`)
var _xf0 := Transform3D.IDENTITY
var _mbox0 := AABB()
var _vis_ready := false
const SAG_MAX := 0.035   # m: most ride height a fully crushed corner loses
# mass that left the car with the parts that tore off (kg) and the mass-weighted sum of where they were (car space): the car gets lighter and its balance moves
var lost_kg := 0.0
var lost_moment := Vector3.ZERO
var gone_n := 0
var _deformer: CarDeform = null
## The body mesh crush of ONE crash (CarDeform.gd): the energy the body absorbed, spread over the width of the contact patch.
# ───────────── soft body (cage) crashes: the M4 ─────────────
const PULSE_TIME := 0.45
var _soft: CarSoftBody = null
var _bay: Node3D = null            # CarEngineBay: the mechanical parts under the hood
var _loose := CarLooseTrim.new()   # grille, plates, badges: pop off whole
var _pulse_t := PULSE_TIME       # the elastic part of a hit: the body shortens a few cm, then stretches back
var _pulse_amp := 0.0
var _pulse_side := false
var wrecked := false             # a heavy frontal crash broke the drivetrain: the car cannot move until repaired
var wheel_shift: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]   # car metres: where each wheel went (FL FR RL RR)
const ABSORB_SHARE := ImpactModel.ABSORB_SHARE   # share of m dv^2 the body absorbs in a hit (the rest is the bounce)
# ───────────── staged damage: what opens and what tears off, by the force of the hit ─────────────
const STAGE_NEAR := 0.35     # m: a part this close to the contact gets the full force of the hit
const STAGE_FAR := 1.6       # m: ... and from here on nothing
const DOOR_FRAME_SHARE := 0.4   # share of a far hit that still reaches a door through the body frame (a huge frontal crash springs the doors)
const INNER_NAME := "InnerBack"
var _inner: StandardMaterial3D = null
var _inner_meshes: Array = []
const DOOR_STRAIN_OPEN := 0.07   # m the door frame may change before the latch lets go
const DOOR_STRAIN_OFF := 0.30    # m: ... and before the hinges tear
# ───────────── the collision shapes follow the crush ─────────────
## A crushed nose that still collides where the old nose was would float in front of the wall. After a crush the convex hulls of the chassis (belly, cabin,
## the parts) are pressed back with the same rule as the mesh: the push fades from the contact face to zero at the cabin. Deferred (never inside the physics step).
var _shapes_orig: Array = []   # {hull: ConvexPolygonShape3D, pts: PackedVector3Array}: the undamaged hulls (repair puts them back)
## Nodes that are children of the CAR but belong to the BODY (the instrument cluster): they must lean, dive and bounce with it. Their pose is rest * the
## sway of the body (the same rotation about the same pivot the model gets, written in the car's space).
var _body_nodes: Array = []   # {n: Node3D, rest: Transform3D}
# ───────────── body sway (section 4: visual only, the chassis physics is untouched) ─────────────
## The body leans on springs above the chassis: it dives when braking, squats when accelerating and rolls outwards in a turn. Pitch / roll are
## driven by the chassis' real acceleration (seen in the car's own axes) and written on `model` after _xf0 (the same place as the dents).
const SWAY_FREQ := 10.0          # rad/s of the body spring
const SWAY_DAMP := 0.75          # damping ratio (under 1 = it rocks a little after a change)
const SWAY_PITCH_PER_ACC := 0.0038   # rad per m/s^2 of braking / acceleration
const SWAY_ROLL_PER_ACC := 0.0032    # rad per m/s^2 of cornering
const SWAY_PITCH_MAX := 0.040     # rad (about 5.7 deg)
const SWAY_ROLL_MAX := 0.045
const SWAY_CRASH_K := 0.015      # rad/s of body spin per m/s of crash speed change
const SWAY_LAND_K := 0.16        # heave speed per m/s of landing fall
const SWAY_ACC_CLAMP := 16.0     # m/s^2: a crash spike must not throw the body (the crash has its own kick, section 5)
var _sw_p := 0.0       # pitch, + = nose down
var _sw_pv := 0.0
var _sw_r := 0.0       # roll, + = the top leans to -X (the right side)
var _sw_rv := 0.0
var _sw_af := 0.0      # smoothed acceleration along the car (+ forward)
var _sw_al := 0.0      # smoothed acceleration sideways (+ towards the driver's side)
var _sw_v0 := Vector3.ZERO
var _sw_y := 0.0       # heave: the body sinks on the springs (m, - = down)
var _sw_yv := 0.0
var _sw_air := 0.0     # seconds without ground under the wheels
var _sw_vy_min := 0.0  # fastest fall during that time
var _sw_on := false
const SWAY_HEAVE_MAX := 0.06
# ───────────── crash ─────────────

var _prev_v := Vector3.ZERO
# ───────────── broken pieces: bumpers and skirts snap apart along jagged lines ─────────────
## A segmented part has Seg_* children. The piece that is hit cracks loose and hangs from the break line; a harder (or second) hit knocks it off
## while the rest of the part stays on the car.
const SEG_NEAR := 0.05          # m: a piece this close to the contact gets the full hit
const SEG_FAR := 0.6            # m: ... this far only what the frame passes on
const SEG_FRAME_SHARE := 0.45   # share of a hit on the part that shakes all of its pieces
const SEG_DROOP := 0.17         # rad a cracked bumper piece hangs
const SEG_DROOP_SKIRT := 0.06
const SEG_FALL_SPEED := 22.0    # m/s (80 km/h): a hanging piece is torn off by the wind
const SEG_BULLET_MAX := 220.0   # loads above this are crashes, not bullets
var _seg_pending: Array = []    # pieces that fall off as soon as the soft body has bent them
## A bent wheel shakes the whole body once you pick up speed.
var _shake_t := 0.0
# ───────────── sprung doors ─────────────
const SPRUNG_AT := 0.45      # share of the door's strength: past it the latch breaks (before the hinges do)
var _v_prev := Vector3.ZERO
var _acc := Vector3.ZERO
var _smoke: Node3D = null


# ───────────── تنكتب في الملفات اللي بعده ─────────────

func _is_front_hit(world_pos: Vector3) -> bool:
	return false

func _hit_world(world_pos: Vector3, dir: Vector3, force: float, tyre_shot := false) -> void:
	pass

func _show_inner() -> void:
	pass

func _crumple_sync() -> void:
	pass

func _sway_xf() -> Transform3D:
	return Transform3D.IDENTITY

func is_damaged() -> bool:
	return false

func repair() -> void:
	pass
