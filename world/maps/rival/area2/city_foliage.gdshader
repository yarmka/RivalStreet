shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
// City maple / palm close by: soft wind, lit leaves (see foliage.gdshaderinc) and warm light from the street lamps at night.
#include "res://world/wind.gdshaderinc"
#include "res://world/maps/rival/foliage.gdshaderinc"
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut = 0.0;
uniform float mesh_h = 8.0;
global uniform sampler2D lamp_light : filter_linear, repeat_disable;
global uniform vec4 lamp_rect;
global uniform float city_night;
varying vec3 v_w;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float up = clamp(VERTEX.y / mesh_h, 0.0, 1.0);
	float ph = wind_phase * 2.4 + o.x + o.z + (VERTEX.x + VERTEX.z) * 1.7;
	float amp = up * up * (0.03 + wind_power * 0.22) * wind_gust(o.xz) * step(0.01, alpha_cut);
	VERTEX += wind_to_local(MODEL_MATRIX, vec3(sin(ph) * amp, sin(ph * 1.7) * amp * 0.4, cos(ph * 1.2) * amp));
	vec4 fv = foliage_vertex(VERTEX, mesh_h, NORMAL, MODELVIEW_MATRIX, step(0.01, alpha_cut));
	v_n = fv.xyz;
	v_ao = fv.w;
	v_var = foliage_shade(o);
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	float leaf = step(0.01, alpha_cut);
	ALBEDO = foliage_albedo(a.rgb * tint.rgb, leaf);
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	NORMAL = normalize(v_n);
	BACKLIGHT = ALBEDO * 0.4 * leaf;
	ROUGHNESS = 1.0;
	float lp = texture(lamp_light, (v_w.xz - lamp_rect.xy) * lamp_rect.zw).r * city_night;
	EMISSION = ALBEDO * vec3(1.0, 0.70, 0.32) * lp * 1.3;
}
