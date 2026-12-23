shader_type spatial;
render_mode unshaded, cull_disabled;

// 场地外 · 源雾云海（远看是翻涌云层，在台面下方；2026-12-22）
uniform vec3 cloud_low : source_color = vec3(0.420, 0.560, 0.760);
uniform vec3 cloud_high : source_color = vec3(0.930, 0.965, 1.000);
uniform vec3 haze_color : source_color = vec3(0.560, 0.720, 0.880);
uniform float speed = 0.004;
varying vec3 world_pos;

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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.05 + vec2(11.3, 5.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz * 0.0011;
	vec2 flow = vec2(TIME * speed, TIME * speed * 0.35);
	float n1 = fbm(p * 1.6 + flow);
	float n2 = fbm(p * 3.8 - flow * 1.7 + vec2(4.0, 1.5));
	float c = smoothstep(0.34, 0.84, n1 * 0.66 + n2 * 0.48);
	vec3 col = mix(cloud_low, cloud_high, c);
	float dist = length(world_pos.xz);
	col = mix(col, haze_color, smoothstep(2600.0, 9000.0, dist) * 0.75);
	ALBEDO = col;
}
