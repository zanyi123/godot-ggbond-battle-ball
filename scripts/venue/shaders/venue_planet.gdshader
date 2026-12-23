shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// 蓝白星（远景行星）——程序化海洋/大陆/云带 + 大气边缘辉光（2026-12-22）
uniform vec3 ocean_deep : source_color = vec3(0.035, 0.165, 0.420);
uniform vec3 ocean_shallow : source_color = vec3(0.130, 0.490, 0.760);
uniform vec3 land_color : source_color = vec3(0.380, 0.520, 0.380);
uniform vec3 cloud_color : source_color = vec3(0.940, 0.970, 1.000);
uniform vec3 atmo_color : source_color = vec3(0.480, 0.800, 1.000);
uniform float cloud_cover : hint_range(0.0, 1.0, 0.01) = 0.52;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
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
		p = p * 2.07 + vec2(13.7, 7.1);
		a *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 uv = UV;
	// 球面经纬 → 平面采样；低速漂移云带
	float lon = (uv.x - 0.5) * 6.28318;
	float lat = (uv.y - 0.5) * 3.14159;
	vec2 p = vec2(lon * 1.35, lat * 2.1);

	float continents = fbm(p * 1.7 + vec2(3.1, 7.4));
	float ocean_n = fbm(p * 2.6 + vec2(9.0, 2.0));

	vec3 col = mix(ocean_deep, ocean_shallow, smoothstep(0.30, 0.72, ocean_n));
	// 大陆/岛屿（低占比）
	float land_mask = smoothstep(0.585, 0.635, continents);
	vec3 land = mix(vec3(0.270, 0.430, 0.310), land_color, fbm(p * 5.0));
	col = mix(col, land, land_mask * 0.82);

	// 云带：纬向拉伸 + 缓移
	float swirl = fbm(vec2(lon * 2.3 + TIME * 0.006, lat * 4.5 + fbm(p * 2.0) * 1.2));
	float clouds = smoothstep(0.50, 0.80, swirl + cloud_cover * 0.28);
	col = mix(col, cloud_color, clouds * 0.90);

	// 大气边缘辉光（fresnel）
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndv, 2.6);
	col = mix(col, atmo_color, rim * 0.85);

	ALBEDO = col;
}
