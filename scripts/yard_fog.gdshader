shader_type canvas_item;
render_mode unshaded;

uniform sampler2D terrain : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D visible_mask : repeat_disable, filter_linear;
uniform sampler2D explored : repeat_disable, filter_linear;
uniform float blur_lod;
uniform float memory_brightness;
uniform float unknown_brightness;

// The sprite is below all actors and the HUD, so neither can bleed into fog.
float feather(sampler2D mask, vec2 uv, vec2 d) {
    vec2 mirror = vec2(d.x, -d.y);
    return 0.36 * texture(mask, uv).r + 0.16 * (
        texture(mask, uv + d).r + texture(mask, uv - d).r +
        texture(mask, uv + mirror).r + texture(mask, uv - mirror).r);
}

void fragment() {
    vec2 offset = TEXTURE_PIXEL_SIZE * 0.95;
    float clear_area = smoothstep(0.0, 1.0, feather(visible_mask, UV, offset));
    float known = feather(explored, UV, offset * 1.6);
    vec3 sharp = textureLod(terrain, SCREEN_UV, 0.0).rgb;
    vec3 blurred = textureLod(terrain, SCREEN_UV, blur_lod).rgb;
    vec3 distant = mix(blurred, vec3(dot(blurred, vec3(0.299, 0.587, 0.114))), 0.77);
    vec3 mist = distant * unknown_brightness + vec3(0.027, 0.046, 0.064);
    vec3 remembered = mix(sharp, distant, 0.28) * memory_brightness;
    COLOR = vec4(mix(mix(mist, remembered, known), sharp, clear_area), 1.0);
}
