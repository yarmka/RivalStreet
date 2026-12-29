extends Node3D
## الثوابت والمتغيرات والإشارات المشتركة

signal died(actor: NpcActor)

const GameSfx = preload("res://audio/GameSfx.gd")
const HitBoxScript = preload("res://world/npc/NpcHitBox.gd")
const NpcReward = preload("res://world/NpcReward.gd")
const HitReactScript = preload("res://world/npc/NpcHitReact.gd")
const PersonaScript = preload("res://world/npc/NpcPersona.gd")
const NpcWounds = preload("res://world/npc/NpcWounds.gd")

enum Lod { NEAR, MID, FAR }
enum Gait { IDLE, WALK, RUN }
enum React { NONE, SURRENDER, FLEE }

const WALK_SPEED: float = 1.35
const STROLL_FACTOR: float = 0.7
const RUN_SPEED_MEN: float = 3.1
const RUN_SPEED_WOMEN: float = 2.8
const ACCEL: float = 3.0
const BRAKE: float = 6.0
const BRAKE_HARD: float = 12.0       # surrendering: stops dead
const TURN_RATE: float = 6.0
const BLEND_TIME: float = 0.25
const MIN_ANIM_SCALE: float = 0.5
const MAX_ANIM_SCALE: float = 1.6
const FAST_CLIP_SPEED: float = 2.0
const MOVE_START: float = 0.12        # hysteresis of the idle <-> walk clip switch (m/s)
const MOVE_STOP: float = 0.06
const END_WAIT: float = 0.9           # standing time at the end of an open route before walking back

const LANE: float = 0.3               # sidewalk lane: 0.3 m to the right of the route centre line (the other side while overtaking)
const LANE_RATE: float = 4.0
const POI_REACH: float = 0.7
const BODY_RADIUS: float = 0.3
const LOOK_AHEAD: float = 2.4
const STUCK_TIME: float = 1.2         # blocked this long (and standing) -> overtake, then turn around
const OVERTAKE_TIME: float = 5.0
const MAX_OFF: float = 2.5            # section 1: the farthest a citizen steps away from the route centre line to walk around something
const DETOUR_HOLD: float = 0.6        # keeps the detour lane this long after the obstacle was last beside / ahead
const DETOUR_RATE: float = 3.0
const SurfaceLookupScript = preload("res://world/SurfaceLookup.gd")
const TURN_COOLDOWN: float = 8.0

const AIM_RANGE: float = 25.0         # a pointed weapon is noticed up to this distance from the player (and only if the citizen can see him)
const AIM_FOV_HALF_DEG: float = 70.0  # the citizen must be looking towards the player within this half angle
const BODY_SCALE: float = 1.0         # exact size of the original models
const BLEED_TIME: float = 25.0        # a wounded citizen leaves drops on the ground this long
const BloodStains = preload("res://world/BloodStains.gd")
const FootstepController = preload("res://player/FootstepController.gd")   # the same footstep sounds as the player
const STEP_HEAR_DIST: float = 28.0    # citizens farther than this from the camera have no footstep node at all

## Well-known clothing colours (nothing neon). A new random pair every time a citizen is spawned.
const TOP_COLORS: Array[Color] = [Color(0.92, 0.92, 0.92), Color(0.12, 0.12, 0.12), Color(0.12, 0.18, 0.38), Color(0.5, 0.5, 0.52),
	Color(0.72, 0.12, 0.12), Color(0.16, 0.36, 0.72), Color(0.8, 0.72, 0.55), Color(0.35, 0.4, 0.2), Color(0.12, 0.4, 0.22),
	Color(0.45, 0.1, 0.14), Color(0.42, 0.28, 0.16), Color(0.5, 0.68, 0.86), Color(0.78, 0.6, 0.2)]
const BOTTOM_COLORS: Array[Color] = [Color(0.22, 0.32, 0.5), Color(0.12, 0.12, 0.12), Color(0.28, 0.28, 0.3), Color(0.7, 0.6, 0.42),
	Color(0.12, 0.18, 0.36), Color(0.38, 0.26, 0.16), Color(0.36, 0.4, 0.24), Color(0.55, 0.55, 0.57), Color(0.85, 0.85, 0.82)]
static var _outfit_cache: Dictionary = {}   # "id_kind_colour" -> shared material (one per model and colour, so citizens still batch)
const AIM_RADIUS: float = 1.6         # + 0.01 m per metre: how far the aim ray may pass from the citizen's chest
const SIGHT_RANGE: float = 35.0       # surrendering: the player is "seen" within this distance ...
const SIGHT_FOV_HALF_DEG: float = 120.0   # ... and inside this half angle in front of the citizen ...
const LOST_TIME: float = 0.8          # ... and the player must be gone this long before the waiting starts
const FLEE_SAFE_DIST: float = 100.0     # RivalStreet S6: keeps running until this far (m) from the threat
const FLEE_MAX_TIME: float = 150.0      # safety net: calms down after this long even if 200 m was not reached
const FLEE_STALL_TIME: float = 30.0     # no farther point reachable for this long (the end of the map): calms down
const HOP_RADIUS: float = 28.0          # how far (m) a fleeing citizen looks for another route to run to
const HOP_MIN_GAIN: float = 6.0         # the other route must be at least this much farther from the threat
const FLEE_LOST_TIME: float = 6.0
const REACT_COOLDOWN: float = 1.5
const SURRENDER_BLEND: float = 0.4

const MAX_HP: float = 100.0
const HIT_STUN: Dictionary = {"head": 0.6, "chest": 0.35, "abdomen": 0.5, "arm": 0.15, "leg": 0.0}   # seconds the citizen stands still after a hit
const STUN_MOVE: float = 0.35         # share of the normal speed kept while a hit citizen is stunned
const LIMP_TIME: float = 7.0          # a leg hit: slow for this long
const LIMP_FACTOR: float = 0.45
const BULLET_PUSH: float = 14.0       # impulse on the chest of the ragdoll
const CORPSE_MIN: float = 60.0        # the body stays 60 - 120 s, then vanishes
const CORPSE_MAX: float = 120.0
const FADE_TIME: float = 2.0
const FAR_TICK: float = 0.5           # FAR citizens think / walk this often
const CULL_TICK: float = 0.1          # a citizen that is off screen / behind a wall (NpcManager._update_cull) thinks / walks this often, without animation
const MID_TICK: float = 0.04          # MID citizens (30 - 90 m): AI, walking and animation 20 times a second (the picture at that distance cannot show the difference)

var npc_id: int = 1
var female: bool = false
var gait: int = Gait.WALK
var speed: float = 0.0                # current ground speed (m/s)

var _model: Node3D
var _skel: Skeleton3D
var _player: AnimationPlayer
var _speeds: Dictionary = {}
var _current_clip: StringName = &""
var _moving: bool = false
var _speed_factor: float = 1.0        # personal walking pace (0.9 .. 1.1)
var _rng: RandomNumberGenerator

var _route: Dictionary = {}
var _route_index: int = -1
var _s: float = 0.0
var _dir: float = 1.0
var _end_wait: float = 0.0
var _off: Vector2 = Vector2.ZERO      # lateral offset (world x/z) from the route centre line
var _lane_cur: float = LANE           # current lateral offset (m, + = right of the walking direction)
var _lane_goal: float = LANE          # detour lane chosen by _avoid() (valid while _detour_t > 0)
var _detour_t: float = 0.0

# AI state
var _pause_t: float = 0.0             # > 0: standing (stop at a place / random pause)
var _face: Vector2 = Vector2.ZERO     # world x/z point to look at while standing (zero = keep looking along the route)
var _event_t: float = 10.0            # time to the next random behaviour
var _hurry_t: float = 0.0
var _stroll_t: float = 0.0
var _turn_cd: float = 0.0
var _overtake_t: float = 0.0
var _block_t: float = 0.0
var _free_t: float = 0.0
var _stuck_stage: int = 0
var _stop_cd: Dictionary = {}         # stop index -> seconds until this stop may be used again

# reaction to a pointed weapon (section 4)
var _react: int = React.NONE
var _react_cd: float = 0.0
var _scan_t: float = 0.0
var _car_scan_t: float = 0.0
var _dodge_cd: float = 0.0
var _sees: bool = true                # last result of the sight check (surrender / flee)
var _sight_t: float = 0.0
var _lost_t: float = 0.0              # seconds the player has been out of sight
var _sr_waiting: bool = false         # surrender phase 2: the player is gone, waiting before walking on
var _sr_wait: float = 0.0
var _flee_check_t: float = 0.0
var _persona: Dictionary = {}
var _threat := Vector2.ZERO           # world x/z the citizen runs away from
var _threat_player: bool = true       # the threat is the player himself (follows him)
var _danger_seen: int = 0
var _panic_delay: float = -1.0        # >= 0: reacting to a shot in this many seconds
var _panic_origin := Vector2.ZERO
var _panic_from_player: bool = true
var _flee_t: float = 0.0
var _calming: bool = false
var _calm_t: float = 0.0
var _calm_total: float = 1.0
var _flee_prog_t: float = 0.0
var _flee_prog_d: float = 0.0
var _flee_corner_n: int = 0
var _hop_walk: bool = false           # the hop is a calm walk back onto the walking line (after a knock / push), not a flee run
var _applied_pos: Vector3 = Vector3.INF   # where _apply_transform last put the body (if the body is elsewhere, something moved it)
var _hop_active: bool = false         # running straight to another route (off the sidewalk line)
var _hop_to := Vector2.ZERO
var _hop_route: int = 0
var _hop_s: float = 0.0
var _hop_t: float = 0.0
var _hop_limit: float = 5.0
var _hop_cd: float = 0.0
var _hop_fail: int = 0               # failed searches in a row: each one widens the search radius
var _flee_best_d: float = 0.0        # farthest distance from the threat reached so far
var _flee_best_t: float = 0.0        # seconds without getting farther (the reachable map is used up)
var _calm_from: float = 0.0          # distance to the threat when the calming started

# bullets / death / LOD (section 5)
var hp: float = MAX_HP
var _dead: bool = false
var _lod: int = Lod.NEAR
var _far_acc: float = 0.0
var _cull: int = 0                    # 0 = in the camera's view, 1 = off screen, 2 = behind a wall (set by NpcManager; animation paused, AI at CULL_TICK)
var _occ_n: int = 0                   # wall tests in a row that said "hidden"
var _logic_acc: float = 0.0           # MID: time collected between two logic steps
var _hitbox: Node
var _react_mod: SkeletonModifier3D
var _ragdoll: RagdollController
var _rolling: bool = false            # read by FootstepController (citizens never roll)
var is_puppet: bool = false           # read by FootstepController
var _is_crouched: bool = false        # read by FootstepController
var _steps: Node = null               # FootstepController, only while the citizen is near the camera
var _steps_t: float = 0.0
var _bleed_t: float = 0.0             # >0: wounded, drops blood while walking
var _drip_t: float = 0.0
var _corpse_t: float = 0.0
var _vanishing: bool = false
var _hit_stun: float = 0.0
var _limp_t: float = 0.0
var _blast_push: Vector3 = Vector3.ZERO
var _blast_vel: Vector3 = Vector3.ZERO   # RPG: the whole body is thrown (a little), not only the chest nudged
var _wall_t: float = 0.0
var _knocked: bool = false            # section 2: hit by a car but alive: limp body on the ground for a few seconds
var _knock_t: float = 0.0
var _getup_t: float = -1.0            # >= 0: the get-up clip is playing (_knocked stays true, so nothing else moves the body)
var _getup_len: float = 0.0
var _getup_clip: StringName = &""
var _getup_prev: Vector2 = Vector2.ZERO
var _getup_blend: GetUpBlend
var _knock_src := Vector2.ZERO        # world x/z of the car that hit it (it runs away from there afterwards)
var _car_launch: bool = false         # the push comes from a car: do not add the citizen's own stumble
var _car_cd_ms: int = 0
const KNOCK_MIN := 3.5
const KNOCK_MAX := 6.0
var _recent_speed: float = 0.0

# ---- RivalStreet S6: shared world. The HOST runs the AI / HP / death of every citizen; on the other players' games a citizen is a PUPPET:
# it only follows the host's snapshots (position, speed, gait, reaction) and plays the host's hit / death events. Damage is never computed twice.
var net_id: int = 0                   # the host's id of this citizen (0 = offline)
var puppet: bool = false
var _head_kill: bool = false          # the killing hit was a headshot (NPC_HEADSHOT_REWARD)
var credit_peer: int = 0               # peer whose shot / blast / car is killing this citizen (0 = nobody): gets Wallet.NPC_KILL_REWARD
var _ni := NetInterp.new()            # timestamped snapshots of the host's citizen (drawn ~0.12 s in the past, between two packets)
var _net_has: bool = false
var _snap_pos := Vector3.ZERO         # the last snapshot position / host time (to estimate the velocity)
var _snap_ts: float = -1.0
var _wall_ahead: bool = false


# ---------------------------------------------------------------- AI

var _scream_cd: float = 0.0


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for c in node.get_children():
		var f: Skeleton3D = _find_skeleton(c)
		if f != null:
			return f
	return null
