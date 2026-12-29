extends Node3D
## تضبيب الأفق: يبدأ من 5000 م ويشتغل حتى لو خيار الضباب مقفل (مستقل عن ضباب Environment).

const SHADER := preload("res://world/horizon_haze.gdshader")

var _mat := ShaderMaterial.new()


func _ready() -> void:
	_mat.shader = SHADER
	_mat.render_priority = -5   # بعد الغيوم (-10) وقبل الماء والمؤثرات
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = _mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3.ONE * -1.0e5, Vector3.ONE * 2.0e5)
	add_child(mi)


func set_color(c: Color) -> void:
	_mat.set_shader_parameter("haze_color", c)
