#version 300 es
precision highp float;

#ifdef PREPARE_DISKS
layout(location = 0) in vec2 corner;
uniform vec4 u_data[2];
void main() {
    gl_Position = vec4((corner + 1.) * u_data[0].w - 1., 0., 1.);
}
#elif defined(REDUCE_EMISSION)
layout(location = 0) in vec2 corner;
uniform vec4 u_data[1];

void main() {
    // Rasterize just the selected column of a one-pixel-high target.
    float x = (u_data[0].x + corner.x) * u_data[0].y - 1.0;
    gl_Position = vec4(x, corner.y, 0.0, 1.0);
}
#else
invariant gl_Position;
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec2 uv;
#ifdef VERTEX_COLORS
layout(location = 3) in vec4 paint;
#endif
#ifdef INSTANCED
#ifdef VERTEX_COLORS
layout(location = 4) in vec4 rowX;
layout(location = 5) in vec4 rowY;
layout(location = 6) in vec4 rowZ;
layout(location = 7) in vec4 tint;
#else
layout(location = 3) in vec4 rowX;
layout(location = 4) in vec4 rowY;
layout(location = 5) in vec4 rowZ;
layout(location = 6) in vec4 tint;
#endif
#ifndef DEPTH_ONLY
flat out vec4 instanceColor;
#endif
#endif
#ifdef DEPTH_ONLY
uniform vec4 u_data[9];
#else
#ifdef REFLECTIVE
uniform vec4 u_data[18];
#elif defined(OUTDOOR)
uniform vec4 u_data[44];
#else
uniform vec4 u_data[224];
#endif
#ifndef OUTDOOR
out vec3 surface;
#endif
out vec3 worldNormal;
out vec2 st;
#ifdef VERTEX_COLORS
out vec4 vertexColor;
#endif

// Convert before interpolation. Unlit surfaces multiply in display RGB.
vec4 surfaceTint(vec4 c) {
    if (u_data[9].w == 0.0) {
        c.rgb = mix(pow((c.rgb + 0.055) / 1.055, vec3(2.4)),
                    c.rgb / 12.92, lessThanEqual(c.rgb, vec3(0.04045)));
    }
    return c;
}
#endif

void main() {
    mat4 vp = mat4(u_data[0], u_data[1], u_data[2], u_data[3]);
    mat4 model = mat4(u_data[4], u_data[5], u_data[6], vec4(u_data[7].xyz, 1.0));
    vec4 local = vec4(position, 1.0);
    vec3 n = normal;
#ifdef INSTANCED
#ifdef ORDERED_FADE
    // Below the first Bayer threshold no sample can survive. Only clip
    // the eye draw: the complete silhouette still casts and reflects.
    if (tint.a * 16.0 < 0.5) {
        gl_Position = vec4(0., 0., 2., 1.);
        return;
    }
#endif
    local.xyz = vec3(dot(rowX, local), dot(rowY, local), dot(rowZ, local));
#ifdef DEPTH_ONLY
    vec2 wind = u_data[8].xy;
#else
    vec2 wind = vec2(u_data[14].w, u_data[15].w);
    // Rows in the stream become columns of the transpose. Normalize only
    // after applying the outer node's inverse transpose as well.
    mat3 rows = mat3(rowX.xyz, rowY.xyz, rowZ.xyz);
    if (determinant(rows) != 0.0) n = inverse(rows) * n;
    instanceColor = surfaceTint(tint);
#endif
    // Identical displacement in the light and color passes. UV.y = 0
    // anchors stems, and the phase includes the world-space node origin.
    if (wind.x != 0.0) {
        float phase = wind.y + dot((mat3(model) * local.xyz).xz, vec2(0.52, 0.31));
        local.xz += wind.x * clamp(uv.y, 0.0, 1.0) * vec2(sin(phase), 0.45 * cos(phase));
    }
#endif
    vec4 relative = model * local;
#ifndef DEPTH_ONLY
#ifndef OUTDOOR
    surface = relative.xyz;
#endif
    worldNormal = normalize(n * mat3(u_data[13].xyz, u_data[14].xyz, u_data[15].xyz));
    st = uv;
#ifdef VERTEX_COLORS
    vertexColor = surfaceTint(paint);
#endif
#endif
    gl_Position = vp * relative;
}
#endif
