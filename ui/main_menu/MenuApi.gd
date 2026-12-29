extends "res://ui/main_menu/MenuBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func _process(_delta: float) -> void:
	pass


func _build() -> void:
	pass


func _goto(page: String, animate: bool = true) -> void:
	pass


func _build_mp_page() -> void:
	pass


func set_rooms(rooms: Array) -> void:
	pass


func _discover_maps() -> Array[Dictionary]:
	return []


func _select_map(path: String) -> void:
	pass


func _render_previews() -> void:
	pass


func _start_selected_map(from := 0.0) -> void:
	pass


func _on_fps_back_to_select() -> void:
	pass


func _open_settings() -> void:
	pass


func _on_settings_closed() -> void:
	pass


func _show_message(msg: String) -> void:
	pass


func return_to_menu() -> void:
	pass


func _fade_in() -> void:
	pass


func _open_create_room() -> void:
	pass


func _try_join(r: Dictionary) -> void:
	pass


func _on_lan_joined(map_path: String) -> void:
	pass


func _play_intro() -> void:
	pass


## The test map: only the developer / admin name sees it, everywhere.
const TEST_MAP := "res://world/maps/Test_Lab.tscn"
const DEFAULT_MAP := "res://world/maps/Rival_Terrain.tscn"


func _map_allowed(path: String) -> bool:
	return path != TEST_MAP or PP.is_dev()


## The name can change while the menu is open: show / hide the test map card.
func _refresh_map_cards() -> void:
	if not _map_allowed(_selected_map):
		_select_map(DEFAULT_MAP)
	for p in _cards:
		(_cards[p] as Control).visible = _map_allowed(p)
