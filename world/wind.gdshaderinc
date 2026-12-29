// Shared wind for grass and trees. The globals are written every frame by world/maps/rival/GrassSystem.gd.
global uniform vec2 wind_dir;
global uniform float wind_power;   // 0..1, gusts included (WeatherController.wind_strength)
global uniform float wind_phase;   // grows faster in strong wind, so the speed changes without jumps

// gust waves that travel over the ground, about 0.1 .. 1
float wind_gust(vec2 p) {
	float a = dot(p, wind_dir) * 0.09 - wind_phase;
	return 0.55 + 0.45 * sin(a) * sin(a * 0.37 + p.x * 0.031 + p.y * 0.047);
}

// world-space offset -> instance local space (instances have yaw + uniform scale only)
vec3 wind_to_local(mat4 m, vec3 d) {
	return (transpose(mat3(m)) * d) / max(dot(m[0].xyz, m[0].xyz), 0.0001);
}
