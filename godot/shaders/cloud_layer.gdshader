shader_type spatial;
// 远景云层：一张大平片贴在 y=120/165，FBM 噪声 + 缓慢滚动，两层不同速度做视差。
// unshaded + fog_disabled：云在天上不该被地面雾吃色，也不该被太阳阴影切成块。
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

uniform float u_speed = 0.003;
uniform float u_opacity = 0.55;
uniform float u_tiling = 14.0;
uniform vec3 u_tint : source_color = vec3(1.0, 0.985, 0.96);
uniform vec3 u_shadow_tint : source_color = vec3(0.72, 0.76, 0.85);

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		v += amp * vnoise(p);
		p *= 2.03;
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 uv = UV * u_tiling + vec2(TIME * u_speed, TIME * u_speed * 0.65);
	float f = fbm(uv);
	float g = fbm(uv * 2.7 + 19.0);
	float mass = f * 0.78 + g * 0.34;
	float alpha = smoothstep(0.46, 0.80, mass) * u_opacity;
	// 云底偏灰、云顶偏亮，给一点体积感
	float lift = smoothstep(0.5, 0.95, f);
	ALBEDO = mix(u_shadow_tint, u_tint, lift);
	ALPHA = alpha;
}
