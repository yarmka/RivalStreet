shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, shadows_disabled, vertex_lighting;
// الشجرة البعيدة: لوحة 2D (مثلثين) تلف ناحية الكاميرا. INSTANCE_CUSTOM.x = رقم الشجرة في الأطلس.

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 tiles = vec2(6.0, 3.0);
uniform vec3 cam_pos;
uniform float zoom = 1.0;
uniform float from_m = 220.0;
uniform float to_m = 1400.0;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float e = distance(o.xz, cam_pos.xz) / zoom;
	float id = INSTANCE_CUSTOM.x;
	UV = (UV + vec2(mod(id, tiles.x), floor(id / tiles.x))) / tiles;
	vec2 to_cam = normalize(cam_pos.xz - o.xz + vec2(0.001));
	// مقياس النسخة (w, h, w) بدون دوران، فنلف اللوحة بالإحداثيات المحلية
	VERTEX = vec3(to_cam.y * VERTEX.x, VERTEX.y, -to_cam.x * VERTEX.x);
	if (e < from_m || e >= to_m) {
		VERTEX = vec3(0.0);
	}
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec4 a = texture(atlas, UV);
	ALBEDO = a.rgb * mix(0.72, 1.12, UV.y * -tiles.y + floor(UV.y * tiles.y) + 1.0);   // darker at the foot of the crown
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	BACKLIGHT = a.rgb * 0.35;
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ROUGHNESS = 1.0;
}
