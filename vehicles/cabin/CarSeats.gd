extends RefCounted
## SECTION 1 of the passenger system: the SEATS of a car (layout, positions, who sits where).
## It holds only data + bookkeeping, no animation, no network and no HUD (those are sections 2 / 3 / 4), so every later section can build on it.
##
## Seat 0 is ALWAYS the driver. The other seats are passengers. Car-local axes: +Z front, +X = the driver's side (left), -X = the passenger side.
## role: "driver" | "front" (beside the driver) | "rear" | "gunner" (armored truck: the old gun seat, still handled by Car.gd's gunner code).
## side: +1 = driver's side, -1 = the other side.   dz: metres (before SIZE_MULT) from the driver's hips, negative = further back.
##
## Occupancy: occ[i] = peer id of the player who sits there (0 = free). The driver seat is owned by Car.state; Car mirrors it here when needed.

const REAR_DZ := preload("res://vehicles/cars/CarUnits.gd").REAR_DZ          # m: rear seat row behind the front row (before SIZE_MULT)
const DOOR_RADIUS := 1.2        # m: how close to a seat's door the player has to stand to get the "get in" button
const BOARD_MAX_SPEED := 3.0    # m/s: you can only get in / out when the car is (almost) stopped

## seat layouts per car (key = Car.PROFILES key). Every list starts with the driver.
const Cars := preload("res://vehicles/cars/CarRegistry.gd")
const LAYOUTS := {
	"bmw": Cars.BMW.SEATS,
	"supra": Cars.SUPRA.SEATS,
	"challenger": Cars.CHALLENGER.SEATS,
	"nissan": Cars.NISSAN.SEATS,
	"audi": Cars.AUDI.SEATS,
	"m5": Cars.M5.SEATS,
	"landcruiser": Cars.LANDCRUISER.SEATS,
	"matv": Cars.MATV.SEATS,
}
const DEFAULT_LAYOUT := [["driver", 1, 0.0], ["front", -1, 0.0]]

var car_id := ""
var size_mult := 1.0
var roles: Array[String] = []
var sides: Array[int] = []
var dzs: Array[float] = []
var occ: Array[int] = []


func _init(id: String, mult: float) -> void:
	car_id = id
	size_mult = mult
	var lay: Array = LAYOUTS.get(id, DEFAULT_LAYOUT)
	for s in lay:
		roles.append(String(s[0]))
		sides.append(int(s[1]))
		dzs.append(float(s[2]))
		occ.append(0)


func count() -> int:
	return roles.size()


func is_passenger_seat(i: int) -> bool:
	return i > 0 and i < roles.size() and roles[i] != "gunner"


## where the hips sit, in car-local metres. `driver_hips` is the car's own seat_hips (already includes SIZE_MULT).
func hips_local(i: int, driver_hips: Vector3) -> Vector3:
	return Vector3(driver_hips.x * float(sides[i]), driver_hips.y, driver_hips.z + dzs[i] * size_mult)


## where the player stands on the ground to use this seat's door (car-local). `handle` is the driver's door handle (SIZE_MULT included).
func door_local(i: int, handle: Vector3) -> Vector3:
	return Vector3((absf(handle.x) + 0.5) * float(sides[i]), 0.0, handle.z + dzs[i] * size_mult)


## where the player is put when he gets out of this seat (car-local, one metre further out than the door spot)
func exit_local(i: int, handle: Vector3) -> Vector3:
	return Vector3((absf(handle.x) + 1.0) * float(sides[i]), 0.0, handle.z + dzs[i] * size_mult)


func is_free(i: int) -> bool:
	return i >= 0 and i < occ.size() and occ[i] == 0


func occupant(i: int) -> int:
	return occ[i] if (i >= 0 and i < occ.size()) else 0


func seat_of(peer: int) -> int:
	if peer == 0:
		return -1
	return occ.find(peer)


func free_passenger_seats() -> Array[int]:
	var out: Array[int] = []
	for i in roles.size():
		if is_passenger_seat(i) and occ[i] == 0:
			out.append(i)
	return out


func passengers() -> int:
	var n := 0
	for i in roles.size():
		if is_passenger_seat(i) and occ[i] != 0:
			n += 1
	return n


## true = the seat was free and is now yours (a player can only hold one seat of this car at a time)
func claim(i: int, peer: int) -> bool:
	if i < 0 or i >= occ.size() or peer == 0:
		return false
	if occ[i] != 0 and occ[i] != peer:
		return false
	var old := occ.find(peer)
	if old >= 0 and old != i:
		occ[old] = 0
	occ[i] = peer
	return true


func release(i: int, peer: int) -> void:
	if i >= 0 and i < occ.size() and occ[i] == peer:
		occ[i] = 0


func release_peer(peer: int) -> void:
	var i := occ.find(peer)
	if i >= 0 and peer != 0:
		occ[i] = 0


func clear_passengers() -> void:
	for i in range(1, occ.size()):
		occ[i] = 0


## the passenger seat whose door is nearest to `pos` (car-local, ground level) and free, within DOOR_RADIUS; -1 if none.
## The driver seat and the gunner seat count as "nearest" too, so that standing at the driver's door never picks a rear seat (-1 then: Car.gd's own driver / gunner code handles those).
func nearest_free_passenger(pos: Vector3, handle: Vector3) -> int:
	var best := -1
	var best_d := 1.0e9
	for i in roles.size():
		var d := Vector2(pos.x - door_local(i, handle).x, pos.z - door_local(i, handle).z).length()
		if d < best_d:
			best_d = d
			best = i
	if best_d > DOOR_RADIUS or not is_passenger_seat(best) or occ[best] != 0:
		return -1
	return best
