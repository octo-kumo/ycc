// Mix integer coordinates, not large floating products. The top 24 bits
// are exactly representable on the host and in highp shader arithmetic.
vec4 latticeValues(uvec4 h) {
    h ^= h >> 16;
    h *= 0x7feb352du;
    h ^= h >> 15;
    h *= 0x846ca68bu;
    return vec4((h ^ (h >> 16)) >> 8) * (1. / 16777216.);
}
vec4 sceneLattice(vec2 p) {
    uvec2 i = uvec2(ivec2(floor(p)));
#if defined(CLOUD_TABLE) && !defined(INSTANCED)
    // Beside the cloud seeds: the central 256² cells of the ordinary
    // lattice. Do not wrap the field. Nearby fragments of large surfaces
    // reuse all four values; tiny scattered instances favour arithmetic.
    uvec2 entry = i + 128u;
    if (max(entry.x,entry.y) < 256u) return texelFetch(u_texture0, ivec2(entry) + ivec2(256,0), 0);
#endif
    const uint a = 0x9e3779b9u, b = 0x6a09e667u;
    return latticeValues(i.x*a + i.y*b + uvec4(0u, a, b, a+b));
}

// Wrap the four corners independently, including neighbours at 255.
// Use a different seed so the clouds aren't correlated with terrain.
vec4 cloudCorners(uvec2 a) {
    uvec4 x = (a.x + uvec4(0u,1u,0u,1u)) & 255u;
    uvec4 y = (a.y + uvec4(0u,0u,1u,1u)) & 255u;
    return latticeValues(x*0x9e3779b9u + y*0x6a09e667u + 0x85ebca6bu);
}
