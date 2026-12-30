// AppKit prepends this interface to shader.glsl. Read the same packed 64-byte
// instances as the ES, WebGL, D3D and CPU paths; no per-vertex CPU conversion.
#include <metal_stdlib>
using namespace metal;
struct RawQuad {
    int4 rect;
    short4 clip;
    ushort4 uv;
    uchar4 c0, c1, border;
    packed_ushort4 radii;
    ushort2 kind;
    int2 param;
};
static_assert(sizeof(RawQuad) == 64, "ui_paint.Quad layout");
struct Varying {
    float4 position [[position]];
    float4 rect [[flat]];
    float4 uv [[flat]];
    float4 c0 [[flat]];
    float4 c1 [[flat]];
    float4 border [[flat]];
    float4 radii [[flat]];
    float bw [[flat]];
    int kind [[flat]];
    int2 param [[flat]];
};
#define METAL
#define VERTEX
#define FRAGMENT
#define vec2 float2
#define vec4 float4
#define ivec2 int2
#define texelFetch(map, at, level) map.read(uint2(at), level)
#define gl_Position vary.position
#define a_rect float4(raw.rect)
#define a_clip float4(raw.clip)
#define a_uv float4(raw.uv)
#define a_c0 (float4(raw.c0) / 255.0f)
#define a_c1 (float4(raw.c1) / 255.0f)
#define a_bc (float4(raw.border) / 255.0f)
#define a_radii float4(ushort4(raw.radii))
#define a_kind float2(raw.kind)
#define a_p raw.param
#define v_rect vary.rect
#define v_uv vary.uv
#define v_c0 vary.c0
#define v_c1 vary.c1
#define v_bc vary.border
#define v_radii vary.radii
#define v_bw vary.bw
#define v_kind vary.kind
#define v_p vary.param
