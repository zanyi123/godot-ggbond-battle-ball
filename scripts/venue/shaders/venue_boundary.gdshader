shader_type spatial;

// 蓝色禁区 · 源晶水面（场地外圈的“禁入边区”视觉换皮；位置/边界仍由 field_zone.gd 白线界定）
// 深靛蓝 + 流动青金细纹 + 轻微星点反射，呼应参考图的蓝绿色场边与蓝白星主题。
uniform vec3 deep_color : source_color = vec3(0.028, 0.115, 0.215);
uniform vec3 mid_color : source_color = vec3(0.055, 0.290, 0.420);
uniform vec3 glint_color : source_color = vec3(0.580, 0.930, 1.000);
uniform float flow_speed = 0.035;
uniform float glint_strength : hint_range(0.0, 1.0, 0.01) = 0.55;

varying vec3 wpos;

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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(13.1, 4.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz * 0.012;
	vec2 flow = vec2(TIME * flow_speed, TIME * flow_speed * 0.4);
	float n = fbm(p * 1.5 + flow) + 0.5 * fbm(p * 3.1 - flow * 1.5);
	float ripple = smoothstep(0.38, 0.82, n);

	vec3 col = mix(deep_color, mid_color, ripple * 0.85);
	// 青金辉纹：水波褶线
	float folds = abs(sin(n * 16.0 + TIME * 0.25));
	float glint = smoothstep(0.90, 1.0, folds) * (0.45 + 0.55 * vnoise(p * 6.0 + flow));
	col += glint_color * glint * glint_strength * 0.55;
	// 细碎星光
	float speck = step(0.994, hash21(floor(wpos.xz * 0.55)));
	col += glint_color * speck * 0.6;

	ALBEDO = col;
	ROUGHNESS = 0.22;
	METALLIC = 0.35;
	SPECULAR = 0.6;
}
