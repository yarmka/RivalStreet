extends Node3D
## الثوابت والمتغيرات والإشارات المشتركة

const GameSfx = preload("res://audio/GameSfx.gd")
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
const HeliGun = preload("res://vehicles/helicopter/HeliGun.gd")

# ───────────── mass / inertia ─────────────
const MASS := 1400.0
const COM := Vector3(0.0, 1.0, -0.4)                  # model space: origin under the mast, nose = +Z
const INERTIA := Vector3(7500.0, 8500.0, 3800.0)      # pitch (x), yaw (y), roll (z) - big = heavy, slow to start and slow to stop turning

# ───────────── engine / rotor ─────────────
const SPIN_UP_TIME := 5.0        # s from 0 to full rotor speed
const SPIN_DOWN_TIME := 14.0     # s from full to 0 after the engine is stopped
const ROTOR_MAX_RAD := 26.0      # rad/s of the drawn main rotor at 100 % (the real disc / blur look comes in section 2)
const TAIL_RATIO := 5.2          # the tail rotor turns faster than the main rotor

# ───────────── blades / damage (section 2) ─────────────
const BLADE_COUNT := 5           # the model's main rotor has 5 blades (72 deg apart)
const ROTOR_Y := 1.634           # model space: origin of the original MainRotor node (the split blade meshes keep their own coordinates)
const HUB_Y := 2.85              # model space: height of the blades (collision rays, disc)
const BLADE_A0 := -122.0         # deg: direction (atan2(z, x) in the mesh) of the first blade; the others follow every 72 deg
const HUB_R := 0.75              # mesh triangles closer than this to the mast belong to the hub (they never break off)
const BLADE_ROOT := 0.6          # m from the mast to the start of a blade
const BLADE_LEN := 3.6           # root -> tip = 4.2 m
const BLADE_SAMPLES: Array[float] = [1.2, 2.4, 3.3, 4.2]   # radii tested for contact (swept between two physics steps)
const BLADE_HP := 100.0          # integrity of a blade base
const BLADE_DMG_RATE := 55.0     # hp/s at full rotor speed while a blade rubs something (about 2 s to break off)
const BLADE_BITE := 6.0          # extra hp lost at the first moment of contact (scaled by rotor speed)
const BLADE_HIT_SLOW := 0.0      # rotor_power lost per second while blades rub (gradual, never an instant stop)
const BLADE_PUSH := 0.3          # reaction force on a hit = weight * this * rotor speed (lowered: less bounce when the blades touch something)
const BLADES_FAIL_COUNT := 2     # broken blades that destroy the rotor system for good
const DISC_RADIUS := 4.3
const DISC_ALPHA := 0.62         # rotor disc opacity (was 0.45): a little clearer; the blades are hidden while the disc shows

# ───────────── braking: stronger stop when the stick is released / pushed against the motion ─────────────
const BRAKE_DRAG := 0.22         # 1/s extra horizontal drag while the stick is against the motion
const RELEASE_DRAG := 0.10       # 1/s extra horizontal drag while the stick is released
const BRAKE_TILT_BOOST := 1.3    # attitude rate / torque multiplier while braking (the body swings to the braking tilt faster)

# ───────────── tail boom (breaks in the middle after a hard hit) ─────────────
# ───────────── damage / fire / explosion ─────────────
const HULL_HP := 600.0           # bullets (18 each): ~33 hits; at 0 a fuse starts and the helicopter blows up
const BURN_FRAC := 0.45          # below this share of the hull: it burns (flames + black smoke)
const FUSE_TIME := 2.5           # s from "hull destroyed" to the explosion
const EXPLODE_SPEED := 12.0      # m/s: contact impulse / mass of the whole body: a hard crash or a fall = explosion
const HELI_BLAST_RADIUS := 9.0   # one rocket within this distance of the helicopter destroys it completely

const TAIL_CUT_Z := -3.1         # model space: where the tail boom breaks (middle of the boom)
const TAIL_JAG := 0.08           # m: ragged edge of the break
const TAIL_BREAK_SPEED := 8.0    # m/s: tail contact impulse / mass at which the tail breaks off
const TAIL_HIT_Z := -2.0         # chassis space: contacts behind this belong to the tail
const TAIL_MASS := 40.0          # kg lost with the tail
const TAIL_SPIN := 0.9           # rad/s^2: torque of the main rotor that turns the body when the tail rotor is gone (airborne only)

# ───────────── lift ─────────────
const COLLECTIVE_HOVER := 1.0    # thrust / weight at full rotor speed and the lift button released = hover
const COLLECTIVE_UP := 1.5      # lift button held
const COLLECTIVE_DOWN := 0.40    # descend button held (low: a real, fast descent)
const COLLECTIVE_RATE := 0.6    # how fast the collective moves (1/s) - smooth, no sudden change of speed

# ───────────── drag (gives the steady speeds, no artificial limit) ─────────────
const DRAG_H_LIN := 0.05         # 1/s   (always)
const DRAG_H_ROTOR := 0.03       # 1/s   extra, scaled with the rotor speed
const DRAG_H_QUAD := 0.0035       # 1/m
const DRAG_V_LIN := 0.04
const DRAG_V_ROTOR := 0.35       # the rotor disc damps the climb / descent rate
const DRAG_V_QUAD := 0.012

# ───────────── turning: target rate (rad/s), response (1/s), maximum acceleration (rad/s^2) ─────────────
const RATE_PITCH := 0.38
const RATE_ROLL := 0.36
const RATE_YAW := 0.55
const GAIN_PITCH := 2.6
const GAIN_ROLL := 2.6
const GAIN_YAW := 1.6
const ACC_PITCH := 0.9
const ACC_ROLL := 0.5
const ACC_YAW := 0.26            # slow, heavy turning
const LEVEL_RATE := 0.5          # 1/s of the self-levelling assist
const LEVEL_MAX_TILT := 1.05     # rad (60 deg): beyond this the assist is off (section 4: the player recovers by hand)
const TILT_TAN := 1.0           # section 3: full stick tilts the rotor axis towards the wanted direction by atan(0.85) = 40 deg (cruise ~100 km/h)
const STICK_GAIN := 1.35         # a stick pushed ~75 % already gives the full tilt (a thumb rarely reaches the rim)
const TILT_GAIN := 0.85          # 1/s attitude response
const TILT_RATE := 0.8           # rad/s max tilt rate (the acceleration limits below still make it heavy)
const YAW_ALIGN_GAIN := 0.4      # 1/s: the nose follows the camera heading while the stick is held
const LIFT_CUT_DOT := -0.1       # section 4: up-axis . world-up below this = upside down -> no lift
const LIFT_BACK_DOT := 0.35      # back above this (about 70 deg from upright) the lift returns
const LIFT_RESTORE_RATE := 1.0   # 1/s smooth return of the lift
const RECOVER_TORQUE := 1.5      # turning torque multiplier while the lift is cut (helps the pilot level it)
const ENTER_DIST := 3.4          # boarding: the round \"get in\" button shows when the player is this close (horizontally) to the helicopter
const EXIT_MAX_AGL := 1.5        # getting out needs the skids (almost) on the ground ...
const EXIT_MAX_KMH := 12.0       # ... and almost no speed
const CAM_PRESETS := [
	{"name": "خلف الهليكوبتر", "arm": 9.0, "pitch": -0.28, "fov": 70.0, "fp": false, "up": 2.2, "z": 0.0, "shoulder": 1.5},
	{"name": "بعيد", "arm": 16.0, "pitch": -0.36, "fov": 66.0, "fp": false, "up": 2.4, "z": 0.0, "shoulder": 2.2},
	{"name": "قمرة القيادة", "arm": 0.0, "pitch": 0.0, "fov": 85.0, "fp": true, "up": 2.05, "z": 0.95, "shoulder": 0.0},
]
const DIAG := true               # writes user://heli_diag.txt while flying (what slows the helicopter when the stick is pushed): set false when done
const GROUND_AGL := 0.35         # m: lower than this the skids are on the ground: no pitch / roll, only turning

var chassis: RigidBody3D
var _hi_prev := Transform3D.IDENTITY   # after-step chassis poses for smooth rendering (physics runs at 60 Hz)
var _hi_curr := Transform3D.IDENTITY
var _hi_pf := -1
var piloted := false
var engine_on := false
var rotor_power := 0.0           # 0..1 (blade speed / full speed)

var _collective := COLLECTIVE_HOVER
var _agl := 1000.0
var _parked_t := 0.0
var _kb_pitch := 0.0
var _ext := {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "lift": false, "descend": false}
var _main_rotor: Node3D
var _tail_rotor: Node3D
var _main_ang := 0.0
var _tail_ang := 0.0
var _snd_loop: AudioStreamPlayer3D       # sound (section 5): live engine loop
var _snd_blades: AudioStreamPlayer3D     # rotor slap layer
var _snd_wind: AudioStreamPlayer3D       # air-flow layer
var _snd_start: AudioStreamPlayer3D      # recorded spin-up
var _snd_stop: AudioStreamPlayer3D       # recorded spin-down
var _snd_warn: AudioStreamPlayer         # sink-rate warning (2D, only the pilot hears it)
var _snd_state := 0                      # SND_OFF / SND_STARTING / SND_RUNNING / SND_STOPPING
var _snd_w := 0.0                        # 0 = only the recording is heard, 1 = only the live loop
var _snd_eng_prev := false
var _snd_ph := 0.0
var _snd_spd := 0.0                      # smoothed horizontal speed 0..1 (30 m/s = 1)
var _snd_air := 0.0                      # smoothed air speed 0..1 (32 m/s = 1)
var _snd_vy := 0.0                       # smoothed vertical speed (m/s, + = up)
var _snd_bl := 0.0                       # smoothed linear gains of the rotor-slap / wind layers
var _snd_wi := 0.0
var _warn_active := false
var _warn_gain := 0.0
var lift_cut := false            # section 4: upside down, no lift until it is level again
var _lift_gate := 1.0
var _pilot: CharacterPlayer       # the player sitting in (null = nobody)
var _tc_node: TouchControls
var _prompt_on := false
var _cam_idx := 0
var _cam_ay := 0.0        # smoothed camera anchor height (see the camera rig call)
var _cam_ay_ok := false
var _cam_reset := true
var _f_prev := false
var _light: SpotLight3D
var wrecked := false             # rotor system destroyed: permanent, no repair - a new helicopter must be requested
var _rotor: Node3D
var _blade_mi: Array[MeshInstance3D] = []
var _blade_mesh: Array[ArrayMesh] = []
var _blade_centre: Array[Vector3] = []   # centre of each blade in rotor-mesh space
var _blade_dir: Array[Vector3] = []      # blade direction (horizontal, unit) in rotor-mesh space at rotor angle 0
var _blade_hp: Array[float] = []
var _blade_alive: Array[bool] = []
var _blade_touch: Array[bool] = []
var _prev_loc: Array = []        # per blade: sample positions of the last step (chassis space), for the swept test
var _blade_mat: StandardMaterial3D
var _debris_mat: StandardMaterial3D
var _disc: MeshInstance3D
var _disc_mat: ShaderMaterial
var _player_rid := RID()
var _opts: Dictionary = {}       # the helicopter settings (gear button, TouchControls.heli_settings): id -> bool, missing = ON
var _cs_cabin: CollisionShape3D
var _cs_tail: Array[CollisionShape3D] = []
var _last_cabin := true
var _last_tail := true
var _last_ccd := true
var _last_inertia := true
var _last_adamp := true
var _diag_file: FileAccess
var _diag_t := 0.0
var _diag_hits := 0
var _diag_hit := ""
var _diag_minpow := 1.0
var tail_broken := false
var hull_hp := HULL_HP
var exploded := false
var _gun: HeliGun                 # the two bullet guns (the barrels on both sides of the cockpit); FIRE = touch h_fire / key X
var _fuse := -1.0
var _burning := false
var _grace := 1.5                # s after spawn / teleport without crash explosions (depenetration impulses)
var _owner_peer := 0             # puppet: the peer that flies the real helicopter
var _seat_xf := Transform3D.IDENTITY
var _seat_scale := Vector3.ONE
var _pilot_rids: Array[RID] = []   # every physics body of the seated player (body, ragdoll bones): ignored by the chassis and by the blade / ground rays
var _pilot_bodies: Array[PhysicsBody3D] = []
var _seat_ok := false            # the pilot's body sits visibly in the cockpit
var _puppet_seat: CharacterPlayer
var _puppet_seat_xf := Transform3D.IDENTITY
var _puppet_scale := Vector3.ONE
static var _rust_src: StandardMaterial3D
static var _rust_mat: StandardMaterial3D
var _tail_piece: Node3D
var _tail_rear_mesh: ArrayMesh
var _tail_cap_c := Vector3(0.0, 2.0, TAIL_CUT_Z)
var _tail_cap_r := 0.15
var _fx: Array = []              # break effects: {sp, light, next, age, life, smoke, parent}
var _wires: Array = []           # [pivot, phase]
var _fx_tex: GradientTexture2D
var _fx_t := 0.0
var _brake_k := 0.0
var _prev_v := Vector3.ZERO      # linear velocity of the previous step: a real crash must change the speed, a contact-impulse spike alone must not


## Chassis that reports how hard its TAIL is hit (impulse of the contacts behind TAIL_HIT_Z), so the tail can break.
class HeliBody extends RigidBody3D:
	var tail_impulse := 0.0
	var total_impulse := 0.0
	var heli: Node

	func take_damage(amount: float) -> void:
		if heli != null:
			heli.call("heli_damage", amount, false)

	## A bullet that hit the body at pos (bullets call this instead of take_damage so the hit zone is known).
	func bullet_hit_at(pos: Vector3, amount: float) -> void:
		if heli != null:
			heli.call("heli_bullet", pos, amount)

	func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
		var inv := state.transform.affine_inverse()
		var s := 0.0
		var tot := 0.0
		for i in state.get_contact_count():
			var lp: Vector3 = inv * state.get_contact_local_position(i)
			var im := state.get_contact_impulse(i).length()
			tot += im
			if lp.z < -2.0:
				s += im
		tail_impulse = s
		total_impulse = tot


# ───────────── multiplayer (world/LanNet.gd calls net_pack / net_apply) ─────────────
# The pilot's device simulates the helicopter and sends its pose, rotor and engine state. Every other device keeps a PUPPET copy of it
# (net_puppet = true, set by LanNet BEFORE the node enters the tree): no physics, no boarding, no blade tests, it only follows the packets.
var net_puppet := false
var net_piloted := false          # puppet: the remote player is sitting in it right now
var net_age := 0.0                # puppet: seconds since the last packet
var _net_tgt := Transform3D.IDENTITY
var _net_have := false
var _net_rotor := 0.0
var _net_final := 0
var _net_flown := false
var _net_buf := NetInterp.new()   # puppet: timestamped poses, drawn 0.1 s in the past


## A spinning blade that touches the (local) player kills him at once. Every device tests only ITS OWN player against every helicopter
## (its own and the puppet copies of the others), so the blades that kill him are the ones he sees; the kill goes through vehicle_hit().
var _kill_prev_ang := 0.0


# ───────────────────────────────────────────── SECTION 5: sound ─────────────────────────────────────────────
# Recorded spin-up (heli_start) -> live loop (heli_loop, seamless) -> recorded spin-down (heli_stop). The recordings and the loop are cross-faded
# (equal power) by the real rotor speed, so a blade strike, a restart while still spinning or "spin_up off" never leaves a gap or a jump.
const SND_OFF := 0
const SND_STARTING := 1
const SND_RUNNING := 2
const SND_STOPPING := 3
const SND_ENGINE_DB := -2.0       # level of the engine at full rotor speed (loop and recordings)
const WARN_SINK_ON := 8.0         # m/s of descent that starts the sink-rate warning
const WARN_SINK_OFF := 4.5        # ... and the level that stops it again (hysteresis: it never flickers)
const WARN_MIN_AGL := 4.0         # no warning for the last metres (a normal landing)
const WARN_URGENT_S := 4.0        # seconds to the ground at the current sink rate: the warning gets higher and louder


# ───────────── boarding animation (assets/animations/Enter_Helicopter.tres: the clip taken out of swat_enter_helicopter.glb) ─────────────
const CLIP_ENTER := "res://assets/animations/Enter_Helicopter.tres"
const CLIP_KEY := "enter_heli"
const SEAT_HIPS := Vector3(0.0, 1.4, 0.7)    # where the hips end up, in the helicopter's space (x sideways, y up, z towards the nose): tune here if the body sits too high / low / far
var _enter_t := -1.0                         # < 0: no boarding in progress
var _enter_len := 2.8
var _enter_from := Vector3.ZERO              # visual_root start (world)
var _enter_end_local := Vector3.ZERO         # visual_root end, in the chassis space (follows the helicopter if it drifts)
var _enter_p: CharacterPlayer
