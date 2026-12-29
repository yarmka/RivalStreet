shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, shadows_disabled, vertex_lighting;
// UV.y: 0 = root, 1 = tip.
#include "res://world/wind.gdshaderinc"
global uniform float weather_snow;
global uniform vec3 fx_sun_dir;
uniform vec4 fade = vec4(-2.0, -1.0, 36.0, 48.0);   // grow in x..y, shrink out z..w (metres from the camera)
varying vec3 col;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float h = fract(sin(dot(o.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float d = distance(o.xz, CAMERA_POSITION_WORLD.xz) + (h - 0.5) * 8.0;
	float k = smoothstep(fade.x, fade.y, d) * (1.0 - smoothstep(fade.z, fade.w, d));
	float tip = UV.y;
	// wide patches of lush and dry grass, dark roots, pale tips
	float patch_k = 0.5 + 0.5 * sin(o.x * 0.21 + sin(o.z * 0.13) * 2.0) * sin(o.z * 0.17 + sin(o.x * 0.11) * 2.5);
	vec3 leaf = mix(vec3(0.105, 0.195, 0.028), vec3(0.27, 0.25, 0.065), clamp(patch_k * 0.8 + h * h * 0.45 - 0.15, 0.0, 1.0));
	col = mix(vec3(0.035, 0.060, 0.010), leaf, smoothstep(0.0, 0.7, tip)) + vec3(0.07, 0.07, 0.02) * tip * tip * h;
	// the sun shining THROUGH the blades when you look toward it
	vec3 to_eye = normalize(CAMERA_POSITION_WORLD - o);
	col += vec3(0.16, 0.17, 0.03) * pow(max(dot(-to_eye, fx_sun_dir), 0.0), 3.0) * tip * step(0.0, fx_sun_dir.y);
	col = mix(col, vec3(0.80, 0.83, 0.90), clamp(weather_snow, 0.0, 1.0) * (0.35 + 0.5 * tip));
	float len = length(MODEL_MATRIX[1].xyz);
	float g = wind_gust(o.xz);
	float bend = tip * tip * len * (0.04 + wind_power * 0.40) * g;
	float flutter = sin(wind_phase * 4.0 + h * 40.0 + VERTEX.x * 9.0) * tip * len * (0.015 + wind_power * 0.05);
	vec3 off = vec3(wind_dir.x * bend - wind_dir.y * flutter, -bend * bend / max(len, 0.1), wind_dir.y * bend + wind_dir.x * flutter);
	VERTEX = (VERTEX + wind_to_local(MODEL_MATRIX, off)) * k;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);   // same light on both faces
	ALBEDO = col;
	ROUGHNESS = 1.0;
}
