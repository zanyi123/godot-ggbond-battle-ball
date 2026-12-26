shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque, fog_disabled;

// 蓝白星 · 昼面（2026-12-25 二次返修：Cubemap 方向采样）
// 用六面体纹理按球面方向直接采样，彻底去掉等距柱状 UV 在极点/经线处的楔形收缩与导数接缝。
uniform samplerCube albedo_cube : source_color, filter_linear_mipmap;
uniform samplerCube height_cube : filter_linear_mipmap;
uniform samplerCube cloud_cube : source_color, filter_linear_mipmap;
uniform samplerCube mask_cube : filter_linear_mipmap;

uniform vec3 sun_dir = vec3(-0.40, 0.70, 0.60);
uniform float cloud_rel_angle = 0.0;     // 云壳相对地表的绕 Y 角（rad），脚本每帧更新
uniform float cloud_drift = 0.0008;      // 云图绕 Y 缓慢漂移（rad/s，与云壳 shader 一致）
uniform float cloud_shadow_strength = 0.60;
uniform float relief_strength = 3.6;
uniform float ocean_glint = 0.90;
uniform float night_light_intensity = 0.85;
uniform float aurora_intensity = 0.32;
uniform vec3 atmo_color : source_color = vec3(0.38, 0.62, 1.0);
uniform vec3 atmo_sunset : source_color = vec3(1.0, 0.55, 0.30);
uniform vec3 night_color : source_color = vec3(0.006, 0.012, 0.028);

varying vec3 obj_dir;
varying vec3 w_normal;
varying vec3 w_pos;

vec3 rot_y(vec3 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}

void vertex() {
	vec3 d = normalize(VERTEX);
	obj_dir = d;
	w_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 d = normalize(obj_dir);

	vec3 albedo = texture(albedo_cube, d).rgb;
	vec4 masks = texture(mask_cube, d);
	float ocean = masks.r;
	float ice = masks.g;
	float lights = masks.a;

	// 云影：云壳相对旋转 + 经向漂移都通过连续旋转方向实现（无 UV 接缝）
	vec3 dc = rot_y(d, -cloud_rel_angle);
	dc = rot_y(dc, TIME * cloud_drift);
	float cloud_alpha = texture(cloud_cube, dc).a;

	// 高度扰动法线：沿球面切向采样 Cubemap 高度（不再用 UV 偏移）
	vec3 east = cross(d, vec3(0.0, 1.0, 0.0));
	if (dot(east, east) < 1e-5) {
		east = vec3(1.0, 0.0, 0.0);
	}
	east = normalize(east);
	vec3 north = normalize(cross(east, d));
	float eps = 0.0016;
	float hC = texture(height_cube, d).r;
	float hE = texture(height_cube, normalize(d + east * eps)).r;
	float hW = texture(height_cube, normalize(d - east * eps)).r;
	float hN = texture(height_cube, normalize(d + north * eps)).r;
	float hS = texture(height_cube, normalize(d - north * eps)).r;
	vec3 local_n = normalize(d + east * ((hW - hE) * relief_strength) + north * ((hS - hN) * relief_strength));
	vec3 N = normalize((MODEL_MATRIX * vec4(local_n, 0.0)).xyz);
	vec3 Nb = normalize(w_normal);
	vec3 L = normalize(sun_dir);
	// VIEW 是片元→相机的视空间向量；用 INV_VIEW_MATRIX 转回世界空间
	vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);

	float ndl_raw = dot(Nb, L);
	float ndl = dot(N, L);
	float day = smoothstep(-0.14, 0.34, ndl_raw);
	float diff = max(ndl, 0.0);
	float term = exp(-pow((ndl_raw - 0.03) / 0.17, 2.0));
	float grazing = pow(1.0 - clamp(dot(N, V), 0.0, 1.0), 3.0);

	vec3 sun_tint = mix(vec3(1.0, 0.96, 0.90), vec3(1.0, 0.56, 0.30), term * 0.82);
	float shadow = 1.0 - cloud_alpha * cloud_shadow_strength * smoothstep(0.0, 0.35, ndl_raw);
	vec3 day_col = albedo * (sun_tint * (0.10 + 1.18 * pow(diff, 0.82))) * shadow;
	// 晨昏薄气散射
	day_col += atmo_color * grazing * 0.30 * day;
	day_col += atmo_sunset * term * 0.10 * (1.0 - cloud_alpha * 0.45);

	// 海洋镜面：宽泛光 + 尖锐太阳光斑 + 方向空间微闪
	float ocean_m = ocean * (1.0 - ice);
	vec3 Hh = normalize(L + V);
	float nh = max(dot(N, Hh), 0.0);
	float ripple = 0.72 + 0.28 * sin(dot(d, vec3(310.0, 170.0, 230.0)) + TIME * 0.9)
		* sin(dot(d, vec3(-190.0, 370.0, 290.0)) - TIME * 0.55);
	float spec = pow(nh, 210.0) * 2.6 + pow(nh, 26.0) * 0.18;
	spec *= ocean_m * ripple * (1.0 - cloud_alpha * 0.85) * smoothstep(-0.02, 0.22, ndl_raw);
	day_col += vec3(1.0, 0.94, 0.82) * spec * ocean_glint;
	// 冰面柔光
	day_col += vec3(0.90, 0.96, 1.0) * pow(nh, 70.0) * 0.22 * ice * (1.0 - cloud_alpha * 0.7);

	// 夜面：深海暗蓝 + 稀疏暖色聚落微光 + 高纬源能微极光（全部方向空间，无极点/经线接缝）
	vec3 night_col = night_color + atmo_color * (grazing * 0.045 + 0.012);
	float city = lights * (1.0 - day) * (1.0 - cloud_alpha * 0.82);
	city *= 0.68 + 0.64 * (0.5 + 0.5 * sin(dot(d, vec3(1900.0, 1300.0, 1600.0)) + TIME * 0.05));
	night_col += vec3(1.0, 0.72, 0.38) * city * night_light_intensity;
	float wob = 0.82 + 0.034 * sin(d.x * 33.0 + TIME * 0.18) * cos(d.z * 29.0);
	float band = exp(-pow((abs(d.y) - wob) / 0.036, 2.0));
	float curtain = 0.55 + 0.45 * sin(d.x * 46.0 + d.z * 37.0 + TIME * 0.45 + sin(dot(d, vec3(19.0, 23.0, 17.0))) * 2.0);
	night_col += vec3(0.16, 0.95, 0.62) * band * (0.35 + 0.65 * curtain) * (1.0 - day) * (1.0 - cloud_alpha * 0.72) * aurora_intensity;

	vec3 color = day_col * day + night_col * (1.0 - day);
	// 大气边缘瑞利辉光
	color += atmo_color * grazing * 0.26;
	ALBEDO = max(color, vec3(0.0));
}
