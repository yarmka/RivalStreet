extends "res://ui/main_menu/MenuMultiplayer.gd"


# ───────────────────────────── المابات ─────────────────────────────

func _discover_maps() -> Array[Dictionary]:
	var paths: Array[String] = []
	var dir := DirAccess.open("res://world/maps")
	if dir:
		dir.list_dir_begin()
		var file := dir.get_next()
		while file != "":
			if not dir.current_is_dir():
				var f := file.trim_suffix(".remap")
				if f.to_lower().ends_with(".tscn"):
					paths.append("res://world/maps/" + f)
			file = dir.get_next()
		dir.list_dir_end()
	var result: Array[Dictionary] = []
	for p in paths:
		var nm := p.get_file().get_basename().replace("_", " ").capitalize()
		result.append({"path": p, "name": nm})
	return result


func _select_map(path: String) -> void:
	_selected_map = path
	for p in _cards:
		(_cards[p] as MapCard).set_selected(p == path)


func _map_name(path: String) -> String:
	for item in _map_items:
		if str(item.path) == path:
			return str(item.name)
	return path.get_file().get_basename()


func _preview_cache_path(path: String) -> String:
	var v := str(ProjectSettings.get_setting("application/config/version", "0"))
	return PREVIEW_CACHE_DIR + "%s_v%d_%s.png" % [path.get_file().get_basename(), PREVIEW_CACHE_VER, v.validate_filename()]


func _apply_preview(path: String, img: Image) -> void:
	_previews[path] = SafeTex.from_image(img)
	if _cards.has(path):
		(_cards[path] as MapCard).set_preview(_previews[path])


## يرسم صورة معاينة حقيقية لكل ماب (إطار واحد) ثم يحرر المشهد المؤقت.
## تحسين: الصورة تنحفظ في user:// (أول تشغيل فقط يبني الماب المؤقت) ويتأجل البناء لين تختفي شاشة التحميل.
func _static_preview_path(path: String) -> String:
	return MAP_IMG_DIR + path.get_file().get_basename() + ".png"


func _render_previews() -> void:
	# 0) الصور الثابتة المجهّزة مسبقاً داخل المشروع
	for item in _map_items:
		var sp := _static_preview_path(str(item.path))
		if ResourceLoader.exists(sp):
			var tex := ResourceTrace.load_res(sp) as Texture2D
			if tex != null:
				_previews[str(item.path)] = tex
				if _cards.has(str(item.path)):
					(_cards[str(item.path)] as MapCard).set_preview(tex)
	if not LIVE_PREVIEW_FALLBACK:
		return
	# 1) من الكاش (فوري، بدون بناء الماب)
	var missing: Array = []
	for item in _map_items:
		var path: String = str(item.path)
		if _previews.has(path):
			continue
		var cp := _preview_cache_path(path)
		var cached: Image = Image.load_from_file(cp) if FileAccess.file_exists(cp) else null
		if cached != null and not cached.is_empty():
			_apply_preview(path, cached)
		else:
			missing.append(path)
	if missing.is_empty():
		return
	# 2) أول مرة: لا نبني الماب والشاشة تحمّل (كان هذا يجمّدها) — ننتظر لين يختفي Boot والقائمة تظهر
	while get_tree().root.has_node("Boot"):
		await get_tree().process_frame
	await get_tree().create_timer(0.6, true).timeout
	for path in missing:
		if _started or _loading_map or _previews.has(path):
			return
		var packed := ResourceTrace.load_res(path) as PackedScene
		if packed == null:
			continue
		var vp := SubViewport.new()
		vp.size = Vector2i(800, 400)
		vp.own_world_3d = true
		vp.msaa_3d = Viewport.MSAA_2X
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(vp)
		var inst := packed.instantiate()
		vp.add_child(inst)
		if inst.has_signal("map_ready") and not bool(inst.get("map_is_ready")):   # the forest builds itself over many frames
			while is_instance_valid(inst) and not bool(inst.get("map_is_ready")):
				if _started or _loading_map:
					vp.queue_free()   # the player pressed Play: do not build a second forest in the background
					return
				await get_tree().process_frame
			var pveg: Node = inst.get_node_or_null("Vegetation")
			while pveg != null and is_instance_valid(pveg) and pveg.has_signal("built") and not bool(pveg.get("is_built")):
				await get_tree().process_frame
		var env := ResourceTrace.load_res("res://world/environment.tres") as Environment
		var we := WorldEnvironment.new()
		we.environment = env
		vp.add_child(we)
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-50, -35, 0)
		sun.light_energy = 1.3
		vp.add_child(sun)
		var cam := Camera3D.new()
		cam.fov = 62
		vp.add_child(cam)
		# a map can set its own preview shot with metadata/preview_position and metadata/preview_target on its root node
		var cam_pos := Vector3(-4, 4.2, 30)
		var cam_target := Vector3(2, 2.0, 0)
		if inst.has_meta("preview_position"):
			cam_pos = inst.get_meta("preview_position")
		if inst.has_meta("preview_target"):
			cam_target = inst.get_meta("preview_target")
		cam.position = cam_pos
		cam.look_at(cam_target, Vector3.UP)
		cam.current = true
		for i in 4:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		vp.queue_free()
		if img != null and not img.is_empty():
			DirAccess.make_dir_recursive_absolute(PREVIEW_CACHE_DIR)
			img.save_png(_preview_cache_path(path))
			_apply_preview(path, img)
		# السماح للمنيو بالتنفس بين الخرائط
		await get_tree().process_frame


## Section 3 (world separation): everything that belongs to the world being left is cleared, so nothing leaks into the next one
## (cars, citizens, traffic cars, mine state). Called when a map starts loading and when the player goes back to the menu.
func _isolate_world() -> void:
	var tr := get_tree()
	tr.call_group("car_system", "stash_all")          # a driver is put out first (Car.force_release), then every car is hidden away
	tr.call_group("moto_system", "remove_bike")
	tr.call_group("helicopter_system", "stash_all")   # pilot out, helicopter back to its waiting spot
	tr.call_group("drone_system", "stash_all")        # drone view closed, drone removed
	for n in tr.get_nodes_in_group("remote_rocket"):
		n.queue_free()
	for n in tr.get_nodes_in_group("npc_corpse"):
		n.queue_free()
	# last safety net: if the player is still flagged as being in a vehicle, he is put back on his feet right here
	var pl := tr.get_first_node_in_group("player") as CharacterPlayer
	if pl != null and pl.car_busy:
		pl.car_end(pl.global_position, pl.visual_root.global_rotation.y)
	tr.call_group("npc_manager", "world_changed")
	tr.call_group("traffic_manager", "world_changed")
