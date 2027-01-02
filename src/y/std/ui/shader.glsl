// The quads of ui_paint.y on a GPU: one instance per quad, no other state.
// Both stages are in this file; VERTEX or FRAGMENT is defined in front of it.
// Keep the formulas the same as ui_paint.y's shade_* functions.
// Direct3D compiles this file too, with HLSL defined and shader.hlsl around it.
#if !defined(HLSL) && !defined(METAL)
precision highp float;
precision highp int;
#endif

#ifdef GFX_UI
uniform vec4 u_data[1];
#define u_size (u_data[0].xy)
#define u_target (u_data[0].zw)
#define u_glyphs u_texture0
#define u_images u_texture1
#define u_external u_texture2
#endif

#ifdef VERTEX
#if !defined(HLSL) && !defined(METAL)
#ifdef GFX_UI
layout(location = 0) in vec2 a_corner;
layout(location = 1) in vec4 a_rect;
layout(location = 2) in vec4 a_clip;
layout(location = 3) in vec4 a_uv;
layout(location = 4) in vec4 a_c0;
layout(location = 5) in vec4 a_c1;
layout(location = 6) in vec4 a_bc;
layout(location = 7) in vec4 a_radii;
layout(location = 8) in vec2 a_kind;
layout(location = 9) in vec3 a_params;
#else
layout(location = 0) in vec4 a_rect;     // 26.6
layout(location = 1) in vec4 a_clip;
layout(location = 2) in vec4 a_uv;
layout(location = 3) in vec4 a_c0;
layout(location = 4) in vec4 a_c1;
layout(location = 5) in vec4 a_bc;
layout(location = 6) in vec4 a_radii;    // 26.6
layout(location = 7) in vec2 a_kind;     // border width 26.6, kind
layout(location = 8) in ivec2 a_p;
uniform ivec2 u_size;
#endif
flat out vec4 v_rect;
flat out vec4 v_uv;
flat out vec4 v_c0;
flat out vec4 v_c1;
flat out vec4 v_bc;
flat out vec4 v_radii;
flat out float v_bw;
flat out int v_kind;
flat out ivec2 v_p;
#endif

#ifdef METAL
vertex Varying ui_vertex(uint gl_VertexID [[vertex_id]], uint instance [[instance_id]],
    device const RawQuad *quads [[buffer(0)]], constant int2 &u_size [[buffer(1)]]) {
    RawQuad raw = quads[instance];
    Varying vary;
#else
void main() {
#endif
#ifdef GFX_UI
    ivec2 a_p = ivec2(int(a_params.x), int(uint(a_params.y) | (uint(a_params.z) << 16)));
#endif
    vec4 r = a_rect / 64.0;
    vec2 lo = r.xy, hi = r.xy + r.zw;
    int kind = int(a_kind.y);
    float e = float(a_p.x) / 64.0;
    if (kind == 1) { lo -= e; hi += e; }
    if (kind == 4) { vec2 a = min(lo, hi) - e * 0.5 - 1.0; hi = max(lo, hi) + e * 0.5 + 1.0; lo = a; }
    lo = max(floor(lo), a_clip.xy);
    hi = min(ceil(hi), a_clip.zw);
#ifdef GFX_UI
    vec2 at = a_corner;
#else
    vec2 at = vec2(gl_VertexID & 1, gl_VertexID >> 1);
#endif
    vec2 p = mix(lo, max(lo, hi), at);
    gl_Position = vec4(p.x / float(u_size.x) * 2.0 - 1.0, 1.0 - p.y / float(u_size.y) * 2.0, 0.0, 1.0);
    v_rect = r;
    v_uv = a_uv;
    v_c0 = a_c0;
    v_c1 = a_c1;
    v_bc = a_bc;
    v_radii = a_radii / 64.0;
    v_bw = a_kind.x / 64.0;
    v_kind = kind;
    v_p = a_p;
#ifdef METAL
    return vary;
#endif
}
#endif

#ifdef FRAGMENT
#if !defined(HLSL) && !defined(METAL)
flat in vec4 v_rect;
flat in vec4 v_uv;
flat in vec4 v_c0;
flat in vec4 v_c1;
flat in vec4 v_bc;
flat in vec4 v_radii;
flat in float v_bw;
flat in int v_kind;
flat in ivec2 v_p;
#ifndef GFX_UI
uniform ivec2 u_size;
#endif
uniform sampler2D u_glyphs;
uniform sampler2D u_images;
#ifdef GLES_UI
#ifndef GFX_UI
uniform ivec2 u_target;
#endif
uniform highp sampler2D u_external;
#endif
out vec4 color;
#endif

float cover(float d) { return clamp(0.5 - d, 0.0, 1.0); }

float round_box(vec2 p, vec2 h, float r) {
    vec2 q = abs(p) - h + r;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 over(vec4 c, float a) { return vec4(c.rgb * c.a, c.a) * a; }

#ifdef METAL
fragment float4 ui_fragment(Varying vary [[stage_in]],
    texture2d<float, access::read> u_glyphs [[texture(0)]],
    texture2d<float, access::read> u_images [[texture(1)]]) {
    float4 color;
    vec2 at = vary.position.xy;
#else
void main() {
    // the pixel centre, y down
#ifdef GLES_UI
    vec2 at = vec2(gl_FragCoord.x, float(u_target.y) - gl_FragCoord.y) * (vec2(u_size) / vec2(u_target));
#else
    vec2 at = vec2(gl_FragCoord.x, float(u_size.y) - gl_FragCoord.y);
#endif
#endif
    vec2 h = v_rect.zw * 0.5;
    vec2 p = at - v_rect.xy - h;
    if (v_kind == 2) {
        ivec2 t = ivec2(v_uv.xy) + ivec2(at - v_rect.xy);
#ifdef GFX_UI
        // Four consecutive coverage bytes per RGBA texel, top row first.
        ivec2 uv = ivec2(t.x / 4, textureSize(u_glyphs, 0).y - 1 - t.y);
        color = over(v_c0, texelFetch(u_glyphs, uv, 0)[t.x & 3]);
#else
        color = over(v_c0, texelFetch(u_glyphs, t, 0).r);
#endif
    } else if (v_kind == 0) {
        float r = p.y < 0.0 ? (p.x < 0.0 ? v_radii.x : v_radii.y) : (p.x < 0.0 ? v_radii.w : v_radii.z);
        float d = round_box(p, h, r);
        float t = clamp(v_p.y != 0 ? (at.x - v_rect.x) / v_rect.z : (at.y - v_rect.y) / v_rect.w, 0.0, 1.0);
        vec4 c = mix(v_c0, v_c1, t);
        float o = cover(d);
        float i = v_bw > 0.0 ? cover(d + v_bw) : o;
        color = over(c, i) + over(v_bc, o - i);
    } else if (v_kind == 1) {
        float e = float(v_p.x) / 64.0;
        float d = round_box(p, h, min(v_radii.x + 0.5 * e, min(h.x, h.y)));
        float s = 1.0 - smoothstep(-e, e, d);
        color = over(v_c0, s * s);
    } else if (v_kind == 3) {
        vec2 q = floor((at - v_rect.xy) * v_uv.zw / v_rect.zw);
        ivec2 uv = ivec2(v_uv.xy + q);
#ifdef GFX_UI
        uv.y = textureSize(u_images, 0).y - 1 - uv.y;
#endif
        vec4 c = texelFetch(u_images, uv, 0);
        color = c * v_c0.a * (v_radii.x > 0.0 ? cover(round_box(p, h, v_radii.x)) : 1.0);
#ifdef GLES_UI
    } else if (v_kind == 7) {
        vec2 uv = (at - v_rect.xy) / v_rect.zw;
        if (v_p.y != 0) uv.y = 1.0 - uv.y;
        float r = p.y < 0.0 ? (p.x < 0.0 ? v_radii.x : v_radii.y) : (p.x < 0.0 ? v_radii.w : v_radii.z);
        float a = r > 0.0 ? cover(round_box(p, h, r)) : 1.0;
        color = over(textureLod(u_external, uv, 0.0), v_c0.a * a);
#endif
    } else if (v_kind == 4) {
        vec2 ab = v_rect.zw;
        vec2 ap = at - v_rect.xy;
        float l2 = dot(ab, ab);
        float t = l2 > 0.0 ? clamp(dot(ap, ab) / l2, 0.0, 1.0) : 0.0;
        color = over(v_c0, cover(length(ap - ab * t) - float(v_p.x) / 128.0));
    } else if (v_kind == 5) {
        float w = float(v_p.x) / 64.0;
        float mid = h.x - w * 0.5;
        float l = length(p);
        float o = cover(abs(l - mid) - w * 0.5);
        int arc = v_p.y;
        int turn = (arc >> 16) & 0xffff;
        if (turn != 0xffff) {
            float a0 = float(arc & 0xffff) / 65536.0 * 6.283185307179586;
            float sw = float(turn) / 65536.0;
            float a1 = a0 + sw * 6.283185307179586;
            vec2 s0 = vec2(sin(a0), -cos(a0)), s1 = vec2(sin(a1), -cos(a1));
            float e0 = p.x * s0.y - p.y * s0.x;
            float e1 = p.y * s1.x - p.x * s1.y;
            float d = sw <= 0.5 ? max(e0, e1) : min(e0, e1);
            if (v_bw > 0.0) o *= cover(d);
            else if (d > 0.0) o = cover(min(length(p - s0 * mid), length(p - s1 * mid)) - w * 0.5);
        }
        color = over(v_c0, o);
    } else {
        float slope = float(v_p.y - v_p.x) / 64.0;
        float t = (at.x - v_rect.x) / v_rect.z;
        float edge = v_rect.y + float(v_p.x) / 64.0 + slope * t;
        float steep = sqrt(1.0 + slope * slope / (v_rect.z * v_rect.z));
        color = over(mix(v_c0, v_c1, clamp((at.y - v_rect.y) / v_rect.w, 0.0, 1.0)), cover((edge - at.y) / steep));
    }
#ifdef GFX_UI
    // gfx's source-over blend accepts straight input.
    if (color.a > 0.0) color.rgb /= color.a;
#endif
#ifdef METAL
    return color;
#endif
}
#endif
