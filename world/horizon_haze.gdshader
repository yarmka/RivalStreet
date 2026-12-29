shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 haze_color : source_color = vec3(0.65, 0.74, 0.85);
uniform float start_m = 5000.0;   // من هنا يبدأ التضبيب
uniform float end_m = 15000.0;
uniform float max_k = 0.92;

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	if (d <= 0.0000001) {
		discard;   // السماء نفسها
	}
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float k = smoothstep(start_m, end_m, length(v.xyz / v.w)) * max_k;
	if (k <= 0.001) {
		discard;
	}
	ALBEDO = haze_color;
	ALPHA = k;
}
