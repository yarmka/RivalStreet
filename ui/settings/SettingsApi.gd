extends "res://ui/settings/SettingsBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func _lock_game(lock: bool) -> void:
	pass


func _flush_save() -> void:
	pass


func _show_toast(_msg: String) -> void:
	pass


func _refresh_all() -> void:
	pass


func _build_ui() -> void:
	pass


func _select_tab(id: String) -> void:
	pass


func _build_graphics_page() -> Control:
	return null


func _apply_preview_settings() -> void:
	pass


func _update_preview(delta: float) -> void:
	pass


func _update_preset_buttons() -> void:
	pass


func _build_audio_page() -> Control:
	return null


func _build_controls_page() -> Control:
	return null


func _build_game_page() -> Control:
	return null


func _build_errors_page() -> Control:
	return null
