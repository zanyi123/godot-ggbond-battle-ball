shader_type sky;

// 恒源纪元 · 星火场天空（2026-12-26 三次返修：方向空间无缝）
// 蓝白星拂晓：地平线暖金/青蓝渐变 + 高空气辉；自产 Cubemap 星穹（银河/尘带/少量星等）；
// 天顶偏右「恒源遗迹·光疤」紫金边缘+暖白裂核（持续呼吸扰动）。
// 关键：全文件不使用 atan/asin / 经纬度 2D 噪声；星图按 EYEDIR 方向直接采样 Cubemap，
// 高空薄尘用方向空间连续函数，任何 yaw / pitch 都没有经度回绕竖缝或极点楔形缝。

uniform vec3 zenith_color : source_color = vec3(0.035, 0.075, 0.185);
uniform vec3 mid_color : source_color = vec3(0.105, 0.270, 0.500);
uniform vec3 horizon_color : source_color = vec3(0.560, 0.760, 0.890);
uniform vec3 dawn_color : source_color = vec3(1.000, 0.700, 0.430);
uniform vec3 scar_core : source_color = vec3(1.000, 0.930, 0.770);
uniform vec3 scar_gold : source_color = vec3(1.000, 0.620, 0.240);
uniform vec3 scar_violet : source_color = vec3(0.560, 0.280, 0.900);
uniform samplerCube star_cube : source_color, filter_linear_mipmap;
uniform float star_strength : hint_range(0.0, 4.0) = 0.85;
uniform float sky_drift = 0.00022;
uniform float twinkle_strength : hint_range(0.0, 1.0) = 0.45; // 保留接口；已不再叠 2D atan 闪烁网格

vec3 rot_y(vec3 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}

// 仅用于光疤局部 2D 扰动（局部切平面坐标，不跨球面、不按经度回绕）
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.2);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	float h = clamp(d.y, -0.2, 1.0);
	vec2 flat_d = normalize(d.xz + vec2(0.0001));
	float sun_side = pow(max(dot(flat_d, normalize(vec2(-0.55, -1.0))), 0.0), 2.5);

	// ── 大气渐变（地平线 → 中空 → 天顶）：纯仰角 + 太阳方位，方向连续
	vec3 col = mix(horizon_color, mid_color, smoothstep(0.0, 0.26, h));
	col = mix(col, zenith_color, smoothstep(0.18, 0.85, h));

	// ── 地平线暖光（太阳方位：左后方）
	col = mix(col, dawn_color, sun_side * exp(-max(h, 0.0) * 8.0) * 0.62);

	// ── 自产 Cubemap 星穹：按视线方向直接采样，绕 Y 极慢漂移；地平线/晨光处淡出（拂晓只留少量星）
	vec3 stars = texture(star_cube, rot_y(d, TIME * sky_drift)).rgb;
	float star_vis = smoothstep(0.055, 0.34, h) * (1.0 - 0.72 * sun_side * exp(-max(h, 0.0) * 5.0));
	col += stars * star_strength * star_vis;

	// ── 高空极淡源尘：方向空间连续函数（无 atan / 无经度回绕，替代旧 az 2D fbm 薄云）
	float dust = 0.5 + 0.5 * sin(d.x * 3.1 + d.z * 2.4 + d.y * 1.7 + TIME * 0.015)
		* sin(d.z * 2.9 - d.x * 1.3 - d.y * 2.2 + 1.3);
	float dust_vis = smoothstep(0.56, 0.94, dust) * smoothstep(-0.02, 0.12, h) * (0.25 + 0.75 * h);
	col += vec3(0.020, 0.032, 0.060) * dust_vis * (1.0 - 0.55 * sun_side);

	// ── 恒源遗迹·光疤（偏右上，压到地平线上方 ~13°，默认第三人称机位可见）
	vec3 sc = normalize(vec3(0.34, 0.25, -1.0));
	vec3 upv = normalize(cross(vec3(0.0, 1.0, 0.0), sc));
	vec3 upp = normalize(cross(sc, upv));
	vec2 q = vec2(dot(d, upv), dot(d, upp));
	float c = cos(0.62);
	float s = sin(0.62);
	vec2 r = vec2(q.x * c + q.y * s, -q.x * s + q.y * c);
	float breathe = 1.0 + 0.08 * sin(TIME * 0.42);
	float wob = (fbm(vec2(r.x * 16.0, r.y * 16.0) + vec2(TIME * 0.018, 0.0)) - 0.5) * 0.028;
	float u = r.x;
	float v = r.y + wob;
	float core = exp(-(u * u) / 0.0038 - (v * v) / 0.00055) * breathe;
	float halo = exp(-(u * u) / 0.021 - (v * v) / 0.0038) * breathe;
	float rimr = sqrt((u * u) / 0.012 + (v * v) / 0.0011);
	float rim = exp(-pow((rimr - 1.0) / 0.30, 2.0)) * breathe;
	col += scar_core * core * 1.55;
	col += scar_gold * halo * 0.42;
	col += scar_violet * halo * 0.55;
	col += scar_violet * rim * 0.30;

	// ── 地平线以下：与云海衔接深色雾
	col = mix(col, vec3(0.13, 0.24, 0.40), smoothstep(0.0, -0.12, h));
	COLOR = col;
}
