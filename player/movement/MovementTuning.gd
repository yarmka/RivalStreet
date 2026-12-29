extends RefCounted
## كل مفاتيح التشغيل وأرقام الضبط لأنظمة الحركة الجديدة في مكان واحد.
## One place for the on/off switches and the tuning numbers of the new movement modules (player/movement/*).
##
## Rule: a module NEVER hides a number inside its own file when it is something you may want to tune later.
## Each section adds its own block below (the sections are empty until that section is built).
## The old system (player/MovementSystem.gd: slide, cover, injured, crouch) keeps its own tuning block and is not touched.

## Master switch: false = Player.gd behaves exactly like before the movement modules existed.
const MASTER_ENABLED: bool = true

## Per-module switches (module name -> enabled). A module that is not built yet is simply never registered.
## You can also flip them at run time: player._mv_hub.set_enabled("foot_ik", false)
const ENABLED: Dictionary = {
	"foot_ik": true,             # section 1
	"motor": true,               # section 7: muscle strength / fatigue (HumanMotorController.gd)
	"locomotion_physics": true,  # section 2
	"transitions": true,         # section 3
	"balance": true,             # section 4
	"turn_dynamics": true,       # section 5
	"inertia": true,             # section 6
	"landing": true,             # section 7
	"idle_turn": true,           # section 8
}

## Prints one line per module at start-up and when a module is switched (look at the Godot output panel).
const DEBUG_LOG: bool = false

# ------------------------------------------------------------------ section 1: foot IK (FootIK.gd + FootIKModifier.gd)
## Distances marked "x leg" are fractions of the real leg length (hip to ankle), so they follow the skin scale automatically.
const IK_RAY_MASK: int = 1                # physics layers that count as ground (same as the footsteps)
const IK_RAY_UP: float = 0.50             # x leg: the ray starts this far above the ground under the body ...
const IK_RAY_DOWN: float = 0.60           # x leg: ... and ends this far below it
const IK_MAX_OFFSET: float = 0.35         # x leg: the most a foot is moved up or down (a stair tread is about 0.2 leg)
const IK_MIN_NORMAL_Y: float = 0.55       # ground steeper than this (a wall) is ignored
const IK_PLANT_LO: float = 0.05           # x leg: an animated foot lower than this above its rest height counts as planted ...
const IK_PLANT_HI: float = 0.22           # ... and higher than this as swinging (no correction); in between: blended
const IK_OFFSET_SMOOTH: float = 20.0      # 1/s: spring that moves a foot to a new height (eases in and out; higher = sharper)
const IK_STEP_JUMP: float = 0.04           # m in one frame: the body popped up / down a tread; the feet stay and then glide
const IK_PELVIS_ENABLED: bool = true      # the hips go down when a foot has to reach lower ground
const IK_PELVIS_SMOOTH: float = 10.0      # 1/s
const IK_FOOT_ALIGN: float = 1.0          # 0..1 how much the foot tilts to the ground slope
const IK_MAX_TILT_DEG: float = 40.0
## Heel / toe contact (the whole sole rests on the ground, not only the point under the ankle). Metres.
const IK_HEEL_BACK: float = 0.06           # heel behind the ankle
const IK_TOE_TIP: float = 0.05             # sole ends this far in front of the toe bone
const IK_EDGE_DROP: float = 0.14           # heel and toe differ by more than this = a ledge / stair edge: keep the sole flat on the higher end
const IK_LOCK_MAX_YAW_DEG: float = 35.0    # a planted foot keeps its direction up to this while the body turns
const IK_PUPPET_MAX_DIST: float = 18.0     # remote players: foot IK only this close to the camera
const IK_TILT_SMOOTH: float = 12.0        # 1/s
const IK_WEIGHT_IN: float = 6.0           # 1/s: fade in after landing / when the state allows IK
const IK_WEIGHT_OUT: float = 12.0         # 1/s: fade out (jump, roll, ragdoll, vehicle ...)
## Foot planting: a planted foot is held at one world spot (no sliding) up to IK_LOCK_MAX_SLIP, then dragged along.
const IK_LOCK_ENABLED: bool = true
const IK_LOCK_STRENGTH: float = 0.85      # 0..1 how firmly the foot is held
const IK_LOCK_MAX_SLIP: float = 0.12      # x leg: the most the held spot may differ from the animated foot
const IK_LOCK_ON: float = 0.80            # plant amount (0..1) at which the foot gets locked ...
const IK_LOCK_OFF: float = 0.45           # ... and below which it is released (hysteresis, so it never flickers)
# ------------------------------------------------------------------ section 2: locomotion physics (LocomotionPhysics.gd)
## Slope: rise / run of the ground along the travel direction. Below SLOPE_DEADZONE nothing happens (stairs, bumps, noisy normals).
const SLOPE_DEADZONE: float = 0.06
const SLOPE_FULL: float = 0.70            # rise/run where the slope effect is at its maximum (0.70 is about 35 degrees)
const SLOPE_SMOOTH: float = 8.0           # 1/s: how fast the slope value follows the ground (higher = quicker, noisier)
const UPHILL_SLOW: float = 0.05           # speed lost at the full uphill slope (0.10 = 10 % slower; was 0.35 and stalled the climb). The legs follow, because
                                          # Player._anim_gait already reads the REAL speed, so the feet do not slide.
const DOWNHILL_BOOST: float = 0.10        # speed gained at the full downhill slope (kept small: no running away downhill)
const SLOPE_MIN_SPEED: float = 0.3        # m/s: slower than this the slope value fades to 0 (standing still never leans)

## Torso lean from the REAL acceleration of the body (replaces the old gait-based lean while this module is enabled;
## the old code stays in Player._update_pose_layers as the fallback when the module is off). Values are radians.
const ACCEL_SMOOTH: float = 18.0          # 1/s: smoothing of the measured acceleration (the physics tick is noisy)
const LEAN_PUSH_REF: float = 30.0         # m/s^2 of forward acceleration that gives the full push-off lean ...
const LEAN_PUSH_MAX: float = 0.09         # ... of this size (leans forward)
const LEAN_BRAKE_REF: float = 24.0        # m/s^2 of braking that gives the full back lean ...
const LEAN_BRAKE_MAX: float = 0.16        # ... of this size (leans back)
const LEAN_SPEED: float = 0.06            # constant forward lean at full sprint speed (not in strafe / crouch)
const LEAN_SLOPE_GAIN: float = 0.6        # lean per radian of slope: uphill leans forward ...
const LEAN_SLOPE_DOWN_GAIN: float = 0.25  # ... downhill leans back, a little less
const LEAN_SLOPE_MAX: float = 0.16
const ROLL_SIDE_REF: float = 20.0         # m/s^2 of sideways acceleration (a curving path) that gives the full side lean ...
const ROLL_SIDE_MAX: float = 0.12         # ... of this size (leans into the curve)
const LEAN_FORWARD_LIMIT: float = 0.20    # final clamp, so no combination of effects can fold the body
const LEAN_BACK_LIMIT: float = 0.20
# ------------------------------------------------------------------ section 3: transitions (MoveTransitions.gd)
## Sharp reversal at speed: the body plants (slows right down), swings round, then accelerates out.
const PLANT_ENABLED: bool = true
const PLANT_MIN_SPEED: float = 2.2
const PLANT_ANGLE: float = 2.1            # radians between the travel direction and the stick (2.1 = 120 degrees)
const PLANT_TIME: float = 0.30
const PLANT_MIN_FACTOR: float = 0.35      # lowest share of the speed kept during the plant
const PLANT_COOLDOWN: float = 0.6
## Crossfade times (seconds) of the animation state machine. 0 or less = keep the value Player._xfade_for gave.
const XFADE_FAST_SPEED: float = 2.5       # above this speed the crossfade INTO locomotion is shortened ...
const XFADE_FAST_SCALE: float = 0.65      # ... to this share (a sprint start does not float)
# ------------------------------------------------------------------ section 4: body reaction + balance (BodyReaction.gd, BalanceSystem.gd)
## BODY REACTION: a spring layer on the skeleton. A hit gives the struck bones an angular kick (torque = lever x push direction); each bone is a
## spring + damper that pulls it back to the animation pose (the idea of an active ragdoll: the body follows the animation but is moved by
## forces). Right after a hit the springs are loose, then they stiffen again. No physics bodies: cheap, no collisions to explode, and the same
## hit gives the same motion on every device, so it can be synced with one small message.
const REACT_DAMAGE_REF: float = 60.0      # damage that gives strength 1.0
const REACT_MIN_STRENGTH: float = 0.30
const REACT_MAX_STRENGTH: float = 1.20
const REACT_IMPULSE: float = 2.6          # rad/s given to the main bone at strength 1 (a visible but not cartoon swing)
const REACT_LOOSE: float = 0.30           # share of the spring stiffness right after a hit (0.3 = floppy)
const REACT_RECOVER: float = 0.60         # seconds until the springs are fully stiff again
const REACT_DAMPING_RATIO: float = 0.40   # < 1 = the bone wobbles back, 1 = no wobble
const REACT_ANGLE_SCALE: float = 1.0      # multiplies the maximum angle of every bone
const REACT_SYNC: bool = true             # the local player tells the other players about his reactions
const REACT_SEND_INTERVAL_MS: int = 60
const REACT_PUPPET_MAX_DIST: float = 45.0 # a remote body farther than this from the camera plays no reaction
## BALANCE: a meter that grows with hits (and stumbles) and falls by itself. Above BAL_STUMBLE_AT the body staggers (slower, arms flail);
## at BAL_FALL_AT it falls down through the existing knock-down (Player._begin_knock).
const BAL_HIT: float = 0.12               # imbalance of one full-strength hit
const BAL_LEG_MULT: float = 2.0
const BAL_ABDOMEN_MULT: float = 1.2
const BAL_HEAD_MULT: float = 0.8
const BAL_ARM_MULT: float = 0.5
const BAL_SPEED_MULT: float = 0.5         # extra imbalance at sprint speed (0 at rest)
const BAL_DECAY: float = 0.80             # per second
const BAL_STUMBLE_AT: float = 0.35
const BAL_FALL_AT: float = 1.0
const BAL_BULLET_FALL: bool = false       # true = enough bullets in a row also knock the player down
const BAL_STUMBLE_SLOW: float = 0.65      # speed share at full stumble
const BAL_KNOCK_SECS: float = 2.5
const BAL_AFTER_FALL: float = 0.40        # imbalance left after a fall (so it does not repeat at once)
const BAL_RESUME_LEVEL: float = 0.10      # imbalance kept the moment the body stands again after ANY knock-down (below BAL_STUMBLE_AT: no instant stagger)
const BAL_GRACE_SECS: float = 1.5         # after standing up: the body cannot fall again for this long (it can still stagger)
const BAL_GRACE_DECAY_MULT: float = 1.5   # the meter drains faster during that time
const BAL_NO_FALL_CAP: float = 0.90       # the meter stays under this during the grace time and for bullets (when BAL_BULLET_FALL is false), so it never sits at a fall-ready value
const BAL_HEAVY_AT: float = 0.70          # second stage (near-fall): a second, stronger kick and a second lurch
const BAL_LURCH_SPEED: float = 2.2        # m/s shove along the push direction at full severity (Player.add_blast_push decays it: about 0.55 m of stagger step)
const BAL_LURCH_MIN: float = 0.50         # share of BAL_LURCH_SPEED at the lowest severity (just over BAL_STUMBLE_AT)
const BAL_LURCH_COOLDOWN: float = 0.35    # seconds between two lurches (rapid fire must not stack shoves)
const BAL_DIR_BEHIND: float = 1.15       # at speed: force along the way the body moves (pushed from behind: it pitches forward) x this
const BAL_DIR_SIDE: float = 1.30          # at speed: force across the way it moves (feet planted, body goes sideways: the worst case) x this
const BAL_DIR_FRONT: float = 0.85         # at speed: force against the way it moves (the body braces) x this. All three fade to 1.0 at a standstill.
const BAL_LURCH_SPEED_GAIN: float = 0.30  # the stagger step is this much bigger at sprint speed (still capped by the sprint speed)
# ------------------------------------------------------------------ section 5: turn dynamics (TurnDynamics.gd + TurnTwistModifier.gd)
## The chest leads the turn: lead angle = TURN_GAIN x heading error (body -> stick), capped by TURN_MAX_DEG. Walk / run / sprint = gait 1 / 2 / 3.
const TURN_GAIN_WALK: float = 0.65        # share of the heading error the chest leads by ...
const TURN_GAIN_RUN: float = 0.50
const TURN_GAIN_SPRINT: float = 0.36
const TURN_MAX_DEG_WALK: float = 48.0     # ... but never more than this (degrees)
const TURN_MAX_DEG_RUN: float = 36.0
const TURN_MAX_DEG_SPRINT: float = 24.0
const TURN_HARD_LIMIT_DEG: float = 55.0   # absolute clamp of the chest angle (spring overshoot included)
const TURN_DEADZONE_DEG: float = 4.0      # heading error below this gives no lead
const TURN_FREQ_WALK: float = 9.0         # spring speed (rad/s): lower = lazier, heavier chest
const TURN_FREQ_RUN: float = 7.5
const TURN_FREQ_SPRINT: float = 6.0
const TURN_DAMPING: float = 0.62          # < 1 = the chest overshoots a little and settles (1 = no overshoot)
const TURN_PELVIS_SHARE: float = 0.22     # the pelvis follows this share of the (lagged) chest angle; legs keep the animation
const TURN_HEAD_SPEED: float = 18.0       # 1/s: the head reaches the new direction before the chest
const TURN_HEAD_SHARE: float = 0.45       # share of the head-over-chest lead that is applied
const TURN_HEAD_MAX_DEG: float = 30.0
const TURN_PUPPET_LEAD_SECS: float = 0.22  # remote body: heading error guessed from its turn rate x this
const TURN_PELVIS_LAG: float = 7.0        # 1/s: pelvis catches up with the chest at this rate
const TURN_SHOULDER_LAG: float = 14.0     # 1/s
const TURN_SHOULDER_TRAIL: float = 0.5    # how much the shoulders trail behind the chest while it swings
const TURN_ARMED_SCALE: float = 0.45      # carrying a weapon: smaller lead so the weapon stays steadier
const TURN_FADE_IN: float = 8.0           # 1/s weight
const TURN_FADE_OUT: float = 10.0
const TURN_RATE_AT_SPRINT: float = 0.90   # root yaw step x this at full sprint speed (Player already slows by gait; keep it mild)
## Recovery after a sharp turn at speed: the chest swings back past neutral once and the torso leans back a little.
const TURN_RECOVER_MIN_DEG: float = 80.0
const TURN_RECOVER_DONE_DEG: float = 20.0
const TURN_RECOVER_MIN_SPEED: float = 2.2
const TURN_RECOVER_MIN_GAIT: float = 1.7
const TURN_RECOVER_KICK: float = 2.2      # rad/s given to the chest, opposite to the turn
const TURN_RECOVER_LEAN: float = 0.06     # rad of extra back lean ...
const TURN_RECOVER_TIME: float = 0.45     # ... over this many seconds
# ------------------------------------------------------------------ section 6: inertia and weight (InertiaSystem.gd)
## Limits on how fast the ground velocity of the body may change, in m/s^2. "walk / run / sprint" = the real speed of the body (Player.walk_speed,
## run_speed, sprint_speed); in between the values are blended. Forward = push-off, brake = slowing down, lat = swerving sideways.
const INERTIA_ACC_FROM_REST: float = 9.0  # the first push-off from (almost) standing still
const INERTIA_MIN_SPEED: float = 0.35     # m/s: slower than this counts as standing
const INERTIA_ACC_WALK: float = 7.0
const INERTIA_ACC_RUN: float = 6.5
const INERTIA_ACC_SPRINT: float = 4.5     # building up the last metres per second takes the longest
const INERTIA_BRAKE_WALK: float = 12.0    # keep BRAKE above the stop curve of MoveTransitions (about 9 run / 12 sprint) or it is overruled
const INERTIA_BRAKE_RUN: float = 14.0
const INERTIA_BRAKE_SPRINT: float = 16.0
const INERTIA_LAT_WALK: float = 24.0      # generous on purpose: the legs follow the body direction, a tight limit would slide the feet
const INERTIA_LAT_RUN: float = 20.0
const INERTIA_LAT_SPRINT: float = 18.0
const INERTIA_CROUCH_ACC: float = 1.1     # state multipliers (1 = unchanged)
const INERTIA_CROUCH_BRAKE: float = 1.3
const INERTIA_AIM_ACC: float = 0.85       # aiming: steadier, slower to build up, stops quicker
const INERTIA_AIM_BRAKE: float = 1.2
const INERTIA_INJURED_ACC: float = 0.75
const INERTIA_INJURED_BRAKE: float = 0.85
## Burden of the weapon in hands (0..1) and how much of each limit it takes away at burden 1. The top speed is NOT changed (fair play).
## Weapon ids as in ui/WeaponDB.gd. Equipment other than the weapon later sets InertiaSystem.extra_load.
const INERTIA_BURDEN: Dictionary = {"fist": 0.0, "pistol": 0.05, "uzi": 0.15, "m4": 0.30, "akm": 0.35, "shotgun": 0.35, "sniper": 0.55, "rpg": 0.70}
const INERTIA_BURDEN_DEFAULT: float = 0.30
const INERTIA_BURDEN_ACC: float = 0.28
const INERTIA_BURDEN_BRAKE: float = 0.15
const INERTIA_BURDEN_LAT: float = 0.12
# ------------------------------------------------------------------ section 7: landing (LandingDynamics.gd)
## Speed lost on a heavy touchdown. The vertical impact speed decides (a normal jump lands at about 5.4 m/s and loses nothing).
const LAND_LOSS_MIN_SPEED: float = 6.0    # m/s of vertical impact speed where the speed loss starts
const LAND_LOSS_FULL_SPEED: float = 13.0  # m/s where it is at its maximum (same as Player.LANDING_HARD_SPEED)
const LAND_LOSS_MAX: float = 0.60         # share of the horizontal speed lost at full strength (0.6 = 60 % slower)
const LAND_RECOVER_MIN: float = 0.25      # seconds until the speed is back (light landing) ...
const LAND_RECOVER_MAX: float = 0.70      # ... and after a full-strength landing
## Trip on landing (LandingDynamics._try_trip -> BalanceSystem.perturb). Chance = CHANCE_MAX x speed share x landing hardness. The hardness comes from the
## REAL vertical impact speed and the REAL fall height (the stronger of the two), not from the animation. A roll cancels it (Player owns the body then).
const LAND_TRIP_ENABLED: bool = true
const LAND_TRIP_SPEED_MIN: float = 0.70   # share of the sprint speed where the chance starts (a jog does not trip)
const LAND_TRIP_SPEED_FULL: float = 1.00  # share of the sprint speed where the speed part is at its maximum
const LAND_TRIP_IMPACT_MIN: float = 4.5   # m/s of vertical impact speed where the hardness starts (a normal jump lands at about 5.4)
const LAND_TRIP_HEIGHT_MIN: float = 1.5   # m of fall height where the hardness starts ...
const LAND_TRIP_HEIGHT_FULL: float = 7.0  # ... and is full (same as Player.LANDING_HARD_FALL)
const LAND_TRIP_MIN_HARDNESS: float = 0.10 # a landing softer than this (0..1) never trips (a normal sprint-jump is safe)
const LAND_TRIP_MIN_DROP: float = 0.5     # m: a smaller drop never trips (slope bumps, stair edges, a floor that flickers)
const LAND_TRIP_CHANCE_MAX: float = 0.70  # chance at full sprint speed on a full-strength landing
const LAND_TRIP_SEV_MIN: float = 0.50     # BalanceSystem.perturb severity of the lightest trip (a stagger) ...
const LAND_TRIP_SEV_MAX: float = 1.10     # ... and of the hardest (above 1.0 = a fall)
# ------------------------------------------------------------------ section 8: turning on the spot (IdleTurn.gd, IdleTurnData.gd)
## Standing still, stick pushed in another direction: the heading error picks a short / medium / full turn clip (two passes near 180 deg).
const IDLE_TURN_ENABLED: bool = true
const IDLE_TURN_MIN_DEG: float = 26.0         # a smaller heading error plays no clip (the chest twist of section 5 handles it)
const IDLE_TURN_CHAIN_MIN_DEG: float = 22.0   # after a pass: another pass while the body is still this far off the stick
const IDLE_TURN_FULL_TOLERANCE: float = 1.12  # an error up to this x the whole clip's angle is covered by ONE pass (the clip is stretched a little)
const IDLE_TURN_CONFIRM: float = 0.06         # s the stick must stay pushed before a turn starts (the first frames of a touch can be off)
const IDLE_TURN_MAX_SPEED: float = 0.6        # m/s: faster than this is not standing still
const IDLE_TURN_MAX_GAIT: float = 0.35
const IDLE_TURN_SCALE_MIN: float = 0.70       # the clip's yaw is scaled to the real angle, but never below / above these (feet would twist)
const IDLE_TURN_SCALE_MAX: float = 1.35
const IDLE_TURN_SPEED_SMALL: float = 3.6     # playback speed of a small turn (snappy) ...
const IDLE_TURN_SPEED_BIG: float = 3.0       # ... and of a big one (the clip's own pace)
const IDLE_TURN_ABORT_BELOW: float = 0.35     # stick let go before this share of the pass: ease out instead of finishing
const IDLE_TURN_ABORT_DECAY: float = 14.0     # 1/s: how fast the turn slows down when eased out
const IDLE_TURN_FLICK_MAX: float = 0.18        # s: a stick push shorter than this = turn on the spot; held longer = walk at once
const IDLE_TURN_COOLDOWN: float = 0.12        # s before a new turn may start
const IDLE_TURN_XFADE_IN: float = 0.07        # animation crossfade into a turn clip (s)
const IDLE_TURN_XFADE_OUT: float = 0.10       # ... and out of it (into idle / walk)
const IDLE_TURN_WHEN_ARMED: bool = false      # true = the UNARMED clips are also used with a weapon (normally the armed clips below take over)
## With a weapon in hands (Armed_Left_Turn.fbx + its mirror). Strength follows the size of the turn: a small error plays a short cut of the clip, faster and
## with a smaller yaw scale (a small, tight turn); a big error plays the whole clip at its own calm pace.
const IDLE_TURN_ARMED_MIN_DEG: float = 22.0
const IDLE_TURN_ARMED_SCALE_MIN: float = 0.75
const IDLE_TURN_ARMED_SCALE_MAX: float = 1.30
const IDLE_TURN_ARMED_SPEED_SMALL: float = 3.6
const IDLE_TURN_ARMED_SPEED_BIG: float = 3.0


# ------------------------------------------------------------------ section 7: motor control (HumanMotorController.gd)
const MOTOR_INJURY_LOSS: float = 0.5        # strength lost at 0 health
const MOTOR_FATIGUE_LOSS: float = 0.35      # strength lost when exhausted
const MOTOR_LIMP_INJURY: float = 0.25       # extra injury while a leg wound makes him limp
const MOTOR_MIN_STRENGTH: float = 0.2
const MOTOR_EFFORT_SPEED: float = 1.15      # x run speed: faster than this tires him
const MOTOR_TIRE_SECS: float = 35.0         # sprinting from rested to exhausted
const MOTOR_REST_SECS: float = 20.0         # standing still from exhausted to rested
const MOTOR_MOVING_REST: float = 0.4        # recovery rate while walking / jogging
const MOTOR_FATIGUE_PER_FALL: float = 0.12
const MOTOR_WEAK_SENSITIVITY: float = 1.4   # balance: pushes count this much more with no strength
const MOTOR_WEAK_RECOVERY: float = 0.55     # balance: the meter settles this fast with no strength
const MOTOR_WEAK_DOWN_TIME: float = 1.6     # x time on the ground
const MOTOR_WEAK_GETUP: float = 0.65        # x get-up clip speed
const MOTOR_SOFT_FALL_SPEED: float = 4.0  # m/s: slower falls (from standing) start with looser muscles
const MOTOR_SOFT_FALL_TONE: float = 0.5    # x muscle tone at zero speed
const MOTOR_PASSIVE_SPEED: float = 11.0     # m/s launch: the muscles cannot resist at all
const MOTOR_PASSIVE_STRENGTH: float = 0.3


# ------------------------------------------------------------------ section 8: body protection (RagdollBrace.gd)
const BRACE_ENABLED: bool = true
const BRACE_STIFFNESS: float = 90.0        # muscle pull, rad/s^2 per rad
const BRACE_DAMPING: float = 15.0           # 1/s
const BRACE_MAX_ALPHA: float = 160.0        # rad/s^2
const BRACE_PREDICT_TICKS: int = 3          # predict every 3rd physics tick (15 Hz at 45 Hz)
const BRACE_LOOK_SECS: float = 0.6          # how far ahead the impact is searched
const BRACE_MIN_SPEED: float = 0.8          # m/s: slower head / chest = nothing to protect against
const BRACE_GUARD_SECS: float = 0.14        # less time than this: cover the head instead of reaching
const BRACE_WALL_GUARD_SECS: float = 0.3      # a wall closer in time than this: cover the head
const BRACE_RELEASE_SECS: float = 0.35      # after the chest has stopped the muscles let go
const BRACE_FEET_FALL_SPEED: float = 2.0    # m/s falling before the feet are prepared
const BRACE_FEET_UPRIGHT: float = 0.6       # torso up-vector y above this = still upright
const BRACE_FEET_LEAD: float = 0.06         # s: feet a little ahead of the centre of mass along the travel

# ---------------------------------------------------------------------------
# 9) Ragdoll tumbling on ground, slopes and stairs (RagdollRoll)
# ---------------------------------------------------------------------------
const ROLL_CONTROL_ENABLED: bool = true
const ROLL_SPIN_SOFT: float = 9.0          # rad/s: a bone faster than this is eased back
const ROLL_SPIN_PULL: float = 0.5          # share of the excess removed per physics tick
const ROLL_FALL_SPEED: float = 1.0          # m/s downward: from then on a bounce is limited
const ROLL_BOUNCE_MAX: float = 0.25        # m/s upward of the whole body
const ROLL_REST_SPEED: float = 0.9         # m/s of the centre of mass
const ROLL_REST_DELAY: float = 0.25        # s below that speed before the damping rises
const ROLL_REST_LIN_DAMP: float = 0.8
const ROLL_REST_ANG_DAMP: float = 4.0

# ---------------------------------------------------------------------------
# 10) Physical get-up (PhysicalGetUp)
# ---------------------------------------------------------------------------
const GETUP_PHYSICAL: bool = true
const GETUP_PHYS_BLEND: float = 0.6        # s: from the lying pose into the clip
const GETUP_PHYS_KP: float = 12.0          # 1/s: how hard a bone is pulled to its target
const GETUP_PHYS_ACCEL: float = 45.0       # m/s^2: strength limit (less = gives way more to hits and obstacles)
const GETUP_PHYS_ALPHA: float = 130.0      # rad/s^2
const GETUP_PHYS_FAIL: float = 0.5         # m: further than this from the target = he lost it
const GETUP_PHYS_FAIL_SECS: float = 0.3
const GETUP_PHYS_TRIES: int = 2            # then the plain animated get-up is used so he is never stuck

# ---------------------------------------------------------------------------
# 11. Section 6: corrective steps (StumbleStepModifier) and hit force from speed. Lengths are x leg length.
# ---------------------------------------------------------------------------
const STEP_ENABLED: bool = true
const STEP_TIME_MIN: float = 0.70        # seconds of stumbling at the lowest severity
const STEP_TIME_EXTRA: float = 0.60      # added at full severity
const STEP_BLEND_OUT: float = 0.25       # seconds to return to the animation
const STEP_SECS: float = 0.17            # one step
const STEP_HEIGHT: float = 0.13
const STEP_TRIGGER: float = 0.22         # a foot this far from its animated place steps
const STEP_FIRST: float = 0.40           # length of the first step at full severity
const STEP_LEAD: float = 0.14            # seconds of body velocity the step aims ahead
const STEP_CROUCH: float = 0.08
const STEP_MIN_GAP: float = 0.22         # smallest side distance between the two feet (no crossing)
const STEP_MAX_REACH: float = 0.62       # a foot is never further than this from under the hips
const STEP_SECS_FAST: float = 0.11       # one step at STEP_FAST_SPEED
const STEP_FAST_SPEED: float = 5.0       # m/s
const STEP_RAY_UP: float = 0.5           # m: ground search above / below the body's floor (stairs, slopes)
const STEP_ARM_BLEND: float = 0.6        # how far the arms go toward the balancing pose
const STEP_ARM_RATE: float = 9.0         # rad/s of the arm swing
const STEP_MAX_DY: float = 0.9           # m: the body left this height (jump / fall): stop stepping
const BUCKLE_TIME: float = 0.38
const BUCKLE_DEPTH: float = 0.16
const REACT_SPEED_FORCE: bool = true     # a hit on a running body reacts harder (BalanceSystem.motion_factor)

# ---------------------------------------------------------------------------
# 12. Section 8: leaning on walls / pillars / doors (EnvContact, ContactModifier, PhysicalGetUp). Metres and seconds.
# ---------------------------------------------------------------------------
const CONTACT_SCAN_S: float = 0.1          # rays: at most 6 per scan, owner only
const CONTACT_RESEND_S: float = 1.0        # repeat of the current state (late joiners)
const CONTACT_MAX_SPEED: float = 2.2       # m/s: faster than this, no hand on the wall
const CONTACT_STUMBLE_SPEED: float = 5.0   # a stumbling body still catches itself
const CONTACT_HAND_DROP: float = 0.08      # hand height below the shoulder
const CONTACT_FRONT_DIST: float = 0.5      # wall ahead this close: hands up even without pushing
const CONTACT_HAND_PAD: float = 0.045      # wrist distance from the surface
const CONTACT_SHOULDER_PAD: float = 0.09
const CONTACT_LEAN_GAP: float = 0.34       # shoulder-to-wall distance for a shoulder lean
const CONTACT_LEAN_DELAY: float = 1.5      # s standing still before leaning
const CONTACT_LEAN_MAX: float = 0.3        # rad
const CONTACT_BLEND_RATE: float = 4.0      # 1/s hand in / out
const CONTACT_MOVE_RATE: float = 14.0      # 1/s hand to a new spot
const CONTACT_LEAN_RATE: float = 1.8       # 1/s shoulder in / out
const GETUP_WALL_SUPPORT: bool = true
const GETUP_WALL_REACH: float = 0.7        # m from the shoulder
