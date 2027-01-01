shader_type spatial;
// 电视屏幕：直接贴 SubViewport（镜像画面）或 OBS 帧流纹理，unshaded + 轻微扫描线/暗角，
// 让它看起来像一块真的 LCD，而不是一张贴图。
render_mode unshaded, cull_disabled;

uniform sampler2D screen_tex : source_color, filter_linear, repeat_disable;
uniform float u_live = 0.0;
uniform float u_brightness = 1.28;
uniform float u_scanline = 0.045;

void fragment() {
	vec2 uv = UV;
	vec3 c = texture(screen_tex, uv).rgb;
	float scan = 1.0 - u_scanline * (0.5 + 0.5 * sin(uv.y * 820.0));
	float vig = smoothstep(0.0, 0.06, uv.x) * smoothstep(1.0, 0.94, uv.x)
		* smoothstep(0.0, 0.06, uv.y) * smoothstep(1.0, 0.94, uv.y);
	vec3 col = c * scan * mix(0.55, 1.0, vig) * u_brightness;
	// OBS 帧流时给一点点冷色偏移，区分"直播源"
	col *= mix(vec3(1.0), vec3(0.97, 0.99, 1.04), u_live);
	ALBEDO = col;
	EMISSION = col * 0.45;
}
