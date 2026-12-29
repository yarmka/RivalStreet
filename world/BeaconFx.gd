extends Node3D
## Red aircraft-warning lights on top of the skyscrapers.
## ONE MultiMesh of camera-facing quads for all towers (one draw call). Every light blinks on its own phase (about 28 flashes a minute,
## a soft incandescent rise and fall, not an on / off switch). Each one has a tight bright core, a wide red halo, a veil of haze and, when
## the camera looks straight at it, a few thin uneven rays like a real lens / eye (same look as the street-lamp glare in LampFx.gd).
## Only at night (global shader value city_night, set by CityDressing); during the day the shader moves the quads off screen. Towers behind
## other buildings are hidden by the depth test. Cost: nothing for far / daytime instances (the vertex shader discards them).
##
## Use:  var fx := BeaconFx.new(); parent.add_child(fx); fx.setup(PackedVector3Array of tower-top positions in the parent's space)

const SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, fog_disabled;
global uniform float city_night;
uniform vec3 tint = vec3(1.0, 0.10, 0.06);
varying float v_star;
varying float v_fade;
varying float v_blink;
float h11(float x) { return fract(sin(x * 127.1) * 43758.5453); }
void vertex() {
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 wp = (INV_VIEW_MATRIX * vec4(c, 1.0)).xyz;
	float d = length(c);
	vec3 dir = c / max(d, 0.001);
	float focus = -dir.z;
	// blink: 2.1 s period, own phase per tower, ~0.45 s of light with a soft rise and a slower fall
	float ph = fract(TIME / 2.1 + h11(floor(wp.x * 0.37) + floor(wp.z * 0.53) * 7.0));
	float rise = smoothstep(0.0, 0.05, ph);
	float fall = 1.0 - smoothstep(0.05, 0.24, ph);
	v_blink = 0.04 + rise * fall;
	v_star = smoothstep(0.94, 0.9995, focus) * (1.0 - smoothstep(150.0, 700.0, d));
	v_fade = (1.0 - smoothstep(900.0, 1400.0, d)) * smoothstep(1.0, 4.0, d) * smoothstep(0.02, 0.20, city_night) * step(0.05, -c.z);
	if (v_fade <= 0.002) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		// world size grows with distance so the light stays visible from far away
		float scale = clamp(d * 0.045, 2.5, 30.0) * mix(1.0, 1.9, v_star);
		vec3 vp = c + vec3(VERTEX.xy * scale, 0.0) - dir * (scale * 0.5 + 1.0);
		POSITION = PROJECTION_MATRIX * vec4(vp, 1.0);
	}
}
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float ang = atan(p.y, p.x);
	float core = exp(-r * r * 220.0);
	float halo = exp(-r * 9.0);
	float veil = 1.0 / (1.0 + r * r * 40.0);
	float n = sin(ang * 21.0 + 0.7) * sin(ang * 33.0 + 2.9) + 0.6 * sin(ang * 9.0 + 1.1);
	float rays = pow(clamp(n * 0.65, 0.0, 1.0), 2.0) * exp(-r * 4.0) * smoothstep(0.02, 0.12, r);
	float a = core * 1.6 + halo * 0.55 + veil * mix(0.05, 0.20, v_star) + v_star * rays * 0.45;
	a *= 1.0 - smoothstep(0.55, 1.0, r);
	a *= v_fade * v_blink;
	vec3 col = mix(tint, vec3(1.0, 0.55, 0.45), clamp(core * 1.3, 0.0, 1.0));
	ALBEDO = col;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""


func setup(tops: PackedVector3Array) -> void:
	if tops.is_empty():
		return
	var qm := QuadMesh.new()
	qm.size = Vector2.ONE
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER
	mat.shader = sh
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = qm
	mm.instance_count = tops.size()
	for i in tops.size():
		mm.set_instance_transform(i, Transform3D(Basis(), tops[i]))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "BeaconLights"
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.extra_cull_margin = 2000.0   # the quad is placed in the vertex shader: never let the engine cull it by its tiny box
	mmi.set_meta("no_weather_overlay", true)
	add_child(mmi)
