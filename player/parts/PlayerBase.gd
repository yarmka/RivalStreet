extends CharacterBody3D
const FpsTeams = preload("res://world/net/FpsTeams.gd")
## الثوابت والمتغيرات والإشارات المشتركة

const BloodStains = preload("res://world/BloodStains.gd")
const GameSfx = preload("res://audio/GameSfx.gd")
const PP = preload("res://ui/PlayerProfile.gd")
const HitBox = preload("res://weapons/HitBox.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const FootstepController = preload("res://player/FootstepController.gd")
const SpawnPoints = preload("res://world/SpawnPoints.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const Wallet = preload("res://ui/Wallet.gd")

## The map-entry cinematic (begin_map_intro / play_map_intro) is over and the player has control.
signal intro_finished

const INTRO_HEIGHT: float = 240.0     # camera height above the city at the start (m)
const INTRO_BACK: float = 150.0       # how far behind the city centre the camera floats (m)
const INTRO_FOV: float = 62.0
const INTRO_HOLD: float = 2.2         # seconds of the aerial view before the camera flies down
const INTRO_FPS_HEIGHT: float = 80.0   # FPS map: start height of the entry camera (m)
const INTRO_FPS_BACK: float = 70.0
const INTRO_FLY: float = 3.2          # seconds of the fly-down to the player's own camera
const StepUpModifier = preload("res://player/StepUpModifier.gd")
const SwimController = preload("res://player/SwimController.gd")
const MovementSystem = preload("res://player/MovementSystem.gd")
const MovementHub = preload("res://player/movement/MovementHub.gd")

## Weapon-free third/first-person controller.
## Animations are Mixamo FBX clips (res://assets/animations) built into one library by
## AnimationCatalog. Character and clips share the Mixamo skeleton, so no retarget is used.

@export_category("Movement")
@export var walk_speed: float = 1.3
@export var run_speed: float = 2.9
@export var sprint_speed: float = 4.9
@export var crouch_speed: float = 1.0
@export var acceleration: float = 5.5
@export var deceleration: float = 8.0
@export_range(0.0, 1.0) var air_control: float = 0.35
@export var jump_velocity: float = 5.4
@export var gravity: float = 18.0
@export var floor_snap: float = 0.25
@export var character_turn_speed: float = 2.8
## How fast the travel direction swings toward the input direction on the ground (1/s, exponential).
@export_range(1.0, 30.0) var direction_turn_rate: float = 3.4
## How much speed is shed in a sharp turn (0 = none, 1 = stop). Gives the body a planted pivot instead of an instant swerve.
@export_range(0.0, 0.8) var pivot_slowdown: float = 0.5
## Hard cap on how fast the body can swing around (degrees per second). Lower = slower, heavier turns.
@export_range(60.0, 720.0) var body_turn_max_deg_per_sec: float = 210.0
## Turn speed multiplier at full sprint (1 = same as walking). Fast movers turn more slowly, like a real body.
@export_range(0.3, 1.0) var body_turn_fast_factor: float = 0.8
## Extra torso lean into a turning path (0 = off).
@export_range(0.0, 2.0) var turn_lean_strength: float = 1.0
## Mixamo turn clips fight the code-driven body rotation; keep off for the most natural look.
@export var use_turn_clips: bool = false
## Strafe / walk-back clips are for lock-on style control; with a free camera the character faces its movement.
@export var use_strafe_clips: bool = false

@export_category("Camera")
## Third-person framing copied from the reference screenshot (1600x720): the character fills the frame down to the
## thighs and stands left of centre. Calibrated by projecting the skeleton onto the screen (head top at y=155/720,
## hips ~y=610, character ~37% from the left) with FOV 75.
@export var third_person_distance: float = 0.64
## Settings slider: multiplies the third-person camera distance of every view (0.8 = closer, 1.6 = farther).
@export_range(0.6, 2.0) var camera_distance_scale: float = 1.0
## Camera shifted to the right of the character (over-the-shoulder), metres.
@export var third_person_shoulder_offset: float = 0.265
@export var third_person_height: float = 1.58
## Slight downward tilt of the camera at start / after respawn (radians). The reference shot looks ~5 degrees down.
@export var third_person_start_pitch: float = -0.09
## Camera modes: the camera button (or the V key) cycles through them in this order. Mode 0 uses the third_person_*
## values above; "pitch" is the vertical angle the camera takes when the mode is entered (radians, negative = looks down).
const CAMERA_MODES: Array[Dictionary] = [
	{"name": "قريب", "base": true, "fp": false},
	{"name": "خلفي بعيد", "base": false, "fp": false, "distance": 3.4, "height": 1.6, "shoulder": 0.35, "pitch": -0.14},
	{"name": "مرتفع", "base": false, "fp": false, "distance": 4.2, "height": 2.7, "shoulder": 0.0, "pitch": -0.62},
	{"name": "علوي من فوق", "base": false, "fp": false, "distance": 8.0, "height": 2.0, "shoulder": 0.0, "pitch": -1.15},
	{"name": "منخفض سينمائي", "base": false, "fp": false, "distance": 2.6, "height": 0.8, "shoulder": 0.55, "pitch": 0.10},
	{"name": "منظور أول", "base": false, "fp": true, "pitch": 0.0},
]
@export var first_person_height: float = 1.58
@export var crouch_camera_height: float = 1.02
@export var camera_smoothing: float = 9.0
@export var mouse_sensitivity: float = 0.0022
@export var touch_sensitivity: float = 0.0035
@export var start_in_first_person: bool = false
@export var walk_fov: float = 75.0
@export var run_fov: float = 78.0
@export var sprint_fov: float = 82.0
@export var fov_smoothing: float = 7.0
@export var camera_bob_enabled: bool = true
@export var camera_shake_enabled: bool = true
## Set by the settings screen: flips the vertical look direction (mouse and touch).
@export var invert_look_y: bool = false
@export var camera_lean_enabled: bool = true
## Soft follow: the camera pivot trails the player a little and catches up (lag grows with speed, ~0.1 m walking, ~0.3 m sprinting).
@export var camera_follow_enabled: bool = true
@export_range(4.0, 40.0) var camera_follow_rate: float = 6.0
@export_range(0.0, 1.0) var camera_follow_max_lag: float = 0.9
## Extra camera delay when the player starts moving: the follow rate begins at this value and rises to camera_follow_rate over camera_follow_start_ramp seconds.
@export_range(1.0, 20.0) var camera_follow_start_rate: float = 2.5
@export_range(0.1, 2.0) var camera_follow_start_ramp: float = 0.6
@export_range(2.0, 30.0) var camera_follow_vertical_rate: float = 6.0
@export_range(0.0, 0.6) var camera_follow_vertical_max: float = 0.25
## Step-synchronised head bob. 0 = off, 1 = default, 2 = double. The bob is zero while standing.
@export_range(0.0, 2.0) var camera_bob_strength: float = 1.0
## Banking of the camera when the travel direction swings (0 = off).
@export_range(0.0, 2.0) var camera_turn_roll_strength: float = 1.0

@export_category("Procedural body")
@export var lean_enabled: bool = true
@export_range(0.0, 2.0) var lean_strength: float = 1.0
@export var head_look_enabled: bool = true
@export_range(0.0, 1.0) var head_look_strength: float = 1.0
@export var landing_bend_enabled: bool = true
@export_range(0.0, 2.0) var landing_bend_strength: float = 1.0
## Head size relative to the original Y Bot head (1.0 = unchanged). Applied on the Head bone
## after the animation each frame, so Mixamo clips cannot overwrite it.
@export_range(0.3, 1.2, 0.01) var head_scale_ratio: float = 1.0
## First person: the body stays visible but the Head bone is shrunk to this so it never blocks the camera.
const FIRST_PERSON_HEAD_SCALE: float = 0.001
const FIRST_PERSON_CAMERA_FORWARD: float = 0.27
## First person: body surfaces closer than FP_FADE_MIN to the camera are invisible (dithered up to FP_FADE_MAX),
## so looking down never shows the inside of the chest, neck hole or collar.
const FP_FADE_MIN: float = 0.26
const FP_FADE_MAX: float = 0.40
const DEATH_CAMERA_DISTANCE: float = 2.6

@export_category("Health")
@export var max_health: float = 100.0
@export var health_regen: bool = true
@export var fall_damage_enabled: bool = true
## Where the player returns after dying. Leave at zero to use the start position.
@export var respawn_position: Vector3 = Vector3.ZERO

@export_category("Landing roll")
## Falling from a medium height (between the two heights below, metres) plays the Mixamo "Falling To Roll" clip
## instead of the plain landing: the character tumbles forward on its own and gets up, with no fall damage.
@export var roll_enabled: bool = true
@export var roll_min_fall_height: float = 5.0
@export var roll_max_fall_height: float = 6.0
## 1.0 = the body travels exactly as far as the clip rolls (about 2.8 m). Lower it for a shorter roll.
@export_range(0.4, 1.5) var roll_distance_scale: float = 1.0
## After this fraction of the roll the player may move again (the character is already back on its feet).
@export_range(0.5, 1.0) var roll_control_time_ratio: float = 0.95
## Playback speed of the clip AFTER touchdown (1.0 = the clip's own speed). Before touchdown the clip is sped up only as much
## as needed to line its landing frame up with the real one; once the feet are down it eases back to this slower speed.
@export_range(0.4, 1.2) var roll_recover_speed: float = 0.72
## Playback speed of the last part of the roll (getting back on the feet): slower still, so the stand-up is not rushed.
@export_range(0.4, 1.2) var roll_getup_speed: float = 0.55
## The roll starts BEFORE touchdown: every physics frame of a fall the ground below is measured (a ray at the spot the
## body will reach), the time to impact is solved from the real speed and gravity, and the clip starts so that its
## touchdown frame lands exactly on the real touchdown. Off = no roll (the plain landing is used).
@export var roll_anticipation_enabled: bool = true

@export_category("Character model")
@export var model_scale: Vector3 = Vector3.ONE
## السكن: ybot / swat (الحجم الإضافي لكل سكن ثابت في CharacterSkin.gd).
@export var skin_id: StringName = &"ybot"
@export var model_y_offset: float = 0.0
@export var model_yaw_degrees: float = 180.0

const COYOTE_TIME: float = 0.12
const JUMP_BUFFER_TIME: float = 0.12
const ANIMATION_XFADE: float = 0.16
const FALL_RESET_HEIGHT: float = -35.0
const RAGDOLL_AIR_LEAD: float = 0.12   # a damaging fall goes limp this many seconds BEFORE touchdown (he lands already in ragdoll)
const LANDING_MIN_HOLD: float = 0.12
const START_DELAY: float = 0.08   # seconds before the body starts to travel after the move input begins
const FALL_ANIM_MIN_DROP: float = 0.7   # the run / walk clip stops after this drop (m); the air pose is procedural
const LANDING_IGNORE_FALL: float = 5.0    # falls shorter than this (m) play no landing clip, only a tiny knee dip (the landing clip starts at a 3 m drop)
const LANDING_HARD_FALL: float = 7.0      # fall height (m) that counts as a full-strength landing
const LANDING_HARD_SPEED: float = 13.0    # impact speed (m/s) that counts as a full-strength landing
const SQUAT_MAX_ANGLE: float = 0.5        # thigh flexion (rad) at full-strength landing
const SQUAT_STIFFNESS: float = 140.0
const SQUAT_DAMPING: float = 17.0
## Seconds of flight inside each jump clip (after AnimationCatalog trimming): push-off -> touchdown.
const JUMP_CLIP_AIR_TIME: Dictionary = {"jump": 0.71, "run_jump": 0.60}
const WALK_CLIP_REFERENCE_SPEED: float = 1.5
const RUN_CLIP_REFERENCE_SPEED: float = 3.2
const SPRINT_CLIP_REFERENCE_SPEED: float = 5.5
const CROUCH_CLIP_REFERENCE_SPEED: float = 1.2
const TURN_TRIGGER_DOT: float = -0.72
const HEAD_YAW_FOLLOW: float = 0.30
const HEAD_YAW_MAX: float = 0.45
const HEAD_PITCH_FOLLOW: float = 0.45

# Clip names defined in AnimationCatalog.CLIPS.
const PLAYER_CLIP_ALIASES: Array[String] = [
	"idle", "walk", "walk_back", "sneak_walk", "slow_run", "fast_run",
	"strafe_left", "strafe_right", "crouch_idle", "fall_loop",
	"jump", "run_jump", "land", "turn_left", "run_turn_right", "turn_180", "roll",
	"swim", "swim_idle", "swim_hold", "climb_out"
]
## One-shot / looping clips that SwimController plays through _play_clip (plain states, no blend space).
const SWIM_CLIP_STATES: Array[String] = ["swim", "swim_idle", "swim_hold", "climb_out"]

@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D
@onready var visual_root: Node3D = $VisualRoot
@onready var collision_shape: CollisionShape3D = $Collision
@onready var _anim_tree: AnimationTree = $AnimationTree

var _touch_controls: TouchControls
var _pitch: float = 0.0
var _camera_yaw: float = 0.0
## Set by WeaponController when firing in third person: body yaw (without model offset) and remaining seconds.
var aim_override_yaw: float = 0.0
var aim_override_t: float = 0.0
var _state_hold: float = 0.0
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _last_jump_press: float = -10.0      # time of the previous jump press (two presses = climb, see MovementSystem.try_climb)
var _landing_timer: float = 0.0
var _jump_start_timer: float = 0.0
var _is_crouched: bool = false
var _first_person: bool = false
var _camera_mode: int = 0
var _cam_distance: float = 0.64
var _cam_height: float = 1.44
var _cam_shoulder: float = 0.265
var _cam_mode_label: Label
var _cam_mode_tween: Tween
var _target_spring_length: float = 0.64
var _was_on_floor: bool = false
var _anim_player: AnimationPlayer
## Swimming (player/SwimController.gd). `swimming` is true in every swim state (swim, ledge hold, climb-out).
var swimming: bool = false
## Metres the camera pivot is pulled down (a big wave washing over the swimmer). Set by SwimController, 0 otherwise.
var swim_cam_dip: float = 0.0
var _swim: SwimController
var _move_sys: MovementSystem   # player/MovementSystem.gd: crouch directions, injured gait, slide
var _mv_hub: MovementHub        # player/movement/MovementHub.gd: the new movement modules (foot IK, locomotion, transitions, balance)
var _anim_playback: AnimationNodeStateMachinePlayback
var _target_skeleton: Skeleton3D
var _animation_names: Dictionary = {}
var _ambiguous_clip_aliases: Dictionary = {}
var _clip_states: Dictionary = {}
var _locomotion_space: AnimationNodeBlendSpace1D
var _strafe_space: AnimationNodeBlendSpace2D
var _last_move_direction: Vector3 = Vector3.ZERO
var _turn_lock_timer: float = 0.0
var _jump_was_running: bool = false
var _pre_move_vertical_speed: float = 0.0
var _last_state: StringName = &""
var _in_strafe: bool = false
var _head_look: HeadLookModifier
var _step_up_fx: SkeletonModifier3D
var _prev_h_velocity: Vector3 = Vector3.ZERO
var _lean_forward: float = 0.0
var _lean_roll: float = 0.0
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
## GAIT: the single movement value. 0 = standing, 1 = walk, 2 = run, 3 = sprint (continuous in between).
## Body speed, BlendSpace position and clip playback speed are all derived from this one number.
var gait: float = 0.0
var _move_dir: Vector3 = Vector3.ZERO
var _has_idle_blend: bool = false
var _prev_gait: float = 0.0
var _lean_forward_vel: float = 0.0
var _air_peak_y: float = 0.0
var _was_airborne: bool = false
var _last_fall_height: float = 0.0
var _landing_intensity: float = 0.0
var _squat: float = 0.0
var _squat_vel: float = 0.0
var _gait_time_scales: Array[float] = [1.0, 1.0, 1.0] # playback scale at gait 1 / 2 / 3
var _strafe_blend: Vector2 = Vector2(0.0, -1.0)
var _strafe_ref_speed: float = 1.5
var _crouch_ref_speed: float = 1.2
var _standing_capsule_height: float = 1.8
var _standing_capsule_position: float = 0.9
var _standing_shape: CapsuleShape3D
var _camera_bob_time: float = 0.0
var _camera_shake_strength: float = 0.0
var _camera_was_on_floor: bool = false
var _camera_offset_x: float = 0.0
var _camera_offset_y: float = 0.0
var _camera_transition_active: bool = false
var _anim_gait: float = 0.0
var _cam_extra: float = 0.0
## 0..1 eased: how far the aim-mode cinematic camera push-in has progressed (weapon_aim).
var _aim_ease: float = 0.0
var _aim_zoom_t: float = 0.0
## Real body speed is scaled by the same turn/mismatch factor as the leg animation (slower while turning).
var _speed_turn_factor: float = 1.0
## Aiming with a weapon: top speed by direction (side-steps / backwards are slower than running forward), eased.
const AIM_SIDE_SPEED := 1.7
const AIM_BACK_SPEED := 1.1
var _aim_cap: float = 99.0
const AIM_FOV_ZOOM := 13.0
const AIM_ARM_SCALE := 0.74
const AIM_SHOULDER_ADD := 0.12
const AIM_LOOK_SCALE := 0.6
const AIM_UP_BACK_BEND := 0.85   # rad of backward spine bend per rad of upward aim while aiming
const AIM_UP_HEAD_LIFT := 0.5   # extra head/neck pitch per rad of upward aim while aiming
var _ground_lock_frames: int = 0   # physics frames after a (re)spawn that count as standing on the floor, whatever is_on_floor() still says
var _spawn_grace: float = 0.0   # seconds after (re)spawn: landing does nothing (no fall damage, no landing / roll clips)
var _drip_timer: float = 0.0
var _real_speed_smoothed: float = 0.0
var _blocked_timer: float = 0.0
var _blocked_latch: bool = false
var _has_move_input: bool = false
var _run_btn_prev: bool = false          # run / sprint button state of the last frame (edge detection: pressing it cancels the sneak)
var _run_forced_by_cancel: bool = false  # touch: the run button was pressed while sneaking -> run at once (no sprint delay) until released
var _camera_running: bool = false
var _camera_sprinting: bool = false
var _pivot_base_y: float = 1.45
var _cam_lag_h: Vector2 = Vector2.ZERO
var _cam_lag_y: float = 0.0
var _cam_follow_weight: float = 1.0
var _cam_move_time: float = 0.0   # seconds the player has been moving continuously (0 at standstill)
var _prev_player_pos: Vector3 = Vector3.ZERO
# Render-side smoothing: physics runs at a fixed rate, frames do not. The camera and the body are drawn at a position
# interpolated between the last two physics ticks, so nothing stutters when the two rates do not line up.
var _pi_prev: Vector3 = Vector3.ZERO
var _pi_curr: Vector3 = Vector3.ZERO
var _render_offset: Vector3 = Vector3.ZERO
var _step_slow: float = 0.0   # seconds of reduced walking speed left after a step-up
var _step_dy: float = 0.0     # visual height still to catch up after a step-up (negative = body drawn lower than the physics body)
var _step_chain_t: float = 0.0  # seconds left in which the next step-up counts as part of the same staircase
var _start_t: float = 0.0     # seconds of walking input since standing still: the body waits for the animation blend
var _visual_base_pos: Vector3 = Vector3.ZERO
var _step_phase: float = 0.0
var _bob_amp: float = 0.0
var _move_yaw_rate: float = 0.0
var _prev_move_angle: float = 0.0
var _cam_roll: float = 0.0
var _gait_natural: Array[float] = [1.3, 2.9, 4.9]
var _gait_cycle_factor: Array[float] = [1.0, 1.0, 1.0]
var health: HealthComponent
var _ragdoll: RagdollController
var _dead: bool = false
var _intro_active: bool = false
var _intro_playing: bool = false
var _intro_skip: bool = false
var _intro_skip_at: int = 0
var _intro_cam: Camera3D
var _intro_layer: CanvasLayer
var _intro_bar_top: ColorRect
var _intro_bar_bottom: ColorRect
var _death_position: Vector3 = Vector3.ZERO   # where the player died: the respawn goes to the farthest safe spawn point
var _has_death_position: bool = false
var _spawn_position: Vector3 = Vector3.ZERO
var _fp_materials: Array[StandardMaterial3D] = []
const FP_NOFADE_MIN := 0.001   # "no fade" distances: the camera is never this close to the body in third person
const FP_NOFADE_MAX := 0.002
var _fp_fade_min: float = FP_FADE_MIN
var _fp_fade_max: float = FP_FADE_MAX
var _fp_fade_applied: bool = false
## Set by WeaponController: true while the weapon is in aim mode (the body faces the aim point, strafe clips play).
var weapon_aim: bool = false
## Sniper scope (set by WeaponController): zoom factor (1 = none) and 0..1 blend; the camera moves to the eye and the fov narrows.
var scope_zoom: float = 1.0
var scope_ease: float = 0.0
## Set by WeaponController on every shot (0..1); the torso leans back a little and recovers (see _update_pose_layers).
var weapon_kick: float = 0.0
var _blast_vel := Vector3.ZERO   # horizontal shove from explosions / RPG back-blast (decays quickly)
var _camera_blur_rect: ColorRect
var _camera_blur_material: ShaderMaterial
## While true the player ignores every control (the pause menu sets it when the game keeps running because other players are in).
# قفل التحكم: كل نظام يقفل ويفك باسمه، والتحكم يرجع فقط لما ما يبقى أي قفل.
var _control_locks: Dictionary = {}
var controls_locked: bool:
	get:
		return not _control_locks.is_empty()


func set_lock(reason: StringName, on: bool) -> void:
	if on:
		_control_locks[reason] = true
	else:
		_control_locks.erase(reason)
var _rolling: bool = false
var _roll_time: float = 0.0
var _roll_dir: Vector3 = Vector3.FORWARD
var _roll_prev_dist: float = 0.0
var _roll_air_time: float = 0.0
var _roll_was_crouched: bool = false
var _roll_pre: bool = false          # true from the moment the roll clip starts until the feet really touch
var _roll_scale: float = 1.0         # playback speed that aligns the clip's touchdown with the predicted one
var _roll_target_yaw: float = 0.0
var _roll_visual_dy: float = 0.0     # metres the visible body is lowered while the clip still plays its own fall
var _roll_ground_y: float = 0.0


## True = a remote player on another device (LAN): no input, no camera, no physics; it only plays the animations sent by its owner.
var is_puppet: bool = false
var puppet_color: Color = Color.WHITE
var puppet_dead: bool = false
# ---- section 3: knocked down by a car (alive, limp body, no control) ----
var _knocked: bool = false
var _knock_t: float = 0.0
var _knock_wait: float = 0.0        # seconds spent knocked down (the get-up never waits for the body to be still forever)
var _bail_soft: bool = false        # thrown out of a moving car: a plain slide hurts little, a pole / wall / violent tumble hurts a lot (_tick_fall_impacts)
var _fall_knock: bool = false       # this knock comes from a fall: ground hits hurt, and he stays down while still tumbling
var _fk_prev_v: Vector3 = Vector3.ZERO
var _fk_prev_p: Vector3 = Vector3.ZERO
var _fk_cool: float = 0.0
var _fall_land_t: float = -1.0       # ragdoll started in the AIR: seconds left until the predicted touchdown (-1 = none pending)
var _fall_land_h: float = 0.0        # predicted fall height (m) of that touchdown
var _fall_land_v: float = 0.0        # predicted impact speed (m/s)
var _knock_fp: bool = false         # was in first person before the fall
var _car_hit_ms: int = 0
var _getup_active: bool = false          # the get-up clip is playing (local: _knocked stays true meanwhile)
var _getup_t: float = 0.0
var _getup_clip: StringName = &""
var _getup_len: float = 0.0
var _getup_prev: Vector2 = Vector2.ZERO
var _getup_blend: GetUpBlend
var _phys_getup: PhysicalGetUp
var _getup_tries: int = 0
var _ctrl_ramp: float = 1.0               # control comes back gradually after a get-up (0 -> 1)
var _pose_sync: RagdollPoseSync   # remote bodies only
var _puppet_getup_token: int = 0
var _puppet_getup_end_ms: int = -100000
var puppet_fall_state: int = 0   # LanNet.FALL_* of this remote body (0 standing, 1 ragdoll, 2/3 getting up)
var _puppet_hitbox: Node
var _puppet_weapons: Node


var _pp_have: bool = false
var _pp_gait_t: float = 0.0
var _pp_gait_c: float = 0.0
var _pp_strafe_t: Vector2 = Vector2(0.0, -1.0)
var _pp_strafe_c: Vector2 = Vector2(0.0, -1.0)


## ===== Car sequence (vehicles/Car.gd): the animation drives the body, the player is frozen and cannot be pushed or shot into the ground =====
var car_busy := false
var death_cam_anchor: Variant = null   # set by the helicopter when it explodes: the death camera stays fixed on this point
var _death_floor_y: float = -INF   # death camera: height of the real ground under the body (never lets the camera go below it)
var _death_focus: Vector3 = Vector3.ZERO   # death camera: last good focus point (held if the body ever falls through the world)
var _car_saved: Dictionary = {}


## zone -> [bleed seconds, health lost per second]
const BULLET_BLEED := {"head": [20.0, 1.0], "chest": [16.0, 0.8], "abdomen": [16.0, 0.8], "arm": [9.0, 0.45], "leg": [10.0, 0.5]}
## Limp: ONLY after MORE than LIMP_LEG_HITS bullets landed on the legs (nothing else causes it: not low health, not other zones).
const LIMP_LEG_HITS: int = 4
var leg_hits: int = 0
var limping: bool = false   # read by MovementSystem (gait + speed cap) and WeaponController (steady hands)
const BULLET_BLOOD_Y := {"head": 1.65, "chest": 1.32, "abdomen": 1.0, "arm": 1.25, "leg": 0.5}


const FALL_SCREAM_DROP: float = 6.0     # the scream starts after falling this far (m): only a drop that will really hurt
const FALL_SCREAM_SPEED: float = 11.0
var _fall_scream: AudioStreamPlayer = null
var _fall_scream_used: bool = false


var _invuln_stuck_t: float = 0.0


## Curbs and small ledges up to STEP_UP_HEIGHT are walked up without jumping; anything higher needs a jump.
const STEP_UP_HEIGHT: float = 0.45
## Steepest ground (degrees) the player can still walk up. Godot's default is 45; steeper ground counts as a wall.
const SLOPE_CLIMB_MAX_DEG: float = 65.0
const STAIR_MAX_RISE: float = 0.3      # a rise up to this is a stair tread (a kerb / crate is higher and keeps the old glide)
const STAIR_VISUAL_LAG: float = 0.1     # most the drawn body / camera may stay below the real body while climbing stairs
const STAIR_CHAIN_TIME: float = 0.5


## The player is drawn and collided 10% smaller than the original skin size (model, capsule, camera, gait / roll distances follow).
const PLAYER_SIZE_MULT: float = 0.9


## Chase camera while driving (called every frame by vehicles/Car.gd): swings behind the car's heading and pulls back.
var _drive_cam_stamp := -1000
var _drive_cam_extra := 0.0
var _drive_cam_target := 0.0


var _dc_active := false
var _dc_sa_mask := 1   # spring arm collision mask saved while a vehicle camera owns it
var _dc_prev_fp := false
var _dc_look_t := -100000
var _dc_arm := 6.0
var _dc_excl := RID()


var _drive_roll := 0.0
var _dc_was_back := false
var _dc_off := Vector3.ZERO
var _dc_preset := -1
var speed_lines_enabled: bool = true   # settings toggle
var _speed_layer: CanvasLayer
var _speed_rect: ColorRect
var _speed_mat: ShaderMaterial
var _speed_i := 0.0


## ---- Unified camera trauma: ONE entry point for bullets, blasts, crashes and hits ----
## add_trauma(strength 0..1, world_dir): strength squared drives a smooth noise shake (offset + roll); world_dir (the direction the
## force pushes) also gives the camera a short directional kick that settles back. Works on foot, in cars, in the helicopter.
const TRAUMA_DECAY := 1.35        # trauma lost per second
const TRAUMA_MAX_OFFSET := 0.085  # metres of lens offset at trauma 1
const TRAUMA_MAX_ROLL := 0.045    # radians of roll at trauma 1
const TRAUMA_FREQ := 12.0         # shake speed (noise steps per second)
var trauma: float = 0.0
var camera_shake_scale: float = 1.0   # settings slider (0 = off, 1 = default, 1.5 = strong)
var _trauma_noise: FastNoiseLite
var _hit_kick := Vector2.ZERO
var _hit_roll := 0.0


## Wall-aware arm: the SpringArm cuts in at once when something is in the way (so the camera never goes through a wall)
## but, once the way is free again, the arm grows back at ARM_RELEASE_SPEED instead of popping out in one frame.
const ARM_RELEASE_SPEED := 6.0   # metres per second
var _arm_free := -1.0
var _arm_cap := 99.0
var _arm_written := -1.0
