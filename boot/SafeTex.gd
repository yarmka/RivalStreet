class_name SafeTex
extends RefCounted
## تكستر بسيط بديل لأي صورة/تكستر فارغ.
## السبب: الخطأ  _texture_2d_update: Condition "p_image.is_null() || p_image->is_empty()"
## يطلع لما تنرفع صورة فاضية للـGPU. هنا أي صورة فاضية تتبدّل بتكستر رمادي صغير (4x4) بدل ما ينرفع فراغ.
## الاستخدام:  SafeTex.from_image(img)  بدل  ImageTexture.create_from_image(img)

static var _fallback: ImageTexture
static var _fixed: int = 0


## تكستر رمادي بسيط 4x4 (مشترك، ينبني مرة وحدة).
static func fallback() -> ImageTexture:
	if _fallback == null:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.5, 0.5, 0.5, 1.0))
		_fallback = ImageTexture.create_from_image(img)
	return _fallback


## نفس ImageTexture.create_from_image لكن ما يرجع null ولا يرفع صورة فاضية أبداً.
static func from_image(img: Image) -> ImageTexture:
	if img == null or img.is_empty() or img.get_width() < 1 or img.get_height() < 1:
		_fixed += 1
		return fallback()
	var t := ImageTexture.create_from_image(img)
	if t == null:
		_fixed += 1
		return fallback()
	return t


## هل التكستر فاضي (بدون حجم)؟ ما يقرأ الصورة من الـGPU (ما فيه تزامن مع الرندر).
static func is_empty_tex(t: Texture2D) -> bool:
	return t == null or t.get_width() < 1 or t.get_height() < 1


## يمشي على المشهد على فريمات (كل 4ms يرجّع الفريم) ويبدّل أي تكستر فارغ في خامات StandardMaterial3D بالبسيط.
static func sanitize_tree(root: Node) -> void:
	if root == null or not root.is_inside_tree():
		return
	var tree := root.get_tree()
	var stack: Array[Node] = [root]
	var t0: int = Time.get_ticks_usec()
	var seen: Dictionary = {}
	while not stack.is_empty():
		var raw = stack.pop_back()
		if not is_instance_valid(raw):
			continue
		var n: Node = raw as Node
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					_fix_mat(mi.get_active_material(s), seen)
			_fix_mat(mi.material_override, seen)
		elif n is Sprite3D:
			var sp := n as Sprite3D
			if sp.texture != null and is_empty_tex(sp.texture):
				sp.texture = fallback()
				_fixed += 1
		for c in n.get_children():
			stack.append(c)
		if Time.get_ticks_usec() - t0 > 4000:
			await tree.process_frame
			if not is_instance_valid(root) or not root.is_inside_tree():
				return
			t0 = Time.get_ticks_usec()


static func _fix_mat(m: Material, seen: Dictionary) -> void:
	if m == null or not (m is BaseMaterial3D):
		return
	var id: int = m.get_instance_id()
	if seen.has(id):
		return
	seen[id] = true
	var b := m as BaseMaterial3D
	for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_EMISSION]:
		var t: Texture2D = b.get_texture(slot)
		if t != null and is_empty_tex(t):
			b.set_texture(slot, fallback())
			_fixed += 1
	# normal/roughness/metallic... الفاضي منها يُشال (null = قيمة افتراضية محايدة) بدل ما نحط رمادي يخرّب الإضاءة
	for slot in [BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_ROUGHNESS, BaseMaterial3D.TEXTURE_METALLIC,
			BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION, BaseMaterial3D.TEXTURE_HEIGHTMAP]:
		var t2: Texture2D = b.get_texture(slot)
		if t2 != null and is_empty_tex(t2):
			b.set_texture(slot, null)
			_fixed += 1


static func fixed_count() -> int:
	return _fixed
