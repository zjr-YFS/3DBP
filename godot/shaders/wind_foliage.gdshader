shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// 3DBP 植被风：草地/杂草/花/树叶共用。
// 顶点在模型空间，本地 Y 从 0（根部）到 tip_height（叶尖）：
//   h = clamp(VERTEX.y / tip_height) → 根部不动，越靠叶尖摆得越多。
// 位移按「世界米」算：local_disp = transpose(M)·d/S²，M 含节点缩放 S，
// 所以同一片草地不管实例被放大还是缩小，摆幅都是同一物理尺寸，不会大风大浪。

uniform vec4 albedo : source_color = vec4(0.19, 0.35, 0.10, 1.0);
uniform sampler2D detail_noise : filter_linear, repeat_enable;
uniform float noise_scale = 0.55;      // 世界空间色差尺度
uniform float detail_strength = 0.16;  // 明暗起伏强度
// 整体亮度增益：原 StandardMaterial3D 用噪声贴图直接乘 albedo（均值 ~0.85），这里等效对齐
uniform float albedo_gain = 0.80;
uniform float roughness_v = 0.86;
uniform float specular_v = 0.25;

uniform float tip_height = 0.22;       // 本地空间的叶尖高度
uniform float sway_meters = 0.11;      // 叶尖在世界空间的横向位移（米）
uniform float flutter_meters = 0.02;   // 高频抖动（草叶细碎晃动）
uniform float wind_speed = 1.0;        // 时间倍率
uniform vec3 wind_dir = vec3(0.85, 0.0, 0.53);
uniform float gust_amount = 0.55;      // 阵风比例：0=均匀微风，1=一波一波
uniform float bend_drop = 0.25;        // 弯曲时下沉比例（真草是被压弯，不是平移）

uniform float rim_amount = 0.08;        // 逆光边缘光（替代原 StandardMaterial3D 的 rim/backlight）
uniform vec3 rim_color : source_color = vec3(0.55, 0.78, 0.36);
uniform float emit_amount = 0.0;       // 花色自发光（原花朵材质的 emission）

varying vec3 v_world;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world = wp;

	float h = clamp(VERTEX.y / max(tip_height, 0.0001), 0.0, 1.0);
	h = pow(h, 1.35);
	if (h > 0.002) {
		float t = TIME * wind_speed;
		mat3 m3 = mat3(MODEL_MATRIX);
		float s = max(length(MODEL_MATRIX[0].xyz), 0.001);

		// 阵风：相位随世界位置移动 → 风从场地一头扫到另一头，成片倒伏
		float phase = dot(wp.xz, vec2(0.42, 0.31)) - t * 1.35;
		float gust = 1.0 - gust_amount
			+ gust_amount * (0.5 + 0.5 * sin(t * 0.55 + dot(wp.xz, vec2(0.055, 0.041))));
		float w = sin(phase) * 0.72 + sin(phase * 2.37 + 1.7) * 0.28;

		vec3 d = wind_dir * (w * sway_meters * gust * h);
		// 侧向高频抖：草叶各自的细碎晃动
		vec3 side = vec3(wind_dir.z, 0.0, -wind_dir.x);
		d += side * (sin(t * 5.3 + wp.x * 2.7 + wp.z * 2.1) * flutter_meters * h);
		// 被压弯：越摆越高时整体略下沉
		d.y -= abs(w) * sway_meters * bend_drop * h;

		VERTEX += (transpose(m3) * d) / (s * s);
	}
}

void fragment() {
	vec3 n = texture(detail_noise, v_world.xz * noise_scale).rgb;
	float k = mix(1.0 - detail_strength, 1.0 + detail_strength, n.g);
	vec3 base = albedo.rgb * k * albedo_gain;

	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.2);
	ALBEDO = base;
	ROUGHNESS = roughness_v;
	SPECULAR = specular_v;
	EMISSION = rim_color * (fres * rim_amount) + base * emit_amount;
}
