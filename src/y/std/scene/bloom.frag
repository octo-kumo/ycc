#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D u_texture0;
uniform vec4 u_data[1]; // xy: zero for extraction, then horizontal and vertical steps
out vec4 color;

// Threshold before averaging so a small bright window survives reduction.
// Peak RGB admits saturated firelight; hidden color contributes nothing.
vec3 highlights(ivec2 size) {
    ivec2 origin = 4 * ivec2(gl_FragCoord.xy);
    vec3 sum = vec3(0.0);
    for (int y = 0; y < 4; ++y) {
        for (int x = 0; x < 4; ++x) {
            ivec2 at = min(origin + ivec2(x, y), size - 1);
            vec4 c = texelFetch(u_texture0, at, 0);
            float peak = max(c.r, max(c.g, c.b));
            sum += c.rgb * (c.a * smoothstep(0.76, 1.0, peak));
        }
    }
    return sum / 16.0;
}

// Nine-tap Gaussian (sigma 1.5) in five bilinear reads per axis.
vec3 blur(vec2 uv, vec2 stepUV) {
    vec2 a = 1.339 * stepUV, b = 3.174 * stepUV;
    return 0.26656 * texture(u_texture0, uv).rgb
         + 0.32300 * (texture(u_texture0, uv - a).rgb + texture(u_texture0, uv + a).rgb)
         + 0.04372 * (texture(u_texture0, uv - b).rgb + texture(u_texture0, uv + b).rgb);
}

void main() {
    ivec2 size = textureSize(u_texture0, 0);
    vec2 axis = u_data[0].xy;
    if (axis == vec2(0.0)) color = vec4(highlights(size), 1.0);
    else color = vec4(blur(gl_FragCoord.xy / vec2(size), axis / vec2(size)), 1.0);
}
