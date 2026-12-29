extends "res://ui/car_edit/CarEditLayout.gd"


func _open_edit(i: int) -> void:
	if _sel_tab >= 0:
		return
	_sel_tab = i
	_rebuild_edit(i)
	_kill_tween()
	_edit.visible = true
	_edit.modulate.a = 1.0
	_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tw.tween_property(_main, "modulate:a", 0.0, 0.18)
	_tw.chain().tween_callback(func() -> void: _main.visible = false)
	_slide(_edit_bar, 260.0, 0.0, 0.38)
	_slide(_edit_panel, -940.0, 0.0, 0.42)
	edit_toggled.emit(true)
	manual_camera.emit(String(TABS[i][0]) == "الملصقات")


func close_edit() -> void:
	if _sel_tab < 0:
		return
	_sel_tab = -1
	_kill_tween()
	_main.visible = true
	_main.modulate.a = 0.0
	_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tw.tween_property(_main, "modulate:a", 1.0, 0.3).set_delay(0.12)
	_slide(_edit_bar, 0.0, 260.0, 0.28)
	_slide(_edit_panel, 0.0, -940.0, 0.3)
	_tw.chain().tween_callback(func() -> void:
		if _sel_tab < 0:
			_edit.visible = false)
	edit_toggled.emit(false)
	manual_camera.emit(false)


func _kill_tween() -> void:
	if _tw != null and _tw.is_valid():
		_tw.kill()


## يحرّك عنصراً عمودياً (بالبكسل المرجعي) عبر الإزاحات
func _slide(c: Control, from_dy: float, to_dy: float, dur: float) -> void:
	var t0 := c.offset_top
	var b0 := c.offset_bottom
	if from_dy == to_dy:
		return
	var setter := func(v: float) -> void:
		c.offset_top = t0 + v * _k
		c.offset_bottom = b0 + v * _k
	# نعيد الإزاحات الأصلية بعد انتهاء الحركة لأن t0/b0 تكون ملتقطة قبل الحركة (الوضع الراحة)
	setter.call(from_dy)
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_method(setter, from_dy, to_dy, dur)
	tw.tween_callback(func() -> void:
		c.offset_top = t0
		c.offset_bottom = b0)


func _rebuild_edit(i: int) -> void:
	_opts_title.text = TABS[i][0]
	(_opts_icon as IconBox).kind = TABS[i][1]
	_opts_icon.queue_redraw()
	for c in _tiles_row.get_children():
		c.queue_free()
	for c in _opts_vbox.get_children():
		c.queue_free()
	_color_opts.clear()
	if i == 4:
		_stickers_tab()
		return
	# مربعات الخيارات (سوداء مؤقتاً)
	var count: int = TILES[i][0]
	var group: Array = []
	for n in range(count):
		var t := Tile.new("%s %d" % [TILES[i][1], n + 1], TABS[i][1], _font, _k)
		t.custom_minimum_size = Vector2(190, 156) * _k
		t.selected = (n == 0)
		_tiles_row.add_child(t)
		group.append(t)
	for t in group:
		t.tapped.connect(func() -> void:
			for o in group:
				o.selected = (o == t)
				o.queue_redraw())
	# إعدادات التبويب في القائمة اليمنى
	match i:
		0:
			_glass_slider(_og("شفافية الزجاج"))
			_color(_og(""), "لون التظليل", "glass", GlassTint.get_tint(_car_id))
			_plate(_og("نص لوحة السيارة"))
		1:
			_color(_og(""), "لون الجنوط", "rim", CarLook.get_color(_car_id, "rim"))
			if not CarLook.MATS.has(_car_id) or (CarLook.MATS[_car_id] as Dictionary).has("caliper"):   # النيسان ما فيه كاليبر
				_color(_og(""), "لون الكاليبر", "caliper", CarLook.get_color(_car_id, "caliper"))
			_chips(_og("نوع الجنط"), ["سبورت", "كلاسيك", "ديب", "مشبك"], 0)
			_stepper(_og("حجم الجنط"), 19)
		2:
			_color(_og(""), "لون الضوء الأمامي", "light", CarLook.get_color(_car_id, "light"))
			_toggle(_og("تشغيل الأضواء"), bool(CarLook.get_value(_car_id, "lights_on")), "lights_on")
		3:
			_chips(_og("ارتفاع السيارة"), ["منخفضة", "عادية", "مرتفعة"], int(CarLook.get_value(_car_id, "height")), "height")
		5:
			_color(_og(""), "لون الهيكل", "body", CarLook.get_color(_car_id, "body"))
			_chips(_og("اللمعة"), ["مطفي", "لامع"], int(CarLook.get_value(_car_id, "gloss")), "gloss")
		6:
			_color(_og(""), "لون النيون تحت السيارة", "neon", CarLook.get_color(_car_id, "neon"))
			_toggle(_og("تشغيل النيون"), bool(CarLook.get_value(_car_id, "neon_on")), "neon_on")


# ───────────────────────────── تبويب الملصقات ─────────────────────────────

## الشريط السفلي = صور الملصقات (ضغطة = إضافة للسيارة)، والقائمة اليمنى = ملصقات السيارة + لوحة التحكم الكاملة + فلتر التصنيف.
func _stickers_tab() -> void:
	_dc_box = _og("")
	_dc_msg = _lbl("", 20, Color(1.0, 0.55, 0.45), HORIZONTAL_ALIGNMENT_CENTER)
	_dc_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dc_msg.custom_minimum_size = Vector2(300, 0) * _k
	_dc_build()
	var names: Array = ["الكل"]
	names.append_array(StickerDB.CATEGORIES)
	var fl := _flow(_og("التصنيف (للشريط السفلي)"))
	var group: Array = []
	for n in range(names.size()):
		var c := Chip.new(String(names[n]), _font, maxi(8, int(22 * _k)), _k)
		c.custom_minimum_size = Vector2(150, 56) * _k
		c.selected = (n == _stk_cat)
		fl.add_child(c)
		group.append(c)
	_stk_chips = group
	for c in group:
		c.tapped.connect(func() -> void:
			_stk_cat = group.find(c)
			for o in group:
				o.selected = (o == c)
				o.queue_redraw()
			_fill_sticker_tiles())
	# إضافة صورة من معرض الجوال (تظهر في تصنيف "مخصص" وتنضاف للسيارة مباشرة)
	var gal := _flow(_og("صورتك من معرض الجوال"))
	var gal_btn := Chip.new("+ إضافة صورة من المعرض", _font, maxi(8, int(22 * _k)), _k)
	gal_btn.custom_minimum_size = Vector2(330, 56) * _k
	gal.add_child(gal_btn)
	gal_btn.tapped.connect(_dc_pick_gallery)
	_fill_sticker_tiles()


## يفتح معرض الجوال (نافذة النظام) لاختيار صورة تصير ملصقاً
func _dc_pick_gallery() -> void:
	if _gal_dialog == null or not is_instance_valid(_gal_dialog):
		_gal_dialog = FileDialog.new()
		_gal_dialog.use_native_dialog = true          # نافذة النظام (معرض الصور في أندرويد)
		_gal_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_gal_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_gal_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; الصور"])
		_gal_dialog.title = "اختر صورة للملصق"
		_gal_dialog.process_mode = Node.PROCESS_MODE_ALWAYS
		_gal_dialog.file_selected.connect(_dc_gallery_picked)
		add_child(_gal_dialog)
	_gal_dialog.popup_centered_ratio(0.8)


func _dc_gallery_picked(path: String) -> void:
	var sid := StickerDB.import_custom(path)
	if sid == "":
		_dc_notify("تعذّر استخدام هذه الصورة (أو وصلت الحد الأقصى %d صورة)" % StickerDB.CUSTOM_MAX_COUNT)
		return
	_stk_cat = StickerDB.CATEGORIES.size()   # "مخصص" آخر تصنيف (الرقم + 1 لأن 0 = الكل)
	for i in range(_stk_chips.size()):
		var ch = _stk_chips[i]
		if is_instance_valid(ch):
			ch.selected = (i == _stk_cat)
			ch.queue_redraw()
	_stk_sel = sid
	_fill_sticker_tiles()
	sticker_picked.emit(_car_id, sid)
	_dc_add(sid)


func _sticker_checker() -> ImageTexture:
	if _stk_chk == null:
		var img := Image.create_empty(16, 16, false, Image.FORMAT_RGB8)
		for y in range(16):
			for x in range(16):
				var dark: bool = ((x >> 3) + (y >> 3)) % 2 == 0
				img.set_pixel(x, y, Color(0.40, 0.41, 0.44) if dark else Color(0.52, 0.53, 0.56))
		_stk_chk = SafeTex.from_image(img)
	return _stk_chk


## يملأ الشريط السفلي بملصقات التصنيف المختار
func _fill_sticker_tiles() -> void:
	for c in _tiles_row.get_children():
		_tiles_row.remove_child(c)
		c.queue_free()
	var sc := _tiles_row.get_parent() as ScrollContainer
	if sc != null:
		sc.scroll_horizontal = 0
	var ids: Array[String] = StickerDB.all_ids() if _stk_cat == 0 else StickerDB.ids_in(StickerDB.CATEGORIES[_stk_cat - 1])
	var group: Array = []
	for id in ids:
		var t := StickerTile.new(id, _font, _k, _sticker_checker())
		t.custom_minimum_size = Vector2(160, 156) * _k
		t.selected = (id == _stk_sel)
		_tiles_row.add_child(t)
		group.append(t)
	for t in group:
		t.tapped.connect(func() -> void:
			_stk_sel = t.id
			for o in group:
				o.selected = (o == t)
				o.queue_redraw()
			sticker_picked.emit(_car_id, t.id)
			_dc_add(t.id))
