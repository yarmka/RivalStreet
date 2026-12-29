extends Node3D
## الثوابت والمتغيرات والإشارات المشتركة

signal arrived
## Section 5 -> 6: the drone touched something while piloted (point, surface normal, closing speed m/s). Section 6 uses it for the explosion.
signal impact(point: Vector3, normal: Vector3, speed: float)

enum State { FLY_IN, HOVER, PILOT }

const MODEL := "res://vehicles/drone/fpv_drone.glb"
const MODEL_SCALE := 2.0        # the real model is ~0.5 m wide: scaled up so it can be seen from the ground
const MODEL_YAW_DEG := 0.0      # turn the model here if its nose does not point to -Z

const CRUISE_SPEED := 24.0      # m/s
const HOVER_FOLLOW_SPEED := 14.0
const ACCEL := 16.0
const HOVER_HEIGHT := 12.0      # above the player's feet
const LEVEL_DIST := 7.0         # closer than this (horizontally) to the point above the player: descend
const MIN_GROUND_CLEARANCE := 3.5
const MAX_FLIGHT_TIME := 45.0   # safety: if it is still not there, it is placed above the player

# ── section 4: the pilot camera (one front camera only, mounted on the nose and tilted up like a real FPV cam) ──
const CAM_FOV := 100.0
const CAM_OFFSET := Vector3(0.0, 0.05, -0.55)   # metres from the drone centre (model scale already applied): nose of the model
const CAM_UP_TILT_DEG := 0.0                   # real FPV cameras are tilted up so that the view is level when flying forward fast
const BATTERY_SECONDS := 360.0                  # flight time of a full battery (the HUD shows it; sections 5-7 may use it)

# ── section 5: FPV flight, LOOK-AND-FLY mode (the drone flies where the camera looks) ──
# Right stick / phone tilt (pitch) = look up / down. Left stick up / down = fly forward / backward ALONG THE VIEW DIRECTION (look up and push: it
# climbs, look down and push: it dives), left stick left / right = turn. Right stick / phone roll (left / right) = sidestep. Everything centred = it
# stops and hovers in place by itself.
const FLY_SPEED := 69.4          # m/s forward at full stick (250 km/h)
const BACK_SPEED := 14.0         # m/s backward
const STRAFE_SPEED := 16.0       # m/s sideways
const FLY_ACCEL_K := 3.2         # 1/s: how fast the speed follows the stick (higher = snappier)
const FLY_ACCEL_MAX := 45.0      # m/s^2 (was 24: with the higher top speed it would take 3 s+ to get there)
const LOOK_MAX := 1.2            # rad (~69 deg): highest / lowest look angle
const LOOK_RATE := 1.6           # rad/s: look speed with the on-screen right stick (no gyro); with the gyro the phone angle is the look angle
const MAX_THRUST_G := 2.4        # thrust / weight at full power
const MAX_TILT := 0.92           # rad (~53 deg): lean at full stick  ->  ~85 km/h
const TILT_RESPONSE := 7.0       # 1/s: how fast the lean follows the stick / the phone
const RATE_YAW := 2.2            # rad/s at full stick
const RATE_EXPO := 0.35          # 0 = linear stick, 1 = very soft around the centre
const CLIMB_RATE := 7.0          # m/s at full throttle up
const DESCENT_RATE := 9.0        # m/s at full throttle down
const ALT_P := 4.0               # 1/s: how hard the height / vertical speed is held
const BRAKE := 1.6               # 1/s: extra horizontal braking while the pitch / roll sticks are centred
const ANG_RESPONSE := 12.0       # 1/s: tumbling only (out of control, section 7)
const THRUST_RESPONSE := 9.0     # 1/s: motor spool up / down
const LIN_DRAG := 0.18           # 1/s
const QUAD_DRAG := 0.018         # 1/m: air resistance grows with speed squared
const DISC_DRAG := 0.30          # extra drag along the thrust axis (used while out of control)
const MAX_SPEED := 70.0          # m/s hard cap (252 km/h)
const GRAVITY := 9.8             # m/s^2 (was missing: "Identifier GRAVITY not declared" in _pilot_step)

# ── body physics + stunts: the camera is bolted to the body, so it banks, leans, bounces and flips together with the drone ──
const BANK_MAX := 0.62           # rad (~35 deg): the body banks into strafes / turns (the picture rolls with it)
const LEAN_MAX := 0.12           # rad: nose dips with forward speed, lifts with backward speed (small: the crosshair stays where it flies)
const WOB_K := 60.0              # spring that wobbles the body after a push / a bump (1/s^2)
const WOB_C := 7.0               # its damping (1/s)
const WOB_MAX := 0.38            # rad
const FLIP_TIME := 0.62          # s for one full flip / barrel roll
const FLIP_COOLDOWN := 0.35      # s before the next one
const FLIP_IMPULSE := 7.0        # m/s kick in the flip direction
const FLIP_POP := 2.5            # m/s small upward pop
const FLIP_BATTERY := 0.8        # percent of battery per flip

# ── strike mode: the pilot designates the point under the crosshair, the drone flies there by itself and explodes ──
const AIM_RANGE := 1500.0        # m: how far the designator laser reaches
const AIM_PERIOD := 0.08         # s between two laser range checks (12 a second)
const STRIKE_SPEED := 69.4       # m/s final speed of the attack run (250 km/h)
const STRIKE_SPOOL := 40.0       # m/s^2: how fast the attack run builds up its speed
const STRIKE_ACCEL_K := 4.5      # 1/s: how fast the velocity follows the target velocity
const STRIKE_ACCEL_MAX := 70.0   # m/s^2
const STRIKE_TURN := 5.5         # 1/s: how fast the nose turns to the target
const STRIKE_PITCH_MAX := 1.5    # rad: steepest dive / climb of the attack run
const STRIKE_FUSE := 1.7         # m: closer than this to the target point = detonate (a contact before that detonates as well)

# ── sound (recorded loops, res://audio/sfx/drone/): idle + fast layer (cross-faded by speed) and a deep "far" layer for distance ──
const SND_IDLE := "res://audio/sfx/drone/drone_idle.ogg"
const SND_FAST := "res://audio/sfx/drone/drone_fast.ogg"
const SND_FAR := "res://audio/sfx/drone/drone_far.ogg"
const SND_NEAR_END := 150.0      # m: the close layers are gone from here ...
const SND_FAR_START := 30.0      # m: ... and the deep distant layer fades in from here
const BODY_RADIUS := 0.45        # collision sphere (m)
const BOUNCE := 0.25             # bounciness of a soft touch (section 6 explodes on a hard hit instead)
const IMPACT_MIN_SPEED := 1.5    # slower contacts are not reported by the impact signal (= the drone explodes from this closing speed up)
const LOST_MAX_FALL := 5.0       # section 7: seconds an out-of-control drone may fall before it explodes anyway (e.g. over a hole)
const HIT_MASK := 3              # section 6: 1 = world / cars / helicopter, 2 = hit-zones of people (same mask as the RPG rocket)

# propellers (visual): blades while slow, a translucent blur disc when fast. Positions are in the drone's local space (model scale applied);
# set PROP_VISUALS to false if the model already has its own propellers.
const PROP_VISUALS := true
const PROP_R := 0.2
const PROP_POS := [Vector3(-0.40, 0.17, -0.44), Vector3(0.40, 0.17, -0.44), Vector3(-0.40, 0.17, 0.44), Vector3(0.40, 0.17, 0.44)]
const PROP_BLADE_RPM_LIMIT := 70.0   # rad/s: faster than this only the blur disc is drawn

var state: int = State.FLY_IN
var vel := Vector3.ZERO
var player: Node3D

var _cruise_y := 40.0
var _hover_pt := Vector3.ZERO
var _avoid := Vector3.ZERO
var _tick := 0
var _t := 0.0
var _tilt: Node3D
var _exclude: Array[RID] = []
var cam: Camera3D                    # the drone's front camera (DroneView.gd makes it current)
var battery := 100.0                 # percent
var ctl_pitch := 0.0                 # stick inputs, -1..1 (pitch +1 = look up, roll +1 = sidestep right, yaw +1 = turn right, throttle +1 = fly forward)
var ctl_roll := 0.0
var ctl_yaw := 0.0
var ctl_throttle := 0.0
var _agl := 0.0
var _agl_t := 0.0
var ang_vel := Vector3.ZERO          # body rotation rate (rad/s, drone's local axes: x pitch, y yaw, z roll)
var thrust_g := 1.0                  # current thrust / weight (after motor lag)
var _idle_t := 0.0
var _leveling := false
var _sphere: SphereShape3D
var _sq: PhysicsShapeQueryParameters3D   # reused every tick (no new object per physics frame)
var _props: Array = []               # [{"hub": Node3D, "blades": Node3D, "disc": MeshInstance3D, "dir": float}]
var _prop_w := 260.0                 # propeller speed, rad/s
var _prop_ang := 0.0
var _yaw := 0.0                      # angle mode: heading, lean forward and lean right (rad)
var _pitch_a := 0.0
var _roll_a := 0.0
var look_rate_mode := true           # DroneView: true = the right stick turns the look angle at a speed (it stays when released), false = gyro: the phone angle is the look angle
var _flip_t := -1.0                  # >= 0 while a flip runs (seconds since it started)
var _flip_axis := Vector3.ZERO       # body axis (sign = direction) of the running flip
var _flip_cd := 0.0
var _bank := 0.0                     # smoothed bank (+ = right side down) and lean (+ = nose up)
var _lean := 0.0
var _wob := Vector3.ZERO             # spring-damper wobble of the body (x = pitch, z = roll), kicked by acceleration and bumps
var _wob_v := Vector3.ZERO
var _lost := false                   # section 7: the pilot died: no control, motors off, tumbling, explodes on any contact
var _lost_t := 0.0
var _lost_spin := Vector3.ZERO
var _lost_sent := false
var _dead := false                   # section 6: exploded, waiting to be freed (no second impact / no more physics)

# strike / designator (read by DroneHud + DroneView)
var strike_active := false           # the attack run is on: the sticks are ignored
var strike_pos := Vector3.ZERO       # world position of the designated point (follows a moving target)
var strike_normal := Vector3.UP
var strike_dist := 0.0
var strike_eta := 0.0
var strike_t := 0.0                  # seconds since the lock
var strike_target_name := ""         # "PERSON" / "VEHICLE" / "STRUCTURE" ... for the HUD
var aim_hit := false                 # the laser under the crosshair hits something
var aim_point := Vector3.ZERO
var aim_normal := Vector3.UP
var aim_dist := 0.0
var aim_class := ""                  # what the laser sees: PERSON / VEHICLE / AIRCRAFT / STRUCTURE
var _aim_t := 0.0
var _aim_collider: Object = null

# ── thermal auto-track: a heat source (car / NPC / player / helicopter) near the centre of the picture captures the designator ──
const TRACK_RANGE := 600.0        # m: heat sources further than this are ignored
const TRACK_ACQ_FRAC := 0.18      # capture radius around the picture centre (fraction of the screen height)
const TRACK_KEEP_MARGIN := 0.03   # a tracked target may go this close to the screen edge before it counts as gone
const TRACK_SCAN_PERIOD := 0.08   # s between two scans (line of sight, screen test)
const TRACK_OUT_GRACE := 0.25     # s a target may stay outside the picture before the track is dropped
const TRACK_HIDDEN_GRACE := 1.2   # s a target may stay behind a wall / building before the track is dropped
const TRACK_JUMP_M := 4.0         # more than this (+ 120 m/s) in one physics frame = teleported / respawned / pooled away = vanished
const TRACK_GROUPS := ["npc", "remote_player", "traffic_cars", "cars", "helicopters", "heli_puppets"]   # the pilot's own body (\"player\") is not a target
const NPC_NAMES := {1: "REMY", 2: "CH31", 3: "CH07", 4: "CH41"}
var track_active := false          # a heat source is locked by the designator (the marker sits on it, the strike button blinks)
var track_pos := Vector3.ZERO      # world position of its centre (updated every physics frame: it follows the target)
var track_name := ""               # exact name: player name / NPC - REMY / SEDAN / BMW M4 COMPETITION ...
var track_class := ""              # PLAYER / NPC / VEHICLE / AIRCRAFT
var track_age := 0.0               # s since the capture (drives the closing animation of the marker)
var _track_node: Node3D = null
var _track_off := Vector3.ZERO     # centre of the target in its own space
var _track_scan := 0.0
var _track_out_t := 0.0
var _track_hid_t := 0.0
var _track_last := Vector3.ZERO
var _strike_collider: Node3D = null
var _strike_local := Vector3.ZERO
var _strike_sent := false

# sound
var _snd_idle: AudioStreamPlayer3D
var _snd_fast: AudioStreamPlayer3D
var _snd_far: AudioStreamPlayer3D
var _snd_pitch := 1.0
var _snd_s := 0.0                    # 0 = idle, 1 = full speed (smoothed)


## FPV picture feel (the body itself stays level = electronic stabilisation; only the picture moves): the camera banks a little into turns / strafes,
## the lens widens with speed, and the motors give it a fine vibration that grows with thrust and speed.
var _fx_roll := 0.0
var _fx_noise: FastNoiseLite
