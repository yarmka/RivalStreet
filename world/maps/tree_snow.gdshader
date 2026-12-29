shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, shadows_disabled, vertex_lighting;
#include "res://world/shader_guard.gdshaderinc"
// A tree with a layer of snow: the leaves of the normal tree model (same texture) under a white cover that is thick on top and thin below, broken up by the
// leaf pattern so it looks like snow lying on branches, not paint. Used by IslandTrees for the trees that stand in the snow zone.
//   snow    0 = no snow, 1 = thick     tree_h = height of the model in metres (the snow thins out towards the ground)
//   lift    brightens the (dark) leaf texture of the low poly trees so they never go black in shade

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut : hint_range(0.0, 1.0) = 0.45;
uniform float snow : hint_range(0.0, 1.0) = 0.8;
uniform float tree_h = 18.0;
uniform float lift = 1.6;
varying float vh;

void vertex() {
	NORMAL = sg_dir(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.75), vec3(0.0, 1.0, 0.0));
	vh = clamp(VERTEX.y / max(tree_h, 0.5), 0.0, 1.3);
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	vec3 c = a.rgb * tint.rgb * lift;
	float n = fract(sin(dot(floor(UV * 70.0), vec2(12.9898, 78.233))) * 43758.5453);
	float m = snow * (0.10 + 0.62 * smoothstep(0.10, 0.90, vh)) * (0.45 + 0.85 * n);
	m = clamp(m, 0.0, 0.62);
	c = mix(c, vec3(0.90, 0.93, 0.98), m);
	ALBEDO = sg_col(c, vec3(0.05), 4.0);
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ROUGHNESS = 1.0;
}
