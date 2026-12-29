extends RefCounted
## A bullet that hits a car lands on the VISIBLE body (the real mesh: paint, glass, tyres), not on the simplified collision shapes.
## The physics ray only tells us "this car was hit, roughly here"; this class then casts the same bullet line against the car's own
## meshes with a TriangleMesh (a BVH built once per mesh, on the first shot that comes near it) and returns the exact surface point,
## the surface normal and the MeshInstance3D that was hit (the bullet mark is parented to it, so it travels with the car / the part).
##
##   const CarMeshRay = preload("res://weapons/CarMeshRay.gd");  var r := CarMeshRay.refine(collider, hit_position, bullet_dir)   # {} = nothing found (keep the physics hit)
##   r.position / r.normal (towards the shooter) / r.mesh

const MARGIN := 1.6        # m: how far before / after the physics hit point the mesh is searched
const META_TM := "_cmr_tm"


## The node that owns the meshes of a car: the player's Car node (group "cars", parent of the chassis body) or a traffic car (the body itself).
static func car_root(collider: Object) -> Node3D:
	var n := collider as Node
	while n != null:
		if n.is_in_group("cars") or n.is_in_group("traffic_cars"):
			return n as Node3D
		n = n.get_parent()
	return null


static func _tri(mi: MeshInstance3D) -> TriangleMesh:
	var m: Mesh = mi.mesh
	if m == null:
		return null
	if mi.has_meta(META_TM):
		# a dented mesh (CarDeform swaps the mesh) keeps the old tree: a few centimetres of difference, and no rebuild hitch in the middle of a fight
		var old = mi.get_meta(META_TM)
		if old is TriangleMesh:
			return old
		return null
	var tm: TriangleMesh = m.generate_triangle_mesh()
	mi.set_meta(META_TM, tm if tm != null else false)
	return tm


## Cast the bullet line (through `pos`, travelling along `dir`) against the visible meshes of the car.
static func refine(collider: Object, pos: Vector3, dir: Vector3) -> Dictionary:
	var root := car_root(collider)
	if root == null or not is_instance_valid(root) or dir.length() < 0.01:
		return {}
	var d := dir.normalized()
	var a := pos - d * MARGIN
	var b := pos + d * MARGIN
	var best: Dictionary = {}
	var best_t := INF
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible or mi.is_in_group("round_fx") or not mi.is_inside_tree():
			continue
		if not mi.is_visible_in_tree():
			continue
		var inv := mi.global_transform.affine_inverse()
		var la := inv * a
		var lb := inv * b
		var box := mi.get_aabb().grow(0.02)
		if not (box.has_point(la) or box.has_point(lb) or box.intersects_segment(la, lb) != null):
			continue
		var tm := _tri(mi)
		if tm == null:
			continue
		var r: Dictionary = tm.intersect_segment(la, lb)
		if r.is_empty():
			continue
		var wp: Vector3 = mi.global_transform * (r["position"] as Vector3)
		var t := (wp - a).dot(d)
		if t < best_t:
			best_t = t
			var wn: Vector3 = (mi.global_transform.basis.inverse().transposed() * (r["normal"] as Vector3)).normalized()
			if wn.dot(d) > 0.0:
				wn = -wn   # always facing the shooter
			best = {"position": wp, "normal": wn, "mesh": mi}
	return best
