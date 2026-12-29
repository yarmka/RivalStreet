extends Node3D
## الثوابت والمتغيرات والإشارات المشتركة

const CLIP_ENTER := "res://assets/animations/Entering_Car.fbx"
const CLIP_EXIT := "res://assets/animations/Exiting_Car.fbx"
const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT                 # game-size factor (was 1.3: a bit smaller now). 1.0 = real size
const Cars := preload("res://vehicles/cars/CarRegistry.gd")
const PROFILES := {
	"bmw": Cars.BMW.PROFILE,
	"supra": Cars.SUPRA.PROFILE,
	"challenger": Cars.CHALLENGER.PROFILE,
	"nissan": Cars.NISSAN.PROFILE,
	"audi": Cars.AUDI.PROFILE,
	"m5": Cars.M5.PROFILE,
	"landcruiser": Cars.LANDCRUISER.PROFILE,
	"matv": Cars.MATV.PROFILE,
}
## which car this node is (key of PROFILES): set BEFORE add_child (vehicles/CarSystem.gd)
var car_id := "bmw"
var real_wheelbase := 2.857 * SIZE_MULT   # set from the profile in _ready(): the model is auto-scaled at runtime so its wheelbase is exactly this
var real_length := 4.794 * SIZE_MULT       # fallback if the wheels are not found (overall length, m)
var half_track := 0.81 * SIZE_MULT
var front_yaw_fix := 0.34906585            # applied INSIDE the spin pivot, so the wheel turns around its own axle
var awd_ok := true                         # this car has the 4WD switch in its settings
var _prof: Dictionary = PROFILES["bmw"]
## ── DRIVING (section 2) ── a RigidBody3D "chassis" (top_level child) is the physics body; the 4 springs and tyres are computed in _physics_process (plain SI units, no VehicleBody3D). While parked / entering / exiting it is
## frozen and just follows this node; while seated it is live and this node follows it (interpolated). Tune the block below.
var WHEEL_R := 0.34 * SIZE_MULT         # tyre radius (m): per car, set from the profile ("wheel_r") in _apply_profile()
const SPRING_LEN := 0.30                # suspension length with no load (m): the wheel hangs this far below its mount at most
const SPRING_K := 31000.0               # N/m per wheel (was 40000: too stiff, every bump went straight into the body)
const DAMP_BUMP := 2200.0               # N*s/m damping while the spring is compressing (softer: swallows bumps)
const DAMP_REBOUND := 3700.0            # N*s/m damping while it extends (harder: the body settles without bouncing)
const BUMP_STOP_FROM := 0.86            # fraction of the travel where the progressive bump stop starts (later + gentler: no hard "wall" at the end of the travel)
const BUMP_STOP_GAIN := 3.5             # extra spring rate (x SPRING_K) inside the bump stop (was 6.0)
const TYRE_COMPLIANCE := 45.0           # 1/s: the tyre's own radial give; low-pass on the spring compression so a sharp edge is not a spike
const ARB_FRONT := 27000.0              # N/m anti-roll bar, front axle (resists body roll in corners)
const ARB_REAR := 19500.0               # N/m anti-roll bar, rear axle
const MASS := 1500.0
const LAUNCH_FORCE := 9500.0          # N at standstill (all of it on the 2 rear wheels): more than the tyres can hold -> wheelspin / burnout at launch
const ENGINE_POWER := 185000.0          # W: above ~20 m/s the force is power limited
const DOWNFORCE := 0.6                  # N per (m/s)^2 pressing the car on the road (high speed stability)
const SLIP_B_FRONT := 11.0              # tyre curve stiffness (TyreModel.lateral; the shape of the curve lives there). The rear is a bit stiffer = stable, the car does not spin by itself
const SLIP_B_REAR := 13.8
const MAX_SPEED := 52.0                 # m/s (~223 km/h): the engine fades out towards it
const REVERSE_FORCE := 5000.0
const MAX_REVERSE := 16.0               # m/s
const BRAKE_FORCE := 6500.0             # N per wheel
## per-car physics: the default is the constant above; a PROFILES entry overrides it (keys mass / launch / power / max_speed / brake / reverse / spring_len / com_y / cam_dh / eye), see _apply_profile()
var p_mass := MASS
var p_launch := LAUNCH_FORCE
var p_power := ENGINE_POWER
var p_max_speed := MAX_SPEED
var p_brake := BRAKE_FORCE
var p_reverse := REVERSE_FORCE
## realism block (per-car, from the profile; the defaults below = the old generic car)
var p_drag := 0.3                      # air drag = 0.5 x air density x Cd x frontal area (N per (m/s)^2)
var p_downforce := DOWNFORCE           # N per (m/s)^2 pressing the car down
var p_crr := 0.013                     # rolling resistance coefficient (force = crr x weight)
var p_drive := "rwd"                   # "rwd" | "fwd" (the AWD share comes on top of it)
var p_awd_front := AWD_FRONT           # share of the drive force that goes to the front axle in 4WD
var p_awd_always := false              # full-time 4WD: no switch, always on
var p_grip_f := GRIP_FRONT             # tyre friction coefficient, front / rear axle
var p_grip_r := GRIP_REAR
var p_soft_grip := 1.0                 # tyre grip on soft ground (sand / grass / gravel / mud) as a share of asphalt
var p_soft_roll := 1.0                 # rolling resistance multiplier on soft ground
var p_abs := true                      # ABS: the brake force never exceeds what the tyre can hold (no lock-up)
var p_lsd := Drivetrain.LSD_DEFAULT    # limited-slip lock of the driven axles (0 = open differential)
var p_brake_bias := Drivetrain.BRAKE_FRONT_BIAS   # share of the braking on the front axle
var p_aero_front := AeroModel.FRONT_SHARE          # share of the downforce on the front axle
var p_roll_f := 0.66                   # roll-centre height of the front axle (share of the centre-of-mass height)
var p_roll_r := 0.74                   # ... of the rear axle (higher = less body roll, more weight moved through the links)
var p_stiff := 1.0                     # spring / damper stiffness of the car (sports car > 1, soft SUV < 1); ride height is kept
var p_arb := 1.0                       # anti-roll bar scale (less = more body roll)
var _lost_kg := 0.0                    # mass of the parts torn off in crashes that is already taken off the body
var _wx_node: Node = null              # WeatherController (rain / snow on the road), found once a second
var _wx_t := 0.0
var _wx_wet := 0.0
var _wx_snow := 0.0
const CarPerfScript := preload("res://vehicles/physics/CarPerf.gd")   # torque curve helpers (also used by the garage estimate)
var p_tq: Array = [0.55, 0.28, 0.72, 0.19]   # engine torque curve [idle, rises-until, flat-until, drop-at-redline] (see CarPerf.torque_rel)
var p_tq_norm := 0.8                   # peak power / (peak torque x redline) of that curve
var _brake_heat := 0.0                 # 0..1: brake temperature (hard / long braking = fade)
var p_spring_len := SPRING_LEN
var p_belly_y := 0.30          # m: height of the collision underside above the tyres' lowest point (a low car sets "belly_y": its body must not sink into the ground at full bump)
var p_com_y := 0.32 * SIZE_MULT
var p_k := 1.0                 # spring / damper / anti-roll scale = mass / MASS (a heavier car keeps the same ride height and body motion)
var p_cam_dh := 0.0            # camera: added to the height of every chase / hood view (a tall car)
var p_eye := Vector3.ZERO      # camera: first-person eye point (car metres); ZERO = use the preset
const GRIP_FRONT := 1.5                 # tyre friction coefficient
const GRIP_REAR := 1.35
const AWD_TORQUE := 1.0                 # 4WD no longer adds free power (real cars do not): the gain is traction, 4 driven tyres instead of 2 ...
const AWD_FRONT := 0.40                 # ... a share of it goes to the front axle (so the rear wheels spin / slide less) ...
const AWD_GRIP := 1.0                   # ... (no extra tyre friction either)
const SPEED_SHOW := 1.0                 # the HUD shows the real speed (km/h)
const EXIT_MAX_SPEED := 3.0             # m/s: you can only get out when (almost) stopped
const DOOR_OPEN_DEG := 62.0
const CHALLENGER_DOOR_DB := 6.02   # Challenger only: door open / close sound twice as loud (+6.02 dB = x2 amplitude)
const ENTER_SKIP_T := 1.6                # (door gone) second of Entering_Car where the hand has let go of the handle and the door is open
const BOARD_SPEED := 1.8               # enter / exit animation playback speed (1.0 = original, was too slow)
const GRAB_TIME := 1.0                  # second of Entering_Car where the left hand is on the handle
const DOOR_CONTACT_TOL := 0.20          # m: the hand (palm) must be this close to the handle for the door to move: the door follows the HAND, never moves by itself
const DOOR_HOLD_MAX := 0.9              # s: the clip waits this long for the hand to reach the door; after that opening goes on (you must get through), closing is given up (the door stays open)
const DOOR_LATCH_F := 0.18              # a door pushed to within this fraction of closed latches shut (like a real one); more open than that it stays open
const FOOT_FLOOR_Y := 0.26 * SIZE_MULT              # ankle height above the ground when the feet are on the car floor
const ANIM_ANKLE_Y := 0.36              # ankle height of the animation when seated
var p_foot_y := FOOT_FLOOR_Y            # per car (profile key foot_y): the ankle height when the feet stand on this car's floor (a pickup's floor is much higher than a sports car's)

@export var handle_pos := Vector3(0.93, 0.95, -0.32) * SIZE_MULT
@export var seat_hips := Vector3(0.37, 0.56, -0.28) * SIZE_MULT
@export var wheel_center := Vector3(0.386, 0.88, 0.27) * SIZE_MULT
@export var wheel_radius := 0.17 * SIZE_MULT
@export var zone_half := Vector2(2.6, 3.6) * SIZE_MULT   # the area around the car (half sizes in metres: sideways, lengthways)
@export var show_markers := false
@export var show_debug := false   # the yellow "CAR scale=..." developer text was shown to every player at game start

enum S { IDLE, ENTERING, SEATED, EXITING }
var state := S.IDLE
var _model: Node3D
const ArmoredTurretScript := preload("res://vehicles/car/ArmoredTurret.gd")
const NO_EXHAUST_IDS: Array[String] = []   # no tailpipes, glow, sparks or backfire pops at all (_exh stays null)
const ARMORED_IDS: Array[String] = ["matv"]   # armoured trucks: roof machine gun, free camera, no exhaust, HP only (no breakable parts)
var _tg_prev_hd := 0.0   # armored truck free camera: the car heading of the last frame
var _turret: Node3D   # armored truck only: the rotating roof machine gun (vehicles/ArmoredTurret.gd)
var _door: Node3D
var _dmg: CarDamage   # breakable parts (vehicles/CarDamage.gd); null for a car without Part_* nodes


## How far the body has leaned / dived / bounced on its springs, as a transform in the car's space (identity at rest). Whatever sits IN the body (the driver, the
## passengers, the instrument cluster) is moved by it, so the inside of the car moves with the body and not against it.
func _body_delta() -> Transform3D:
	if _dmg != null and is_instance_valid(_dmg):
		return _dmg.body_delta()
	return Transform3D.IDENTITY
var _glass: CarGlass   # every window pane breaks on its own (vehicles/CarGlass.gd): all cars have it
var _door_rest := Transform3D.IDENTITY
var _door_parent := Transform3D.IDENTITY
var _hinge := Vector3.ZERO
var _sdoors: Dictionary = {}            # seat index -> {n: door node, rest, par, hinge, f, was, part}: the door of every passenger seat that HAS one (front passenger: BMW / Audi "Passenger_Door", Supra "DoorRF"; rear seats: "Rear_Door_L" / "Rear_Door_R"). A seat without an entry: he walks in without a door
var _door_f := 0.0
var _layer: CanvasLayer
var _fade: ColorRect
var _mod: CarPoseModifier
var _busy := false
var _running := false
var _clip := ""
var _vis0 := Transform3D.IDENTITY
var _c_end := Vector3.ZERO
var _c0y := 0.0
var _base_y := 0.0
var _dprog_open := 0.0     # how far the HAND has opened the door (0..1), only grows while the hand is on the handle
var _dprog_close := 0.0    # how far the HAND has pushed it shut (exit): only grows while the hand is on the door
var _gate_phase := 0       # 0 none, 1 hand opens the door, 2 hand pushes it shut
var _hold_t := 0.0         # how long the clip has been waiting for the hand
var _gate_grace := 0.0      # >0 for a moment after the hand touched the door: the touch test flickers around its threshold, this keeps it steady (no stop / go / stop of the clip)
var _ground_lift := 0.0    # vertical correction of the body so the feet never sink into the ground / never float at the end of the exit
var _foot_rel := 0.09      # lowest foot bone height above the body root when standing (measured from the clip itself)
var _vpos0 := Vector3.ZERO
var chassis: RigidBody3D
var _tc_node: TouchControls
var _lights: Array[SpotLight3D] = []
var _lights_on := false
var _head_broken := false               # BOTH front lamps are smashed: the lamp-mesh glow and the DRL go out (until repair)
var _head_dead: Array[bool] = [false, false]   # per head lamp (same order as _lights): smashed by a direct hit, no beam / flare for that lamp (until repair)
var _horn: AudioStreamPlayer
var _horn_t := 0.0
var _cam_idx := 0
## camera presets (car metres: h = pivot height above the ground, z = forward of the middle of the wheelbase, x = to the left, arm = distance behind it)
const CAM_PRESETS := [
	{"name": "خلف السيارة", "arm": 4.9, "h": 1.35, "z": -0.3, "x": -0.95, "pitch": -0.09, "fov": 74.0, "fp": false},
	{"name": "قريب منخفض", "arm": 3.8, "h": 1.10, "z": -0.3, "x": -0.80, "pitch": -0.04, "fov": 78.0, "fp": false},
	{"name": "مرتفع", "arm": 7.2, "h": 2.2, "z": -0.3, "x": -0.90, "pitch": -0.42, "fov": 70.0, "fp": false},
	{"name": "غطاء المحرك", "arm": 0.0, "h": 1.06, "z": 1.15, "x": 0.0, "pitch": -0.02, "fov": 84.0, "fp": false},
	{"name": "داخل السيارة", "arm": 0.0, "h": 1.17, "z": -0.22, "x": 0.41, "pitch": 0.0, "fov": 82.0, "fp": true},
]
var _cam_reset := true
## cinematic camera while getting in / out: 1 = boarding, 2 = leaving, 3 = swinging back behind the player
var _cin := 0
var _cin_t := 0.0
var _cin_dur := 4.0
var _cin_from: Dictionary = {}
var _cin_last: Dictionary = {}
var _cin_locked_player := false   # true while this cinematic holds the player's controls (the swing back after leaving the car)
var _thr := 0.0
var _spin := 0.0
var _slide := 0.0
var _ws := 0.0
var _whl_w: Array[float] = [0.0, 0.0]   # rear wheel spin speed (rad/s): left, right
var _whf_w: Array[float] = [0.0, 0.0]   # front wheel spin speed (rad/s): left, right (free-rolling, braked or driven: every wheel has its own spin)
var _slip_a: Array[float] = [0.0, 0.0, 0.0, 0.0]   # filtered slip angle of each tyre (TyreModel.relax)
var _gbx := Gearbox.new()               # the gearbox (physics/Gearbox.gd): the engine sound only reads it
const SurfaceLookupScript = preload("res://world/SurfaceLookup.gd")
const TyreSfxScript = preload("res://vehicles/audio/TyreSfx.gd")
var _tyre
var _wheel_pts: Array[Vector3] = []
var _grounded := 0
var _steer := 0.0
const FLIP_UP_Y := 0.35          # chassis up.y below this = the car is flipped (on its roof / side)
const FLIP_WAIT := 5.0           # seconds flipped and (almost) still before the car rights itself
const RIGHT_DUR := 1.3           # seconds the self-righting roll takes
var _flipped := false
var _flip_t := 0.0
var _righting := false
var _flooded := false           # the car went into a lake / the sea: it floats, dead (nothing works), then sinks
var _flood_done := false        # sunk and resting on the bottom: frozen
var _flood_t := 0.0
var _flood_probe := 0.0
var _flood_rest_t := 0.0
var _flood_wet_t := 0.0
var _in_water := false          # the car body is in the water right now (the driver is then thrown out, see CarDoors._on_button)
var _bailing := false           # jumping / falling out of a MOVING car (CarExit._bail_out): the door button and the seat pose wait for it
var _coast_t := 0.0             # s: the driverless car keeps rolling after the driver bailed out (the parking brake is weak while this runs)
var _right_t := 0.0
var _right_axis := Vector3.FORWARD
var _right_ang := 0.0
var _right_b0 := Basis.IDENTITY
var _right_p0 := Vector3.ZERO
var _right_y1 := 0.0
var _drive := false
## ── RPG blast (ExplosionFx._vehicles -> blast_hit): thrown a little, tumbles by where it was hit, the driver dies ──
const BLAST_RADIUS := 7.5            # m from the body centre
const WRECK_RESTORE_S := 25.0        # a car left on its roof / side cannot be entered, then it is set back on its wheels
var _blast_fly := false              # the chassis is free (physical) after a blast until it comes to rest
var _blast_t := 0.0
var _blast_still := 0.0
var _wrecked_t := 0.0                # > 0: wreck lying on its roof / side
var _burnt := false                  # exploded (CarDamage): a charred wreck, cannot be entered, stays where it is until the car is called again (repair_wreck)
var _seat_local := Transform3D.IDENTITY
var _t_prev := Transform3D.IDENTITY
var _t_curr := Transform3D.IDENTITY
var _pf_seen := -1   # physics frame whose after-step pose is stored in _t_curr
var _t_pre := Transform3D.IDENTITY   # chassis pose at the START of the latest physics tick (= before that step): _t_prev of the draw interpolation, exact even when 2-3 ticks run in one frame
const SeatsScript = preload("res://vehicles/cabin/CarSeats.gd")
const EngineSfxScript = preload("res://vehicles/audio/EngineSfx.gd")
const TyreFxScript = preload("res://vehicles/fx/TyreFx.gd")
const ExhaustFxScript = preload("res://vehicles/fx/ExhaustFx.gd")
const CrashSfxScript = preload("res://vehicles/audio/CrashSfx.gd")
const GameSfx = preload("res://audio/GameSfx.gd")
const Wallet = preload("res://ui/Wallet.gd")
var _fx
var _crash
var _hv_prev := Vector3.ZERO
var _crash_cd := 0.0
var _oh_prev: Dictionary = {}   # other players' cars touching this one in the last physics frame (online hits, section 7)
var _oh_cd := 0.0
var _hit_f_seen := -1        # physics frame of the last CrashPhysics hit already handled (section 6)
var _ctl_t := 0.0            # s left of the loss of control after a hit
var _ctl_total := 0.1        # s the loss of control lasts in all
var _ctl_s := 0.0            # 0..1 strength of that hit
var _ctl_lat := 0.0          # -1..1: how much of the hit pushed sideways (+ = towards the driver's side)
var _ctl_front := 0.0        # 0..1: how much of the hit came from the front
var _contact_t := 0.0
var _eng
var _exh
var _eng_started := false
var _stall_t := 0.0                     # s the engine stays dead after a hit on the hood / front (the pedal cannot restart it before this runs out)
var _eng_run_t := 0.0                   # seconds the engine has been running (the car only moves after ENGINE_WARMUP)
const ENGINE_WARMUP := 0.8              # after the engine catches it idles this long before the car starts to move
var _soft := 0.0                        # share of the tyres on sand / water (no skid marks, smoke or squeal there)
var _gas_v := 0.0
var _prompt_on := false
## wheel rig (built from the glb parts): per wheel index i (0 FL, 1 FR, 2 RL, 3 RR; +X = left): {steer, spin, front, rest_y}
var _whl: Array = [null, null, null, null]
var _whl_r := 0.38
## ── PUNCTURED TYRES ── a bullet on a tyre (CarDamage.bullet_hit -> tyre_shot) lets the air out: the car pulls towards that wheel, a skid mark follows it, the
## tyre scrubs / squeals; after SHED_AFTER seconds of driving on it the rubber is torn off (bare rim, blow-out bang). Called again from the phone = new tyres.
const FLAT_TIME := 2.5          # s: the tyre loses its air
const SHED_AFTER := 14.0        # s of DRIVING on a flat tyre until the rubber is torn off
const SHED_ALL_TYRES := false   # true: when it happens ALL four tyres lose their rubber, false: only the punctured one
const FLAT_DRAG := 150.0        # N per m/s of extra rolling drag on a flat wheel (pulls the car towards it)
const SHED_DRAG := 260.0        # ... and on a bare rim
var _flat: Array[float] = [0.0, 0.0, 0.0, 0.0]        # 0 = full of air .. 1 = flat
var _flat_on: Array[bool] = [false, false, false, false]   # punctured
var _shed: Array[bool] = [false, false, false, false]      # rubber torn off
var _gone: Array[bool] = [false, false, false, false]      # the whole wheel torn off by a very hard crash (section 5)
var _bend_vis: Array[float] = [0.0, 0.0, 0.0, 0.0]     # the camber / toe of each wheel as drawn (eases towards CarDamage.wheel_damage)
var _flat_t: Array[float] = [0.0, 0.0, 0.0, 0.0]           # seconds driven while flat
var _scrub: Array = [null, null, null, null]               # AudioStreamPlayer3D per wheel (scrub / squeal loop)
var _whl_ang: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _susp_dy: Array[float] = [0.0, 0.0, 0.0, 0.0]      # target hub offset from the rest position (metres), set by the physics
var _xs_f: Array[float] = [0.0, 0.0, 0.0, 0.0]          # tyre-compliance filtered spring compression (driving)
var _forest_grip: Array[float] = [1.0, 1.0, 1.0, 1.0]   # per wheel: extra tyre grip while the ground is the Mountain Forest terrain
const FOREST_GRIP := 1.18               # tyre grip multiplier on the Mountain Forest ground ONLY (other maps unchanged)
var _susp_vis: Array[float] = [0.0, 0.0, 0.0, 0.0]     # smoothed value used for drawing
var _hand_on := false


# ───────────── collision: 2 cheap convex shapes (lower body + cabin), no per-mesh trimesh ─────────────

var collision_rid := RID()
## Approach / departure angle: the underside of the collision body rises towards the nose and the tail (about 35 degrees), so on the way
## onto a slope the tyres climb first and the body no longer digs its flat front edge into the ground (the cars could not climb anything).
const CHAMFER_SLOPE := 0.70      # rise per metre of length at the ends (~35 deg)
const CHAMFER_LEN := 0.95        # m of the underside, measured from each end, that is lifted
const CHAMFER_MAX_RISE := 0.55   # m: highest the underside is lifted at the very end
var _ch_zlo := 0.0
var _ch_zhi := 0.0
var _ch_y := 0.30


var _head_meshes: Array[MeshInstance3D] = []
var _tail_meshes: Array[MeshInstance3D] = []
var _tail_lights: Array[OmniLight3D] = []
var _head_glow: StandardMaterial3D
var _tail_glow: StandardMaterial3D
var _brake_on := false
var _snow_mat: ShaderMaterial
var _car_snow := 0.0
var _wc: Node
var _lamp_state := -1
var _lamp_mats: Array[ShaderMaterial] = []
var _lamp_mi: Array[MeshInstance3D] = []
var _head_src: Array = []
var _tail_src: Array = []
var _flares: Array = []
var _beams: Array[MeshInstance3D] = []
var _flare_tex: GradientTexture2D
var _emis: Array = []        # glb lamp materials that glow by themselves (Challenger): their strength follows DRL / lights / brake
var _drl_on := true          # daytime running lights: on whenever the car is intact (like the BMW's own DRL strips)
var _has_drl_parts := false  # the glb has its own Lamp_Drl_* parts (else the head lamp parts glow at DAY_HEAD_FRAC by day)
var _lens_discs: Array = []  # a car whose glb has no lamp meshes at all (M-ATV) gets small glowing lens discs: {"mat", "kind"}


const DRL_NATIVE_CARS: Array[String] = ["bmw", "challenger"]   # their glb has DRL geometry that glows by itself
const DRL_EMIT := 4.0        # DRL strip brightness (a bit above white: the bloom picks it up)
const DRL_FLARE := 0.55      # glare sprite strength of a DRL (full lights = 1.0)
const DRL_EMIS_FRAC := 0.45  # Challenger: strength of its glowing headlamp mesh with the lights off (DRL) compared with the lights on
## which pieces of a lamp mesh are LIGHT SOURCES (sizes are shares of the car length; a piece = one connected part of the mesh)
const LAMP_LED_MAX := 0.035     # a piece up to this size (its longest side) is one LED / bulb
const LAMP_STRIP_MIN := 0.02    # a thin piece (see _mask_lamp_mesh) at least this long is a DRL strip
const LAMP_STRIP_MAX := 0.12
const LAMP_END_Z := 0.30        # a piece further than this share of the length from the middle belongs to the front / rear lamp
const LAMP_SIDE_X := 0.06       # ... and further than this from the centre line (not the plate lamp)
const HEAD_EMIT := 6.0   # >1: the lamp is brighter than white, so the screen glow (bloom) picks it up when it is on
const TAIL_EMIT := 5.0
const LAMP_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never;
uniform int mode = 0;            // 0 = whole mesh is a head lamp, 1 = tail lamp, 2 = front end head / rear end tail (one mesh for both)
uniform float z0 = 0.0;
uniform float dirz = 1.0;
uniform float zext = 1.0;
uniform vec3 head_col = vec3(1.0, 0.95, 0.8);
uniform vec3 tail_col = vec3(1.0, 0.05, 0.02);
uniform float head_i = 0.0;
uniform float tail_i = 0.0;
uniform float drl_i = 0.0;
uniform vec3 drl_col = vec3(0.86, 0.94, 1.0);
uniform int masked = 0;          // 1 = the mesh has a vertex-colour mask of the LIGHT SOURCES (r = head LED / bulb, g = DRL strip, b = tail LED): only they glow
varying float fz;
void vertex() { fz = (VERTEX.z - z0) * dirz / zext; }
void fragment() {
	vec3 c = vec3(0.0);
	if (masked == 1) { c = max(head_col * head_i * COLOR.r, drl_col * drl_i * COLOR.g) + tail_col * tail_i * COLOR.b; }
	else if (mode == 0) { c = head_col * head_i; }
	else if (mode == 1) { c = tail_col * tail_i; }
	else { c = head_col * head_i * step(0.55, fz) + tail_col * tail_i * step(fz, -0.55); }
	ALBEDO = c;
}
"""
## The light-emitting parts of the glb carry their role in their NAME: Lamp_Head_* (head lamp), Lamp_Drl_* (daytime running strip / ring), Lamp_Tail_* (tail lamp),
## Lamp_Both_* (ONE mesh that holds the front AND the rear lamps: split by position). The part itself glows with its OWN texture, so the lines / LEDs / reflector
## pattern inside the lamp light up and the dark housing stays dark (tex_floor: 1 = the whole part glows evenly, 0 = only the bright lines).
const LAMP_PART_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never;
uniform int mode = 0;            // 0 = head, 1 = tail, 2 = front end head / rear end tail (one mesh), 3 = daytime running light
uniform float z0 = 0.0;
uniform float dirz = 1.0;
uniform float zext = 1.0;
uniform vec3 head_col = vec3(1.0, 0.95, 0.8);
uniform vec3 tail_col = vec3(1.0, 0.05, 0.02);
uniform vec3 drl_col = vec3(0.86, 0.94, 1.0);
uniform float head_i = 0.0;
uniform float tail_i = 0.0;
uniform float drl_i = 0.0;
uniform float day_i = 0.0;       // by day the head lamp parts glow a little (cars without their own DRL parts)
uniform int masked = 1;          // (the overlay switch in _update_lamps: 1 = this part also lights by day)
uniform bool use_tex = false;
uniform sampler2D lamp_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 base_col : source_color = vec4(1.0);
uniform float tex_floor = 0.5;
varying float fz;
void vertex() { fz = (VERTEX.z - z0) * dirz / zext; }
void fragment() {
	float pat = 1.0;
	if (use_tex) {
		vec3 t = texture(lamp_tex, UV).rgb * base_col.rgb;
		float l = dot(t, vec3(0.299, 0.587, 0.114));
		pat = mix(smoothstep(0.12, 0.75, l), 1.0, tex_floor);
	}
	vec3 c = vec3(0.0);
	if (mode == 0) { c = head_col * max(head_i, day_i); }
	else if (mode == 1) { c = tail_col * tail_i; }
	else if (mode == 3) { c = drl_col * max(drl_i, head_i); }
	else { c = head_col * max(head_i, day_i) * step(0.55, fz) + tail_col * tail_i * step(fz, -0.55); }
	ALBEDO = c * pat;
}
"""
## BMW M5 ONLY (car_id "m5"): the tail lamp parts Lamp_Tail_Bar_L / _R (+ Lamp_Tail_Brake3) are a PLAIN RED light: always on, steady, no start-up animation,
## no blue / yellow stage, no travelling glow. Braking = the same red at full strength.
## LIT (not unshaded): this is the surface material of the lamp mesh itself (same gloss as the glb's own lamp: roughness 0.12, metallic 0), the red comes from
## the lens colour plus EMISSION (> 1 so the bloom picks it up).
const M5_TAIL_SHADER := """
shader_type spatial;
uniform vec3 tail_col = vec3(1.0, 0.05, 0.02);
uniform vec3 lens_red = vec3(0.62, 0.012, 0.008);   // the lens ITSELF is red (visible in sun too, not only a glow)
uniform vec3 off_col = vec3(0.30, 0.02, 0.015);     // only used when the lamp is switched off (burnt / wrecked car): dark red lens
uniform float tail_i = 0.0;          // 0 = off, TAIL_EMIT * level (CarLights._tail_level: 0.70 steady, 1.0 braking)
uniform float brake = 0.0;           // 1 = braking: full strength
uniform int masked = 1;              // (read by CarLights._update_lamps)
void fragment() {
	METALLIC = 0.0;
	ROUGHNESS = 0.12;
	if (tail_i < 0.001) {
		ALBEDO = off_col;   // (no return in fragment(): it is not allowed, the whole shader failed to compile on the phone)
	} else {
		ALBEDO = lens_red * mix(0.75, 1.0, brake);
		EMISSION = tail_col * tail_i * mix(0.90, 1.0, brake);
	}
}
"""
const DAY_HEAD_FRAC := 0.30   # by day (DRL) a head lamp without its own DRL parts glows at this share of its night glow
const FLARE_NEAR := 4.0       # the glare sprite of a lamp that has real glowing parts only shows from this distance (a distant lamp is a point of light) ...
const FLARE_FAR := 18.0       # ... and is full from here
const BEAM_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform vec3 col = vec3(1.0, 0.93, 0.75);
uniform float strength = 0.22;
uniform float night_k = 1.0;   // set by CarLights._update_glow: ~0.12 by day (the shaft is almost invisible), 1.0 at night
void fragment() {
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.6);
	float along = clamp(UV.y, 0.0, 1.0);   // 1 at the lamp, 0 at the far end
	float a = edge * along * along * along * strength * night_k;   // along^3: the shaft fades out smoothly with the distance
	ALBEDO = col * a;
}
"""


# ───────────── steering wheel: turns with the steering, the hands stay on it ─────────────

const SW_RATIO := 2.6    # steering wheel angle = front wheel angle x this
const SW_MAX := 2.3      # rad
var _sw: Node3D
var _sw_rest := Transform3D.IDENTITY
var _sw_pivot := Vector3.ZERO     # car space
var _sw_axis := Vector3(0, 0, -1) # car space, points at the driver
var _sw_pivot_l := Vector3.ZERO   # in the wheel node's parent space
var _sw_axis_l := Vector3(0, 0, -1)
var _sw_ang := 0.0


var _pk_still := 0.0           # seconds a pushed parked car has lain still (then it freezes again)
var _pk_shape: BoxShape3D
var _pk_center := Vector3.ZERO


# ───────────── gunner (the seat beside the driver, armored truck): he only works the roof gun ─────────────
var gunner_local := false      # the player of THIS device is the gunner
var _gunner_peer := 0          # another player is the gunner (0 = nobody)
var _gunner_av: CharacterPlayer
var _gunner_age := 0.0
var _gunner_send := 0.0
var _gunner_reset := true


# ───────────── door ─────────────

# ───────────── passengers (SECTION 1): any free seat of the car, besides the driver's ─────────────
## The seat layout / occupancy live in vehicles/CarSeats.gd. Here: who may get in, the boarding / sitting / leaving ANIMATION of the local passenger.
## The passenger plays the SAME clips as the driver (Entering_Car / Exiting_Car). The clips were made for the left (driver's) side, so for a seat on
## the right the clip is MIRRORED once (_ensure_clip_m, key "enter_car_m" / "exit_car_m"). No door is animated yet (section 2): he just walks in.
## Other players still see a passenger hidden (section 3 = network).
var seats                      # CarSeats: layout + who sits where
var pass_local := -1           # the seat index the player of THIS device sits in (-1 = none)
var _pass_busy := false        # the fade of getting in / out is running
var _pass_reset := true        # the passenger camera snaps to its pose on the first frame
var _pass_phase := 0           # 0 = not in the car, 1 = boarding (clip), 2 = seated, 3 = leaving (clip)
var _pass_run := false         # a boarding / leaving clip is being played: _pass_seq_tick drives the body
var _pass_clip := ""
var _pass_side := 1            # +1 = driver's side seat (normal clip), -1 = the other side (mirrored clip)
var _pass_dz := 0.0            # metres: seat row offset (rear seats), SIZE_MULT included
var _pseat_local := Transform3D.IDENTITY
var _pcin := 0                 # passenger camera: 1 = boarding, 2 = leaving, 3 = swinging back behind the player
var _pcin_t := 0.0
var _pcin_dur := 4.0
var _pcin_from: Dictionary = {}
var _pcin_last: Dictionary = {}
var _pcin_lock := false


var _pass_door := false
var _pass_ikv: Array = [1.0, 1.0, 0.0, 0.0, 0.0]   # lap, leg, corr_y, hand L, hand R (sent to the other players)


# ───────────── passengers (SECTION 4): other players' passengers seen on this device ─────────────
var _pass_send := 0.0
var _rpass := {}   # peer id -> {"seat": int, "age": float, "av": CharacterPlayer}


# ───────────── the driver is NOT a physical body (same idea as the helicopter) ─────────────
# While seated, the real player node only carries the drawn body + the camera: its collision shape, its ragdoll bones and every other physics body
# are switched out of the physics and ignored by the chassis and by the wheel / ground rays. Before, those bodies rode inside the cabin, lagged one
# physics tick behind the car and hit the chassis / the wheel rays at speed: the car jerked forward and back although nothing was lagging.
var _pilot_rids: Array[RID] = []
var _pilot_bodies: Array[PhysicsBody3D] = []
var _pilot_on := false


# the exit clip was made for another car: find (by sampling the clip) WHEN and WITH WHICH HAND it reaches for the door, so the hand is put on
# the real handle to open it and again to pull it shut (before: the hand grabbed the air and the door closed by itself)
var _xo_t := 0.8
var _xc_t := 4.3
var _xo_hand := "L"
var _xc_hand := "L"
var _xh_pos := {"L": [], "R": []}   # animated hand positions of the exit clip every XH_STEP s (before any IK): where the hand WOULD be
var _xh_len := 0.0
const XH_STEP := 0.05
const XC_REACH_MAX := 1.3   # the body never slides more than this towards the door


var _xc_lean := Vector3.ZERO     # the lean towards the handle while pushing the door shut (exit), frozen once it has latched
var _last_corr := Vector3.ZERO   # the body correction applied in the previous tick (the skeleton already contains it)


var _c_hold := Vector3.ZERO
var _door_skip := false   # the driver's door is broken off: getting in / out without touching it (set at the start of every sequence)
var _exit_t0 := 0.0       # (door gone) second of the exit clip where the sequence starts: the door is already open, the hand already let go
var _exit_t1 := 1e9       # (door gone) second of the exit clip where it ends: before the hand reaches back to pull the door shut
var _door_was := 0.0
var _door_snd := false


var _last_ik: Array = [0.0, 0.0, 0.0, 0.0, 0.0]   # what was applied last (sent to the other players, who apply the same on their copy)


const SOOT_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_disabled;
uniform mat4 xf;                    // mesh space -> car space: the soot patches stay on the car whatever the mesh scale is
uniform float coverage = 0.50;      // higher = fewer / smaller soot patches
uniform float full = 0.0;           // 1 = completely burnt black (the inside of the car, the engine)
varying vec3 opos;
float h3(vec3 p) { p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3)); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float vn(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
// distance to the nearest crack line (cell borders)
float crack(vec3 p) {
	vec3 i = floor(p - 0.5); float a = 8.0; float b = 8.0;
	for (int k = 0; k < 8; k++) {
		vec3 c = i + vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
		float d = length(c + vec3(h3(c), h3(c + 17.0), h3(c + 43.0)) - p);
		if (d < a) { b = a; a = d; } else if (d < b) { b = d; }
	}
	return b - a;
}
void vertex() { opos = (xf * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float n = vn(opos * 2.2) * 0.5 + vn(opos * 7.0) * 0.3 + vn(opos * 21.0) * 0.2;
	float soot = smoothstep(coverage - 0.07, coverage + 0.07, n);          // big sooty patches with a rough edge
	float grain = vn(opos * 60.0);
	float a = soot * (0.80 + 0.18 * grain);                              // inside a patch the paint still shows a little
	a = max(a, smoothstep(coverage - 0.2, coverage - 0.07, n) * 0.28);    // a thin grey haze round the patches
	a = mix(a, 1.0, full);
	vec3 col = vec3(0.035, 0.03, 0.026);
	float scorched = smoothstep(coverage + 0.02, coverage + 0.12, n);      // the hottest places: bare burnt metal
	col = mix(col, mix(vec3(0.16, 0.07, 0.025), vec3(0.20, 0.19, 0.18), vn(opos * 11.0)), scorched * smoothstep(0.35, 0.7, vn(opos * 16.0)));
	vec3 wp = opos * 6.0 + vec3(vn(opos * 19.0), vn(opos * 23.0), vn(opos * 29.0)) * 0.55;   // jagged
	float e = crack(wp);
	float zone = soot * (1.0 - full);
	float line = (1.0 - smoothstep(0.015, 0.07, e)) * zone;
	float peel = (smoothstep(0.06, 0.09, e) - smoothstep(0.10, 0.15, e)) * zone;   // lifted paint edge
	col = mix(col, vec3(0.30, 0.27, 0.24), peel * 0.7);
	col = mix(col, vec3(0.0), line);
	float hole = smoothstep(0.73, 0.77, vn(opos * 4.5) * 0.7 + vn(opos * 18.0) * 0.3) * zone;   // torn-through patches
	col = mix(col, vec3(0.0), hole);
	a = max(a, max(line, hole));
	float glow = line * smoothstep(0.62, 0.8, vn(opos * 3.0 + 7.0));
	EMISSION = vec3(1.0, 0.25, 0.02) * glow * (0.5 + 0.5 * vn(opos * 9.0 + vec3(TIME * 1.5)));
	ALBEDO = mix(col, vec3(0.0), full);
	ROUGHNESS = mix(1.0, 0.55, scorched * (1.0 - hole));
	METALLIC = 0.4 * scorched * (1.0 - full);
	ALPHA = a;
}
"""
static var _soot_shader: Shader
static var _soot_full: ShaderMaterial


# ───────────── شكل السيارة (تعديلات الكراج) ─────────────
# سيارتي (اللي أقودها أنا أو أطلبها) تاخذ تعديلاتي المحفوظة كلها: لوحة، زجاج، ألوان (هيكل/جنوط/كاليبر/أضواء)، نيون، ارتفاع، ملصقات.
# سيارة يقودها لاعب ثاني تاخذ تعديلاته هو: الحزمة السريعة ترسل رقم توقيع (_look_sig) فقط، والتفاصيل تنرسل مرة وحدة بشكل موثوق (LanNet.request_car_look)
# لمن ما عنده هذا التوقيع (لاعب جديد أو اللاعب غيّر شكل سيارته)، وتنحفظ في _look_cache فما تنرسل مرة ثانية.
var _look_sig := -1                  # توقيع الشكل المعروض على السيارة الآن
var _look_cur: Dictionary = {}       # الشكل المعروض الآن (يُعاد بثه من هذا الجهاز لو السيارة وقفت)
var _net_sig := -1                   # آخر توقيع أعلنه الجهاز اللي يتحكم بالسيارة
var _look_req_ms := -100000
static var _look_cache: Dictionary = {}   # توقيع -> شكل نظيف (مشترك بين كل السيارات)
const LOOK_MAX_DECALS := 64


var _decals_refresh_pending := false


# ───────────── multiplayer (world/LanNet.gd calls net_pack / net_apply) ─────────────
# The player who uses the car is the authority: he sends its pose, steering, wheel speed, door, lights, brake lamp, the phase of the
# boarding / leaving sequence and the pose of his body. Everybody else sees the same car (kinematic copy, nobody can take it while it is
# in use) and sees the driver play the same enter / exit clip, then sit in the car. The snow on the car is computed on every device.
var _remote := false
var _rem_tgt := Transform3D.IDENTITY
var _rem_spd := 0.0
var _rem_age := 0.0
var _rem_av: CharacterPlayer
var _net_final := 0
var _ever_driven := false
var _authority := false           # this device is the one that placed / drove the car last: only it re-broadcasts the parked car (heartbeat)
var _rem_buf := NetInterp.new()   # timestamped poses of the remote car (drawn 0.1 s in the past, between two packets)
var _rem_idle := false            # the last packet said "parked": glide to the final pose, then release
var _rem_idle_t := 0.0
var _rem_pack := Transform3D.IDENTITY   # car pose when the driver's body pose below was sampled
var _rem_vis := Transform3D.IDENTITY
var _rem_tp := Vector3.ZERO
var _net_crash_n := 0
var _net_crash_s := 0.0
var _rem_crash_n := -1
var _rem_horn := false
var _rem_ik: Array = []
var _rmod: CarPoseModifier


var _rem_state := 0              # the state (S) the remote controller reported in his last packet
var _own_ms := -100000           # when this device last placed / parked the car (stale "parked" heartbeats of the previous owner are ignored for a moment)


## Fire sparks where the body touches a wall / car (the real contact point; the nose in the travel direction when it is unknown).
const SPARK_MIN_STRENGTH := 0.3   # sparks only for a strong hit (~6 m/s of speed lost in one step)


## extra loudness (dB) of the door sounds of this car: only the Challenger is louder
func _door_db() -> float:
	return CHALLENGER_DOOR_DB if car_id == "challenger" else 0.0
