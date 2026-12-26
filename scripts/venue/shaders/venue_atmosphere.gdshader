shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, fog_disabled;

// 蓝白星 · 大气层外晕壳（2026-12-25 重制）
// 加法 Fresnel/Rayleigh 边缘散射；晨昏线暖金边；极缓呼吸。独立球壳略大于行星。
uniform vec3 day_color : source_color = vec3(0.26, 0.56, 1.0);
uniform vec3 sunset_color : source_color = vec3(1.0, 0.46, 0.20);
uniform vec3 night_color : source_color = vec3(0.035, 0.085, 0.20);
uniform vec3 sun_dir = vec3(-0.40, 0.70, 0.60);
uniform float intensity = 1.0;
uniform float rim_power = 3.4;

varying vec3 w_normal;
varying vec3 w_pos;

void vertex() {
	w_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 N = normalize(w_normal);
	vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float rim = pow(1.0 - clamp(dot(N, V), 0.0, 1.0), rim_power);
	float ndl = dot(N, normalize(sun_dir));
	float day = smoothstep(-0.30, 0.50, ndl);
	float term = exp(-pow((ndl + 0.02) / 0.20, 2.0));
	vec3 col = mix(night_color, day_color, smoothstep(-0.22, 0.55, ndl));
	col = mix(col, sunset_color, term * 0.80);
	float breathe = 1.0 + 0.045 * sin(TIME * 0.55);
	float edge = clamp(rim * (0.28 + 0.95 * day) * intensity * breathe, 0.0, 1.6);
	ALBEDO = col * edge;
	ALPHA = clamp(edge, 0.0, 1.0);
}
