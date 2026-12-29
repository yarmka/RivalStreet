extends RefCounted
## The global shader values the city shaders read: city_night (0 day .. 1 night, set by world/CityDressing.gd) and the baked street-lamp
## light (lamp_light / lamp_rect, filled by world/LampFx.gd). They must exist BEFORE a shader that uses them is loaded, so NewCity calls
## ensure() first thing (and CityDressing calls it too: the second call does nothing).

const LampFx = preload("res://world/LampFx.gd")

static var _done: bool = false


static func ensure() -> void:
	if _done:
		return
	_done = true
	if not ProjectSettings.has_setting("shader_globals/city_night"):
		RenderingServer.global_shader_parameter_add(&"city_night", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	if not ProjectSettings.has_setting("shader_globals/win_glow"):
		RenderingServer.global_shader_parameter_add(&"win_glow", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
	if not ProjectSettings.has_setting("shader_globals/fx_mist"):
		RenderingServer.global_shader_parameter_add(&"fx_mist", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	LampFx.ensure_globals()
