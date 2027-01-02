#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D u_texture0;
uniform highp sampler2D u_texture1;
uniform highp sampler2D u_texture2; // full-resolution eye depth
uniform highp sampler2D u_texture3; // half-resolution contact and shaft terms
uniform highp sampler2D u_texture4; // exposure meter
// AA, vignette, saturation, contrast; bloom, focus distance, sharp range,
// blur radius at infinity in pixels; near, far, contact strength and radius;
// exposed shaft colour, presence of half-resolution terms.
uniform vec4 u_data[5];
out vec4 color;

#ifdef OPAQUE_IMAGE
// Transparent layers have already composited over opaque RGB. A
// constant alpha removes the fourth component from edge comparisons.
vec4 premultiply(vec4 c) { return vec4(c.rgb, 1.0); }
#else
vec4 premultiply(vec4 c) { return vec4(c.rgb * c.a, c.a); }
#endif

// Estimate missing coverage on *this* side of an edge. In coordinates
// relative to the center color, across is the step to the adjacent pixel.
// Project both tangent neighbors onto that step: if neither turns toward
// the other side, this is a straight boundary and gets no softening. Give
// a longer stair more coverage than a one-pixel riser or fine detail.
// Keep both projections: the larger one weights the corner, while the
// smaller tells us whether the dominant edge continues on both sides.
vec2 runs(vec4 across, vec4 l, vec4 r, vec4 farL, vec4 farR) {
    return vec2(dot(farL - l, across), dot(farR - r, across));
}

vec4 resolve(vec4 center, vec2 uv, vec2 texel) {
    vec4 c = premultiply(center);
    vec2 x = vec2(texel.x, 0.0), y = vec2(0.0, texel.y);
    vec4 n = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2( 0, 1))) - c;
    vec4 s = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2( 0,-1))) - c;
    vec4 e = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2( 1, 0))) - c;
    vec4 w = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2(-1, 0))) - c;
    vec4 energies = vec4(dot(n,n), dot(s,s), dot(e,e), dot(w,w));
    float peak = max(max(energies.x, energies.y), max(energies.z, energies.w));
    if (peak < 0.00085) return center;

    vec4 ne = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2( 1, 1))) - c;
    vec4 nw = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2(-1, 1))) - c;
    vec4 se = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2( 1,-1))) - c;
    vec4 sw = premultiply(textureLodOffset(u_texture0, uv, 0.0, ivec2(-1,-1))) - c;
    vec2 rn = runs(n, w, e, nw, ne), rs = runs(s, w, e, sw, se);
    vec2 re = runs(e, s, n, se, ne), rw = runs(w, s, n, sw, nw);
    vec4 left = vec4(rn.x, rs.x, re.x, rw.x), right = vec4(rn.y, rs.y, re.y, rw.y);
    // Only four distinct turns: each adjacent pair serves both sides.
    float neTurn = dot(n,e), nwTurn = dot(n,w), seTurn = dot(s,e), swTurn = dot(s,w);
    vec4 turn = vec4(max(neTurn,nwTurn), max(seTurn,swTurn), max(neTurn,seTurn), max(nwTurn,swTurn));
    vec4 scale = 1. / max(energies, vec4(.0001));
    vec4 weights = smoothstep(.12 * peak, .65 * peak, energies) * clamp(turn * scale, 0., 1.)
                 * (.09 + .22 * clamp(max(left, right) * scale, 0., 1.));
    // Continue along the dominant edge beyond the immediate corner.
    // Require a coherent boundary through the inner three pixels:
    // neither texture details nor a straight one-pixel line should bleed.
    vec4 side = vec4(equal(energies, vec4(peak)));
    float span = dot(side, min(left, right)) / peak;
    if (dot(side, vec4(1.)) == 1. && span > .5) {
        vec2 axis = side.x + side.y > 0. ? x : y;
        vec4 stepColor = side.x > 0. ? n : (side.y > 0. ? s : (side.z > 0. ? e : w));
        vec4 l2 = premultiply(textureLod(u_texture0, uv - 2.*axis, 0.)) - c;
        vec4 r2 = premultiply(textureLod(u_texture0, uv + 2.*axis, 0.)) - c;
        vec4 l3 = premultiply(textureLod(u_texture0, uv - 3.*axis, 0.)) - c;
        vec4 r3 = premultiply(textureLod(u_texture0, uv + 3.*axis, 0.)) - c;
        vec2 inner = vec2(dot(l2,stepColor),dot(r2,stepColor)) / peak;
        vec2 extra = vec2(dot(l3,stepColor),dot(r3,stepColor)) / peak;
        vec2 area = .14*smoothstep(.45,.95,inner) + .095*smoothstep(.45,.95,extra);
        // A turn on the opposite side means this is a short run,
        // not a shallow edge. Its centre needs no additional coverage.
        vec2 across = (side.x-side.y)*y + (side.z-side.w)*x;
        vec2 farEnd = uv + across + (area.x > area.y ? 3. : -3.)*axis;
        vec4 sampleEnd = premultiply(textureLod(u_texture0, farEnd, 0.)) - c;
        float run = smoothstep(.5,.95, dot(sampleEnd,stepColor)/peak);
        run *= 1. - smoothstep(.15,.75,min(extra.x,extra.y));
        weights += side * (abs(area.x-area.y) * run * smoothstep(.5,.95,span));
    }
    // Isolated subpixel highlights and holes (including ordered fades)
    // have four unlike neighbours. Straight strokes still stay sharp.
    float least = min(min(energies.x, energies.y), min(energies.z, energies.w));
    float isolated = smoothstep(.22,.78, least/peak);
    float total = dot(weights, vec4(1.));
    weights = mix(weights * (.4 / max(.4, total)), vec4(.13), isolated);
    weights *= smoothstep(.00085, .006, peak);
    c += mat4(n, s, e, w) * weights;
    return c.a > 0.0 ? vec4(c.rgb / c.a, c.a) : center;
}

float eyeDepth(float d) {
    return u_data[2].x / ((1.0 - d) + d * (u_data[2].x / u_data[2].y));
}

float distanceAt(ivec2 pixel) {
    return eyeDepth(texelFetch(u_texture2, pixel, 0).r);
}

// Bilateral reconstruction: don't project a tree's dark base up onto a
// moving soldier. Sun scattering varies more slowly than contact shadows.
vec2 atmosphere(ivec2 pixel, float z) {
    ivec2 size = textureSize(u_texture3, 0);
    vec2 terms = vec2(0.0), total = vec2(0.0);
    vec2 span = vec2(max(.003 * z, .15 * u_data[2].w), .045 * z);
    vec2 scale = 1. / (span * span);
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            ivec2 cell = clamp((pixel >> 1) + ivec2(x, y), ivec2(0), size - 1);
            vec2 delta = vec2(cell * 2 - pixel);
            float weight = max(0.0, 1.0 - .087 * dot(delta, delta));
            float difference = distanceAt(cell * 2) - z;
            vec2 w = weight / (1.0 + difference * difference * scale);
            terms += texelFetch(u_texture3, cell, 0).rg * w;
            total += w;
        }
    }
    return terms / max(vec2(.15), total);
}

// Thin-lens falloff with an optional band of sharp depth. Reject nearer
// silhouettes when gathering background colour and ignore hidden RGB.
vec3 lensBlur(vec4 c, vec2 uv, vec2 texel, float z) {
    float distance = max(0.0, abs(z - u_data[1].y) - u_data[1].z);
    float radius = min(10.0, u_data[1].w * distance / z);
    if (radius < .55) return c.rgb;
    vec2 dir = vec2(.6, .8);
    vec4 sum = premultiply(c);
    for (int i = 0; i < 16; ++i) {
        float f = (float(i) + .5) / 16.0;
        vec2 point = uv + dir * (radius * sqrt(f)) * texel;
        // Both nearest samplers clamp the same tap to the viewport.
        float depth = eyeDepth(textureLod(u_texture2, point, 0.).r);
        float cover = 1.0 - smoothstep(.018 * z, .065 * z, z - depth);
        sum += premultiply(textureLod(u_texture0, point, 0.)) * (cover * (1.0 - .75 * f));
        dir = mat2(-.737369, .675490, -.675490, -.737369) * dir;
    }
    return mix(c.rgb, sum.rgb / max(sum.a, 1e-6), smoothstep(.55, 1.5, radius));
}

void main() {
    vec2 texel = 1.0 / vec2(textureSize(u_texture0, 0));
    vec2 uv = gl_FragCoord.xy * texel;
    vec4 c = texture(u_texture0, uv);
#ifdef OPAQUE_IMAGE
    c.a = 1.0;
#endif
    vec4 settings = u_data[0];
    if (settings.x > 0.0) c = resolve(c, uv, texel);
    if ((u_data[1].w > 0.0 || u_data[3].w > 0.0) && c.a > 0.0) {
        ivec2 pixel = ivec2(gl_FragCoord.xy);
        float z = distanceAt(pixel);
        if (u_data[1].w > 0.0) c.rgb = lensBlur(c, uv, texel, z);
        if (u_data[3].w > 0.0) {
            vec2 terms = atmosphere(pixel, z);
            c.rgb *= 1.0 - terms.x * u_data[2].z * vec3(1.0, .96, .87);
            c.rgb += (1.0 - c.rgb) * terms.y * u_data[3].rgb;
        }
    }
    if (u_data[1].x > 0.0 && c.a > 0.0) {
        // Screen the halo into the sharp image before grading. The last
        // 4x4 tile can extend past the viewport; don't stretch it to fit.
        vec2 size = 4.0 * vec2(textureSize(u_texture1, 0));
        vec3 halo = textureLod(u_texture1, gl_FragCoord.xy / size, 0.0).rgb;
        c.rgb += (1.0 - c.rgb) * halo * (0.55 * u_data[1].x);
    }
    if (u_data[4].x > 0. && c.a > 0.) {
        // Adjust the midtones of the already film-mapped image. A
        // rational shoulder protects highlights instead of clipping them.
        vec2 meter = texelFetch(u_texture4, ivec2(0), 0).rg;
        float stops = 2.*(meter.x + meter.y/255.) - 1.;
        float gain = exp2(stops * u_data[4].x);
        c.rgb = c.rgb * gain / (1. + c.rgb * (gain - 1.));
    }
    float gray = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    vec3 graded = (mix(vec3(gray), c.rgb, settings.z) - 0.5) * settings.w + 0.5;
    vec2 p = uv * 2.0 - 1.0;
    float radius2 = 0.5 * dot(p, p);
    color = vec4(graded * (1.0 - settings.y * radius2 * radius2), c.a);
}
