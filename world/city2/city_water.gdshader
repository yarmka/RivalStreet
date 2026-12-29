shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
uniform vec4 shallow_color : source_color = vec4(0.12, 0.42, 0.5, 0.82);
uniform float wave_speed = 0.6;
void fragment() {
	vec2 p = (VERTEX.xz + vec2(0.0));
	float t = TIME * wave_speed;
	vec3 n = vec3(sin(p.x * 0.35 + t) * 0.06 + sin(p.y * 0.5 - t * 1.3) * 0.05, 1.0, cos(p.y * 0.3 + t * 0.8) * 0.06);
	NORMAL = normalize(n);
	ALBEDO = shallow_color.rgb;
	ALPHA = shallow_color.a;
	ROUGHNESS = 0.08;
	SPECULAR = 0.9;
	METALLIC = 0.0;
}
