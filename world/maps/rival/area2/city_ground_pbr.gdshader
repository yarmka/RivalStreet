shader_type spatial;
render_mode cull_back;
// City streets with the project textures. UV.x = kind: 0 grass, 1 paving, 2 asphalt, 3 paint. COLOR = tint.
uniform sampler2DArray albedo_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float ground_y = 18.0;
uniform float far_bias = 0.0;
global uniform sampler2D lamp_light : filter_linear, repeat_disable;   // baked street-lamp pools (world/LampFx.gd)
global uniform vec4 lamp_rect;
global uniform float city_night;
global uniform float weather_wet;
varying vec3 wp;
varying flat float kind;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	kind = UV.x;
	// the layers are only centimetres apart: pull each a hair towards the camera so they never flicker
	float layer = clamp((wp.y - ground_y) / 0.03, 0.0, 14.0);
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 1.0 - layer * 0.0004 - far_bias * smoothstep(70.0, 450.0, length(vp.xyz));
	POSITION = PROJECTION_MATRIX * vp;
}

void fragment() {
	vec2 p = wp.xz;
	vec3 col = COLOR.rgb;
	float rough = 0.9;
	if (kind < 0.5) {
		col *= texture(albedo_arr, vec3(p / 3.0, 0.0)).rgb;
	} else if (kind < 1.5) {
		col = texture(sidewalk_tex, p / 2.4).rgb * col * 2.0;
	} else if (kind < 2.5) {
		col = texture(asphalt_tex, p / 6.0).rgb;
		rough = 0.82;
	} else {
		rough = 0.7;
	}
	if (kind > 0.5 && kind < 2.5) {
		// big soft patches (repairs, dirt): breaks the tiled wallpaper look without another texture
		float stain = sin(p.x * 0.071 + sin(p.y * 0.053) * 2.3) * sin(p.y * 0.067 + sin(p.x * 0.041) * 2.9);
		col *= 1.0 - 0.13 * smoothstep(0.1, 0.9, stain);
	}
	float wet = clamp(weather_wet, 0.0, 1.0);
	col *= 1.0 - 0.35 * wet;
	ALBEDO = col;
	ROUGHNESS = mix(rough, 0.12, wet);
	SPECULAR = mix(0.2, 0.5, wet);
	float lp = texture(lamp_light, (p - lamp_rect.xy) * lamp_rect.zw).r * city_night * step(wp.y, 60.0);
	EMISSION = (col + 0.02) * vec3(1.0, 0.70, 0.32) * lp * (2.2 + 1.5 * wet);
}
