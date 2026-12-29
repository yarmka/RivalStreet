shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
// الشجرة الكاملة (قريب). تختفي الشجرة نفسها إذا صار بعدها الفعلي (البعد ÷ الزوم) أكبر من near_m.

#include "res://world/wind.gdshaderinc"
#include "res://world/maps/rival/foliage.gdshaderinc"

uniform float mesh_h = 10.0;   // model height in its own units (TreeSystem.gd)
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut = 0.0;
uniform float lift = 1.0;
uniform vec3 cam_pos;
uniform float zoom = 1.0;
uniform float near_m = 220.0;

void vertex() {
	if (distance(MODEL_MATRIX[3].xz, cam_pos.xz) / zoom >= near_m) {
		VERTEX = vec3(0.0);
	} else {
		vec3 o = MODEL_MATRIX[3].xyz;
		float tall = mesh_h * length(MODEL_MATRIX[1].xyz);   // metres
		float up = clamp(VERTEX.y / max(mesh_h, 0.001), 0.0, 1.0);
		float out_k = clamp(length(VERTEX.xz) / max(mesh_h, 0.001) * 4.0, 0.0, 1.0);   // 0 = trunk, 1 = branch ends
		float g = wind_gust(o.xz);
		float sway = up * up * tall * (0.004 + wind_power * 0.035) * g;
		float ph = wind_phase * 2.6 + o.x + o.z + (VERTEX.x + VERTEX.y + VERTEX.z) / max(mesh_h, 0.001) * 14.0;
		float shake = out_k * up * (0.03 + wind_power * 0.28) * g;
		vec3 off = vec3(wind_dir.x * sway + sin(ph * 1.3) * shake * 0.5, sin(ph) * shake, wind_dir.y * sway + cos(ph * 1.1) * shake * 0.5);
		VERTEX += wind_to_local(MODEL_MATRIX, off);
	}
	vec4 fv = foliage_vertex(VERTEX, mesh_h, NORMAL, MODELVIEW_MATRIX, step(0.01, alpha_cut));
	v_n = fv.xyz;
	v_ao = fv.w;
	v_var = foliage_shade(MODEL_MATRIX[3].xyz);
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	float leaf = step(0.01, alpha_cut);
	ALBEDO = foliage_albedo(a.rgb * tint.rgb * lift, leaf);
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	NORMAL = normalize(v_n);
	BACKLIGHT = ALBEDO * 0.4 * leaf;
	ROUGHNESS = 1.0;
}
