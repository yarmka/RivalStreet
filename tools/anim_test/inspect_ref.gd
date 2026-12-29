extends SceneTree
func _init():
	for n in ["uzi","pistol","akm","shotgun"]:
		var ps = load("res://assets/weapons/ref/ref_%s.glb" % n) as PackedScene
		if ps == null: print("REF ", n, " load failed"); continue
		var root = ps.instantiate()
		print("REF ", n, " root=", root.name, " children=", root.get_child_count())
		for sk in root.find_children("*", "Skeleton3D", true, false):
			var s := sk as Skeleton3D
			var nm := []
			for i in s.get_bone_count(): nm.append(s.get_bone_name(i))
			print("REF ", n, " skeleton ", s.get_path(), " bones=", s.get_bone_count(), " ", nm.slice(0, 60))
		for ap in root.find_children("*", "AnimationPlayer", true, false):
			var a := ap as AnimationPlayer
			var l := []
			for an in a.get_animation_list(): l.append("%s(%.2fs)" % [an, a.get_animation(an).length])
			print("REF ", n, " anims ", l)
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			print("REF ", n, " mesh ", m.name, " skinned=", m.skin != null, " aabb=", m.get_aabb().size)
	quit()
