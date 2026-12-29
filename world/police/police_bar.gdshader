shader_type spatial;
// The police car's OWN light bar (a part of the glb model) flashes red / blue: this overlay only lights the vertices of the model that lie
// inside box_min..box_max (model space) - nothing is built by code. Left half (x < 0) red, right half blue. The flash phase comes from
// TIME, so no script has to touch it every frame; lights_on is the only thing the script sets (per car, when the state changes).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform vec3 box_min = vec3(-0.7, 1.45, 0.0);
uniform vec3 box_max = vec3(0.7, 1.8, 0.5);
uniform vec3 col_left : source_color = vec3(1.0, 0.05, 0.05);
uniform vec3 col_right : source_color = vec3(0.1, 0.25, 1.0);
uniform float energy = 3.0;
instance uniform float lights_on = 0.0;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
	VERTEX += NORMAL * 0.004;   // above the original surface (no z-fight)
}

void fragment() {
	bool inside = all(greaterThan(lp, box_min)) && all(lessThan(lp, box_max));
	if (!inside || lights_on < 0.5) {
		discard;
	}
	float ph = floor(mod(TIME * 9.0, 8.0));
	bool left = lp.x < 0.0;
	float on = left ? (ph < 3.0 ? 1.0 : 0.0) : ((ph >= 4.0 && ph < 7.0) ? 1.0 : 0.0);
	ALBEDO = (left ? col_left : col_right) * on * energy;
	ALPHA = on;
}
