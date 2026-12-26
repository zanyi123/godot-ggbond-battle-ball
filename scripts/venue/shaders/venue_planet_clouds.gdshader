shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, fog_disabled;

// 蓝白星 · 云层壳（2026-12-25 二次返修：Cubemap 方向采样）
// 云图按球面方向直接采样；云层独立球壳由脚本略快于地表旋转；内部用绕 Y 方向旋转做缓速漂移与形变，无极点/经线接缝。
uniform samplerCube cloud_cube : source_color, filter_linear_mipmap;
uniform vec3 sun_dir = vec3(-0.40, 0.70, 0.60);
uniform float cloud_drift = 0.0008;
uniform float cloud_opacity = 0.92;
uniform float cloud_motion = 0.075;

varying vec3 obj_dir;
varying vec3 w_normal;
varying vec3 w_pos;

vec3 rot_y(vec3 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}

void vertex() {
	obj_dir = normalize(VERTEX);
	w_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 d = normalize(obj_dir);
	// 第一层：缓慢经向漂移
	vec4 c1 = texture(cloud_cube, rot_y(d, TIME * cloud_drift));
	// 第二层：稍快相位错开 + 随时间缓慢摆动的方向偏移，形成云带形变/流动
	float ang2 = TIME * cloud_drift * 1.65 + 0.012 + 0.004 * sin(TIME * cloud_motion + d.x * 9.0 + d.z * 7.0);
	vec4 c2 = texture(cloud_cube, rot_y(d, ang2));
	float density = mix(c1.a, c2.a, 0.36);
	float alpha = clamp(density * cloud_opacity, 0.0, 1.0);
	// 云厚处更白，薄处偏冷灰
	vec3 base = mix(c1.rgb * vec3(0.86, 0.90, 0.97), c2.rgb, 0.30);

	vec3 L = normalize(sun_dir);
	float ndl = dot(normalize(w_normal), L);
	float day = smoothstep(-0.20, 0.38, ndl);
	float term = exp(-pow((ndl - 0.02) / 0.18, 2.0));
	float direct = clamp(ndl * 1.10 + 0.16, 0.0, 1.35);
	vec3 day_tint = mix(vec3(1.0, 0.98, 0.96), vec3(1.0, 0.72, 0.50), term * 0.62);
	vec3 night_tint = vec3(0.035, 0.060, 0.115);
	vec3 color = mix(night_tint, base * day_tint * direct, day);
	color += vec3(1.0, 0.58, 0.33) * term * 0.13;
	ALBEDO = color;
	ALPHA = alpha;
}
