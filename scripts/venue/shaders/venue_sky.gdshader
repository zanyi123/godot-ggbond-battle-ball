shader_type sky;

// 恒源纪元 · 归源选拔场天空（2026-12-22）
// 蓝白星拂晓：地平线暖金/青蓝渐变，高空靛蓝，星尘与星云带，
// 天顶偏右是「恒源遗迹·光疤」——紫金边缘 + 暖白核心，极缓呼吸。
// 纯程序化，无外部贴图，零版权风险。

uniform vec3 zenith_color : source_color = vec3(0.035, 0.075, 0.185);
uniform vec3 mid_color : source_color = vec3(0.105, 0.270, 0.500);
uniform vec3 horizon_color : source_color = vec3(0.560, 0.760, 0.890);
uniform vec3 dawn_color : source_color = vec3(1.000, 0.700, 0.430);
uniform vec3 scar_core : source_color = vec3(1.000, 0.930, 0.770);
uniform vec3 scar_gold : source_color = vec3(1.000, 0.620, 0.240);
uniform vec3 scar_violet : source_color = vec3(0.560, 0.280, 0.900);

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

vec3 star_field(vec3 d) {
	vec2 sph = vec2(atan(d.x, -d.z), asin(clamp(d.y, -1.0, 1.0)));
	vec2 uv = sph * vec2(170.0, 130.0);
	vec2 cell = floor(uv);
	vec2 local = fract(uv) - 0.5;
	float h = hash21(cell);
	float lit = smoothstep(0.988, 1.0, h);
	float core = exp(-dot(local, local) * 42.0);
	float tw = 0.72 + 0.28 * sin(TIME * 1.4 + h * 90.0);
	return vec3(0.82, 0.90, 1.0) * lit * core * tw * 1.7;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	float h = clamp(d.y, -0.2, 1.0);

	// ── 大气渐变（地平线 → 中空 → 天顶）
	vec3 col = mix(horizon_color, mid_color, smoothstep(0.0, 0.26, h));
	col = mix(col, zenith_color, smoothstep(0.18, 0.85, h));

	// ── 地平线暖光（太阳方位：左后方）
	vec2 flat_d = normalize(d.xz + vec2(0.0001));
	float sun_side = pow(max(dot(flat_d, normalize(vec2(-0.55, -1.0))), 0.0), 2.5);
	col = mix(col, dawn_color, sun_side * exp(-max(h, 0.0) * 8.0) * 0.62);

	// ── 高空薄云 / 星云带
	float az = atan(d.x, -d.z);
	float band = fbm(vec2(az * 1.8 + TIME * 0.006, h * 4.0));
	float cloud = fbm(vec2(az * 3.2 + TIME * 0.004, h * 9.0 + 2.0));
	col += vec3(0.08, 0.12, 0.22) * smoothstep(0.45, 0.85, band) * (0.25 + 0.75 * h);
	col = mix(col, vec3(0.86, 0.93, 1.0), smoothstep(0.56, 0.82, cloud) * exp(-max(h, 0.0) * 5.5) * 0.55);

	// ── 星点（只在较高天区）
	col += star_field(d) * smoothstep(0.06, 0.35, h);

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
	// 疤痕边缘弧线
	float rimr = sqrt((u * u) / 0.012 + (v * v) / 0.0011);
	float rim = exp(-pow((rimr - 1.0) / 0.30, 2.0)) * breathe;
	col += scar_core * core * 1.55;
	col += scar_gold * halo * 0.42;
	col += scar_violet * halo * 0.55;
	col += scar_violet * rim * 0.30;

	// ── 地平线以下：与云海衔接的深色雾
	col = mix(col, vec3(0.13, 0.24, 0.40), smoothstep(0.0, -0.12, h));
	COLOR = col;
}
