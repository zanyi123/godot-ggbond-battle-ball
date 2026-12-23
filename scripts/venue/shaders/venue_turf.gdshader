shader_type spatial;

// 恒源纪元赛场地面：草坪/金属板条纹 + 微光脉络 + 细颗粒（2026-12-22）
// 只作用于材质外观，不改任何场地几何/白线/规则。
uniform vec3 color_a : source_color = vec3(0.035, 0.240, 0.200);
uniform vec3 color_b : source_color = vec3(0.060, 0.335, 0.265);
uniform vec3 sheen : source_color = vec3(0.500, 0.920, 0.760);
uniform float stripe_width = 95.0;
uniform float stripe_strength : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform float mottling : hint_range(0.0, 1.0, 0.01) = 0.30;
uniform float vein_strength : hint_range(0.0, 1.0, 0.01) = 0.25;
uniform float roughness_val : hint_range(0.0, 1.0, 0.01) = 0.82;
uniform float metallic_val : hint_range(0.0, 1.0, 0.01) = 0.02;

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

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float stripe = 0.5 + 0.5 * sin(wpos.x / stripe_width * 6.28318);
	stripe = smoothstep(0.38, 0.62, stripe);
	vec3 col = mix(color_a, color_b, stripe * stripe_strength + (1.0 - stripe_strength) * 0.5);

	// 细颗粒（草叶/石材的明暗斑驳）
	float grain = vnoise(wpos.xz * 0.42) * 0.55 + vnoise(wpos.xz * 1.3) * 0.45;
	col *= 1.0 - mottling * 0.5 + mottling * grain;

	// 极细的源能脉络：斜向 45° 的稀疏线
	float diag = abs(fract((wpos.x + wpos.z) * 0.007 + vnoise(wpos.xz * 0.05) * 0.35) - 0.5);
	float vein = smoothstep(0.022, 0.0, diag) * (0.5 + 0.5 * vnoise(wpos.xz * 0.09));
	col += sheen * vein * vein_strength;

	ALBEDO = col;
	ROUGHNESS = roughness_val;
	METALLIC = metallic_val;
	SPECULAR = 0.35;
}
