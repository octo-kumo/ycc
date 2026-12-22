// What stands around shader.glsl to make it HLSL: the types and functions that have
// other names, and the inputs and outputs. The line of @s is where that file goes.
#define HLSL
#define vec2 float2
#define vec4 float4
#define ivec2 int2
#define mix lerp
#define texelFetch(map, at, level) map.Load(int3(at, level))
#define main shade
cbuffer Frame : register(b0) { int2 u_size; int2 u_spare; };
static float4 v_rect, v_uv, v_c0, v_c1, v_bc, v_radii;
static float v_bw;
static int v_kind;
static int2 v_p;
struct Quad {
    float4 at : SV_Position;
    nointerpolation float4 rect : B0;
    nointerpolation float4 uv : B1;
    nointerpolation float4 c0 : B2;
    nointerpolation float4 c1 : B3;
    nointerpolation float4 bc : B4;
    nointerpolation float4 radii : B5;
    nointerpolation float bw : B6;
    nointerpolation int kind : B7;
    nointerpolation int2 p : B8;
};
#ifdef VERTEX
static float4 a_rect, a_clip, a_uv, a_c0, a_c1, a_bc, a_radii, gl_Position;
static float2 a_kind;
static int2 a_p;
static int gl_VertexID;
#else
Texture2D<float4> u_glyphs : register(t0);
Texture2D<float4> u_images : register(t1);
static float4 gl_FragCoord, color;
#endif
@@@@@@@@
#ifdef VERTEX
Quad vertex(int4 rect : A0, int4 clip : A1, uint4 uv : A2, float4 c0 : A3, float4 c1 : A4, float4 bc : A5,
        uint4 radii : A6, uint2 kind : A7, int2 p : A8, uint id : SV_VertexID) {
    a_rect = rect; a_clip = clip; a_uv = uv; a_c0 = c0; a_c1 = c1; a_bc = bc; a_radii = radii; a_kind = kind; a_p = p;
    gl_VertexID = int(id);
    shade();
    Quad q;
    q.at = gl_Position;
    q.rect = v_rect; q.uv = v_uv; q.c0 = v_c0; q.c1 = v_c1; q.bc = v_bc; q.radii = v_radii; q.bw = v_bw; q.kind = v_kind; q.p = v_p;
    return q;
}
#else
float4 pixel(Quad q) : SV_Target {
    v_rect = q.rect; v_uv = q.uv; v_c0 = q.c0; v_c1 = q.c1; v_bc = q.bc; v_radii = q.radii; v_bw = q.bw; v_kind = q.kind; v_p = q.p;
    // OpenGL counts rows from the bottom
    gl_FragCoord = float4(q.at.x, float(u_size.y) - q.at.y, 0.0, 1.0);
    shade();
    return color;
}
#endif
