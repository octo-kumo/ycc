// Periodic value noise. Wrap lattice coordinates as well as the CPU
// origin so crossing a period with a rebased camera cannot move a shadow.
float cloudLayer(vec2 p) {
#ifdef CLOUD_TABLE
    vec4 corners = texelFetch(u_texture0, ivec2(floor(p)) & 255, 0);
#else
    vec4 corners = cloudCorners(uvec2(ivec2(floor(p))));
#endif
    vec2 f = fract(p);
    f = f*f*(3.-2.*f);
    vec2 rows = mix(corners.xz, corners.yw, f.x);
    return mix(rows.x, rows.y, f.y);
}
float cloudCover(vec3 point, vec4 x, vec4 z, vec4 origin) {
    vec2 at = vec2(dot(x.xyz, point), dot(z.xyz, point));
    vec2 p = at + vec2(x.w,z.w);
    // Bend the lattice without breaking its 256-cell repeat.
    p += .36*sin(p.yx * vec2(34., 27.) * (6.28318531 / 256.));
    float body = .74*cloudLayer(p) + .26*cloudLayer(3.*p+1.7);
    float cover = smoothstep(.43, .69, body);
    return clamp(cloudFront(origin.xy + at*origin.z, origin.w, cover), 0., 1.);
}
float cloudLight(vec3 point, vec4 x, vec4 z, vec4 origin, float strength) {
    if (strength <= 0.) return 1.;
    return 1. - strength*cloudCover(point,x,z,origin);
}
