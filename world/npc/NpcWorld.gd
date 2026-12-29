extends RefCounted
class_name NpcWorld
## Section 3: the moving obstacles the citizens must not walk into (the player, remote players, cars, the other citizens).
## NpcManager refills this list ~20x per second (world x/z metres); every NpcActor only reads it. Static obstacles (walls) are not here:
## the sidewalk routes already keep 0.5 m clearance from the buildings (NpcPathData).
## Section 4: also the player's weapon state (aim ray, position) that NpcManager reads from the player's WeaponController, so the citizens
## can notice that a gun is pointed at them and can check whether they still see the player.
## obs_id = npc_id of a citizen (so it can skip itself), 0 for anything else.

const RADIUS_CITIZEN: float = 0.3
const RADIUS_PLAYER: float = 0.35
const RADIUS_CAR: float = 1.5

static var obs_pos := PackedVector2Array()
static var obs_rad := PackedFloat32Array()
static var obs_id := PackedInt32Array()

static var car_pos := PackedVector2Array()           # moving cars (world x/z) and their velocity, refilled with the obstacles: citizens jump out of the way
static var car_vel := PackedVector2Array()

static var player_valid: bool = false
static var player_pos: Vector3 = Vector3.ZERO         # world position of the local player (feet)
static var player_rid: RID = RID()                    # physics body of the player (line-of-sight rays ignore it)
static var aim_active: bool = false                   # the player holds a weapon in aim mode
static var aim_origin: Vector3 = Vector3.ZERO         # aim ray (camera through the aim dot)
static var aim_dir: Vector3 = Vector3.FORWARD
static var aim_hit_dist: float = 0.0                  # distance along the aim ray to the first thing it hits (walls, cars...)


## World position NPCs / traffic should treat as the player: the helicopter's body while the player flies one, else the player's own body.
static func anchor_pos(tree: SceneTree, pl: Node3D) -> Vector3:
	for h in tree.get_nodes_in_group("helicopters"):
		if bool(h.get("piloted")):
			var ch: Node3D = h.get("chassis") as Node3D
			if ch != null:
				return ch.global_position
	return pl.global_position


static func clear_player() -> void:
	player_valid = false
	aim_active = false


static func clear() -> void:
	car_pos.clear()
	car_vel.clear()
	obs_pos.clear()
	obs_rad.clear()
	obs_id.clear()


static func add(p: Vector2, radius: float, id: int) -> void:
	obs_pos.append(p)
	obs_rad.append(radius)
	obs_id.append(id)


# ---------------------------------------------------------------- RivalStreet S5: danger events (gunshots, explosions)
static var danger_pos: Vector3 = Vector3.ZERO
static var danger_radius: float = 0.0
static var danger_seq: int = 0                       # grows with every event; each citizen remembers the last one it evaluated
static var danger_from_player: bool = true           # true: the citizen flees from the player himself, false: from the point


## A loud event at `pos` that citizens within `radius` metres (x their own hearing) can notice.
static func report_danger(pos: Vector3, radius: float, from_player: bool = true) -> void:
	danger_pos = pos
	danger_radius = radius
	danger_from_player = from_player
	danger_seq += 1
