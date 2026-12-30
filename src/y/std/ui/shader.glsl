// The quads of ui_paint.y on a GPU: one instance per quad, no other state.
// Both stages are in this file; VERTEX or FRAGMENT is defined in front of it.
// Keep the formulas the same as ui_paint.y's shade_* functions.
// Direct3D compiles this file too, with HLSL defined and shader.hlsl around it.
#if !defined(HLSL) && !defined(METAL)
precision highp float;
precision highp int;
#endif

#ifdef VERTEX
#if !defined(HLSL) && !defined(METAL)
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
    vec4 r = a_rect / 64.0;
    vec2 lo = r.xy, hi = r.xy + r.zw;
    int kind = int(a_kind.y);
    float e = float(a_p.x) / 64.0;
    if (kind == 1) { lo -= e; hi += e; }
    if (kind == 4) { vec2 a = min(lo, hi) - e * 0.5 - 1.0; hi = max(lo, hi) + e * 0.5 + 1.0; lo = a; }
    lo = max(floor(lo), a_clip.xy);
    hi = min(ceil(hi), a_clip.zw);
    vec2 at = vec2(gl_VertexID & 1, gl_VertexID >> 1);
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
uniform ivec2 u_size;
uniform sampler2D u_glyphs;
uniform sampler2D u_images;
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
    vec2 at = vec2(gl_FragCoord.x, float(u_size.y) - gl_FragCoord.y);
#endif
    vec2 h = v_rect.zw * 0.5;
    vec2 p = at - v_rect.xy - h;
    if (v_kind == 2) {
        ivec2 t = ivec2(v_uv.xy) + ivec2(at - v_rect.xy);
        color = over(v_c0, texelFetch(u_glyphs, t, 0).r);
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
        vec4 c = texelFetch(u_images, ivec2(v_uv.xy + q), 0);
        color = c * v_c0.a * (v_radii.x > 0.0 ? cover(round_box(p, h, v_radii.x)) : 1.0);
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
#ifdef METAL
    return color;
#endif
}
#endif
