extends Label
## Admin only, top of the loading screen: shows what the map maths runs on, e.g.  الأرض: Rust  |  الأحجار: GDScript
## Green = Rust, orange = GDScript (slower), nothing shown to normal players or when no map wrote a status.

const PP = preload("res://ui/PlayerProfile.gd")
const EngineStatus = preload("res://boot/EngineStatus.gd")

var _t: float = 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	offset_top = 6.0
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_font_size_override("font_size", 16)
	add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	add_theme_constant_override("outline_size", 5)
	visible = false


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.5
	if not _is_admin() or EngineStatus.items.is_empty():
		visible = false
		return
	var parts: PackedStringArray = []
	var all_rust: bool = true
	for k in EngineStatus.items:
		var e: String = String(EngineStatus.items[k])
		parts.append("%s: %s" % [k, e])
		if not e.begins_with("Rust") or e.contains("قديم"):
			all_rust = false
	text = "  |  ".join(parts)
	add_theme_color_override("font_color", Color(0.45, 1.0, 0.55) if all_rust else Color(1.0, 0.7, 0.3))
	visible = true


func _is_admin() -> bool:
	if PP.is_dev():
		return true
	var adm: Node = get_tree().get_first_node_in_group("admin_state")
	return adm != null and adm.has_method("is_admin") and bool(adm.call("is_admin"))
