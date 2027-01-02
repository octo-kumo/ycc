#version 300 es
precision highp float;
precision highp int;
out vec4 color;

#ifdef CLOUD_TABLE
uniform highp sampler2D u_texture0;
#endif
// LATTICE_FUNCTION
vec3 displayRGB(vec3 radiance, float exposure) {
    // Filmic shoulder followed by the sRGB transfer. Never used for transport.
    vec3 x = clamp(radiance * exposure, 0.0, 1000.0);
    vec3 c = clamp(x * (2.51*x + 0.03) / (x * (2.43*x + 0.59) + 0.14), 0.0, 1.0);
    return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, 12.92 * c, lessThanEqual(c, vec3(0.0031308)));
}

// Inverse of shadow.frag. The folded octahedron has integer components
// in [-63, 63]. Expand to a unit vector only for occupied sources.
uint sourceBits(vec4 texel) {
    uvec4 rgba = uvec4(texel * 255. + .5);
    return rgba.x | (rgba.y << 8) | (rgba.z << 16) | (rgba.w << 24);
}
vec3 sourceAxis(uint bits) {
    vec2 p = vec2(uvec2(bits >> 18, bits >> 25) & 127u) - 63.;
    vec3 axis = vec3(p, 63. - abs(p.x) - abs(p.y));
    float t = max(-axis.z, 0.);
    axis.xy += mix(vec2(t), vec2(-t), greaterThanEqual(p, vec2(0.)));
    return axis;
}
vec3 sourceRGB(uint bits) {
    vec3 v = vec3(uvec3(bits, bits >> 6, bits >> 12) & 63u) / 64.;
    v *= v;
    return v / (1. - v);
}

#ifdef PREPARE_CLOUDS
void main() {
    if (gl_FragCoord.x < 256.) color = cloudCorners(uvec2(gl_FragCoord.xy));
    else color = sceneLattice(gl_FragCoord.xy - vec2(384.,128.));
}
#elif defined(PREPARE_DISKS)
// Two full-precision texels per disk. Fetching the first gives both
// the normal and depth needed for rejection. A zero normal never passes.
uniform highp sampler2D u_texture0;
uniform highp sampler2D u_texture1;
uniform vec4 u_data[2];

// For a plane receiver and fixed source, P.delta = signed source
// height, where P is the plane normal. Eliminate delta.z in the
// outgoing cosine (P.z > 0). Its numerator is now affine in xy, so
// its minimum over the entire receiver cell is exact at one corner.
// Only cull strictly back-facing sources; leave numerical slack in
// lattice units. A flat surface never reflects back onto itself.
int planeTaps(ivec2 tap, float width) {
    vec3 p = u_data[1].xyz;
    float pitch = u_data[0].z;
    int keep = 0;
    for (int i = 0; i < 16; ++i) {
        ivec2 k = ivec2(i & 3, i >> 2) - 1;
        ivec2 src = tap + k * int(pitch);
        uint bits = sourceBits(texelFetch(u_texture0, src, 0));
        if ((bits >> 18) == 16383u || (bits & 262143u) == 0u) continue;
        vec3 n = sourceAxis(bits) / 63.;
        float depth = texelFetch(u_texture1, src, 0).r;
        vec3 at = vec3((vec2(src) + .5) / width - .5, 1. - 2.*depth);
        float h = (dot(p, at) + u_data[1].w) * width / pitch;
        vec2 slope = n.xy * p.z - n.z * p.xy;
        float lower = dot(slope, vec2(k) - .5) - .5*(abs(slope.x) + abs(slope.y)) + h*n.z;
        if (lower <= .025) keep |= 1 << i;
    }
    return keep;
}
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 tap = ivec2(u_data[0].xy) + (ivec2(pixel.x / 2, pixel.y) - 2) * int(u_data[0].z);
    color = vec4(0.);
    ivec2 size = textureSize(u_texture0, 0);
    if (any(lessThan(tap,ivec2(0))) || any(greaterThanEqual(tap, size))) return;
    uint bits = sourceBits(texelFetch(u_texture0, tap, 0));
    if ((bits & 262143u) == 0u) return;
    if ((pixel.x & 1) == 0) {
        vec3 axis = (bits >> 18) == 16383u ? u_data[1].xyz : normalize(sourceAxis(bits));
        color = vec4(axis, texelFetch(u_texture1, tap, 0).r);
    } else {
        ivec2 room = min(tap, size - 1 - tap);
        float border = smoothstep(0., u_data[0].z, float(min(room.x, room.y)) + .5);
        // Reuse the fade only where it is exactly one. The complete 4x4
        // stencil must also fit inside the map. All 16 bits fit in a float.
        if (u_data[1].z > 0. && min(room.x, room.y) >= 2 * int(u_data[0].z)) {
            border = -float(planeTaps(tap, float(size.x)) + 1);
        }
        color = vec4(sourceRGB(bits), border);
    }
}
#elif defined(DEPTH_ONLY)
void main() {
    color = vec4(0.0);
}
#elif defined(SKY_PASS)
uniform vec4 u_data[6];
in vec3 skyRay;
vec3 sceneSkyParameters() { return vec3(u_data[0].w, u_data[1].w, u_data[3].w); }
// SKY_FUNCTION
void main() {
    vec3 radiance = sky(normalize(skyRay), u_data[3].xyz, u_data[4].xyz, u_data[5].xyz, u_data[2].w);
    color = vec4(displayRGB(radiance, u_data[4].w), 1.0);
}
#else
#ifndef SOLID_COLOR
uniform highp sampler2D u_texture0;
#endif

vec3 linearRGB(vec3 c) {
    return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThanEqual(c, vec3(0.04045)));
}

#ifdef REDUCE_EMISSION
// Stratified estimate of linear radiance, independent of panel resolution
// and texture filter. Store sqrt in RGBA8 to retain dark screen colors.
void main() {
    ivec2 size = textureSize(u_texture0, 0);
    vec3 sum = vec3(0.0);
    for (int y = 0; y < 8; ++y) {
        for (int x = 0; x < 8; ++x) {
            ivec2 at = (2 * ivec2(x, y) + 1) * size / 16;
            sum += linearRGB(texelFetch(u_texture0, at, 0).rgb);
        }
    }
    color = vec4(sqrt(sum / 64.0), 1.0);
}
#else
#ifdef OUTDOOR
vec3 surface;
#else
in vec3 surface;
#endif
in vec3 worldNormal;
in vec2 st;
#ifdef VERTEX_COLORS
in vec4 vertexColor;
#endif
#ifdef INSTANCED
flat in vec4 instanceColor;
#endif

#ifdef SCENE_ORM_MAP
uniform highp sampler2D SCENE_ORM_MAP;
#endif
#ifdef SCENE_NORMAL_MAP
uniform highp sampler2D SCENE_NORMAL_MAP;

// Recover the world-space +U/+V directions without changing vertex layout.
// Keep the Jacobian sign for mirrored islands, instances and back faces.
// A collapsed or nearly collinear UV frame has no reliable tangent.
vec3 mappedNormal(vec3 n) {
    vec3 local = texture(SCENE_NORMAL_MAP, st).rgb * 2.0 - 1.0;
    vec3 dx = dFdx(surface), dy = dFdy(surface);
    vec2 a = dFdx(st), b = dFdy(st);
    float det = a.x*b.y - a.y*b.x;
    if (abs(det) <= 1e-5 * (dot(a, a) + dot(b, b)) || dot(local, local) < 1e-4) return n;
    vec3 t = (dx*b.y - dy*a.y) * sign(det);
    vec3 v = (dy*a.x - dx*b.x) * sign(det);
    t -= n * dot(n, t);
    if (dot(t, t) <= 0.0) return n;
    t = normalize(t);
    vec3 bitangent = cross(n, t);
    float handedness = sign(dot(bitangent, v));
    if (handedness == 0.0) return n;
    return normalize(t * local.x + bitangent * (local.y * handedness) + n * local.z);
}
#endif

// CLOUD_FUNCTION
#ifdef REFLECTIVE
// REFLECTIVE_PASS
#else
#ifdef OUTDOOR
uniform vec4 u_data[44];
#if defined(SOLID_COLOR) && !defined(CLOUD_TABLE)
uniform highp sampler2D u_texture0;
#define SUN_DEPTH u_texture0
#define SUN_FLUX u_texture1
#else
uniform highp sampler2D u_texture2;
#define SUN_DEPTH u_texture1
#define SUN_FLUX u_texture2
#endif
#else
uniform vec4 u_data[224];
#endif
uniform highp sampler2D u_texture1;

// vec4 layout in lighting.y. Directions and lengths use world axes and metres.
const int LAMPS = 16;
const int CASTERS = 32;
const int PATCHES = 152;
const float PI = 3.14159265;

#ifdef OUTDOOR
// Continuous separable quadratic B-spline over three texel centres.
vec3 weights(float f) {
    float a = 0.5 - f, b = 0.5 + f;
    return vec3(0.5*a*a, 0.75 - f*f, 0.5*b*b);
}

// The shadow receiver is the triangle, not the lighting normal. Bending it
// with a normal map causes stippling even on perfectly planar surfaces.
vec3 receiverPlane;

float sunFilter() {
    vec3 settings = u_data[36].xyz; // span, 1/resolution, resolution (0 if off)
    if (settings.z == 0.0) return 1.0;
    vec3 n = receiverPlane;
    float nl = dot(n, u_data[10].xyz);
    if (nl < 0.0) { n = -n; nl = -nl; }
    mat4 light = mat4(u_data[32], u_data[33], u_data[34], u_data[35]);
    // Offset by a fraction of a world texel along the receiver normal.
    float offset = settings.x * settings.y * (0.20 + 0.60*(1.0 - nl));
    vec3 uvz = (light * vec4(surface + offset*n, 1.0)).xyz * 0.5 + 0.5;
    vec3 margin = min(uvz, 1.0 - uvz);
    float edge = min(margin.x, min(margin.y, margin.z));
    if (edge <= 0.0) return 1.0;
    vec2 pixel = uvz.xy * settings.z;
    // The depth sampler is nearest, clamp-to-edge. Address texel centres
    // so filtering and all three support regions agree at the boundary.
    vec2 base = floor(pixel) + .5;
    vec2 f = fract(pixel) - 0.5;
    vec3 wx = weights(f.x), wy = weights(f.y);
    // Compare each tap on the receiver plane, rather than lifting the
    // whole shadow by the filter radius. Depth covers twice the XY span.
    vec2 slope = (mat3(light) * n).xy * (0.25 * settings.x * settings.y / max(nl, 0.10));
    float depth = uvz.z - max(0.0000005, 0.035 * settings.y);
    // The receiver plane ends at an edge. At a grazing angle, samples
    // extrapolated far behind it can otherwise shadow a lit silhouette
    // with the wall or ground *behind* it. Bound only the back projection.
    float maxLift = 1.5 * settings.y;
    float visible = 0.0;
    float separation = 0.0;
    for (int y = 0; y < 3; ++y) {
        for (int x = 0; x < 3; ++x) {
            vec2 delta = vec2(x - 1, y - 1);
            float blocker = textureLod(SUN_DEPTH, (base + delta) * settings.y, 0.).r;
            float gap = depth + min(maxLift, dot(slope, delta - f)) - blocker;
            float weight = wx[x] * wy[y];
            visible += weight * step(gap, 0.0);
            separation += weight * max(0.0, gap);
        }
    }
    // Contact-hardening penumbra. Use the first taps plus a wider search
    // to find blockers just outside a hard edge. Depth spans twice XY.
    if (u_data[37].x > 0.0) {
        float hits = 1.0 - visible;
        // Cover the full disc along axes as well as diagonals. A narrower
        // search abruptly cuts off the penumbra at long straight edges.
        const vec2 ring[8] = vec2[8](
            vec2(-3,-3), vec2(-3,3), vec2(3,-3), vec2(3,3),
            vec2(-4,0), vec2(4,0), vec2(0,-4), vec2(0,4));
        for (int i = 0; i < 8; ++i) {
            vec2 delta = ring[i];
            float blocker = textureLod(SUN_DEPTH, (base + delta) * settings.y, 0.).r;
            float gap = depth + min(maxLift, dot(slope, delta - f)) - blocker;
            hits += gap > 0.0 ? 0.125 : 0.0;
            separation += 0.125 * max(0.0, gap);
        }
        float penumbra = separation * (2.0 * settings.z) * u_data[37].x / max(hits, 0.001);
        if (penumbra > .15 && hits < 1.999) {
            // Integrate a continuous disc over texel centres. Snapping
            // sparse Poisson taps to whole texels leaves moving stair
            // steps, particularly on magnified, low-angle shadows.
            float radius = min(3., 1.6 + .7*penumbra);
            vec2 origin = floor(pixel - .5) - 2.;
            float total = 0., blurred = 0.;
            for (int y = 0; y < 6; ++y) {
                for (int x = 0; x < 6; ++x) {
                    vec2 pos = origin + vec2(x,y);
                    vec2 delta = pos + .5 - pixel;
                    float weight = max(0., 1. - dot(delta,delta)/(radius*radius));
                    float blocker = textureLod(SUN_DEPTH, (pos + .5) * settings.y, 0.).r;
                    blurred += weight * step(depth + min(maxLift, dot(slope,delta)), blocker);
                    total += weight;
                }
            }
            visible = mix(visible, blurred / total, smoothstep(.15, .95, penumbra));
        }
    }
    return mix(1.0, visible, smoothstep(0.0, min(0.05, 6.0*settings.y), edge));
}

// Custom translucency and the regular sun BRDF use the same geometric
// receiver. A changed shading normal affects the cosine, not this filter.
float filteredSun = -1.;
float sunlight() {
    if (filteredSun < 0.) filteredSun = sunFilter();
    return filteredSun;
}

vec4 disk(ivec2 source, vec2 tap, vec3 delta, float distance2, float incident, float edge,
          vec2 pixel, float combinedDepth, float clearanceScale) {
#ifdef PREPARED_DISKS
    vec3 axis = texelFetch(SUN_FLUX, source, 0).xyz;
    float outgoing = -dot(axis, delta);
    vec4 radiance = texelFetch(SUN_FLUX, source + ivec2(1,0), 0);
    float mask = radiance.w < 0. ? 1. : radiance.w;
    vec3 v = radiance.rgb;
    float norm = 1.;
#else
    if (distance2 >= 9.) return vec4(0.);
    vec2 border = min(tap + .5, u_data[36].z - (tap + .5));
    float room = min(border.x, border.y);
    if (room <= 0.) return vec4(0.);
    uint bits = sourceBits(texelFetch(SUN_FLUX, ivec2(tap), 0));
    vec3 axis = sourceAxis(bits) / 63.;
    float outgoing = -dot(axis, delta);
    if (outgoing <= 0. || (bits & 262143u) == 0u) return vec4(0.);
    // Fold axis normalization into the denominator after rejection.
    float norm = length(axis);
    vec3 v = sourceRGB(bits);
    float mask = smoothstep(0., u_data[36].w, room);
#endif
    ivec2 midpoint = ivec2((pixel + tap + .5) * .5);
    float mid = texelFetch(SUN_DEPTH, midpoint, 0).r;
    float visible = smoothstep(-1., 0., (2. * mid - combinedDepth) * clearanceScale);
    float fade = mask * edge * (1. - smoothstep(4., 9., distance2));
    float diskInv = PI * max(.2 * norm, abs(axis.z));
    float factor = incident * outgoing * fade * visible / (distance2 * (distance2 * diskInv + norm));
    return factor * vec4(v, 1.);
}

#ifdef PREPARED_DISKS
int takeTap(inout int taps) {
    // ES 3.0 lacks findLSB. The exponent of an isolated bit is its index.
    int i = (floatBitsToInt(float(taps & -taps)) >> 23) - 127;
    taps &= taps - 1;
    return i;
}
int eligible(int i, ivec2 base, vec2 start, float z, float scale, vec3 receiver, float threshold) {
    ivec2 ij = ivec2(i & 3, i >> 2);
    vec2 planar = start + vec2(ij - 1);
    vec4 data = texelFetch(SUN_FLUX, base + ij * ivec2(2,1), 0);
    vec3 delta = vec3(planar, (z - data.w) * scale);
    bool hit = dot(delta, receiver) > threshold && dot(delta,delta) < 9. && dot(planar,planar) < 4.
        && dot(data.xyz, delta) < 0.;
    return hit ? 1 << i : 0;
}
#endif

// Integrate nearby reflective shadow map texels as finite diffuse disks.
// Anchor the stencil to the world, not the receiver: neighbours share
// samples, and a disk fades to zero before leaving the 4x4 footprint.
vec3 indirect(vec3 n) {
    vec4 map = u_data[36]; // span, 1/resolution, resolution, pitch in texels
    float gain = u_data[12].w;
    if (map.z == 0.0 || gain <= 0.0) return vec3(0.0);
    mat4 light = mat4(u_data[32], u_data[33], u_data[34], u_data[35]);
    vec3 uvz = (light * vec4(surface, 1.0)).xyz * 0.5 + 0.5;
    vec3 margin = min(uvz, 1.0 - uvz);
    float edge = min(margin.x, min(margin.y, margin.z));
    if (edge <= 0.0) return vec3(0.0);

    vec3 receiver = normalize((mat3(light) * n) * vec3(1.0, 1.0, -2.0));
    vec2 pixel = uvz.xy * map.z;
    vec2 phase = u_data[12].yz;
    // Work in lattice intervals: receiver and source cosines each
    // contribute one unit of length, cancelling the inverse-square falloff.
    float stepInv = 1.0 / map.w;
    vec2 tile = floor((pixel - 0.5 - phase) * stepInv);
    vec2 base = tile * map.w + phase;
    vec2 start = (base + .5 - pixel) * stepInv;
    float zScale = 2.0 * map.z * stepInv;
    float clearanceScale = map.z / max(0.18 * map.w, 3.0);
    float threshold = 0.25 * stepInv;
    vec4 sum = vec4(0.);
#ifdef PREPARED_DISKS
    // Issue independent depth/normal tests first. Pack accepted disks
    // so adjacent fragments do the expensive integral together even
    // when they see different subsets of the lattice. Keep row order.
    // The first tap is tile - 1 plus the two-disk guard band.
    ivec2 diskBase = (ivec2(tile) + 1) * ivec2(2,1);
#define HIT(i) eligible(i,diskBase,start,uvz.z,zScale,receiver,threshold)
    int activeTaps = 0;
#if !defined(INSTANCED) && defined(SOLID_COLOR)
    // The second texel at offset (1,1) carries this cell's candidate
    // mask. Use the ordinary receiver tests even for shortlisted taps.
    float code = u_data[13].w < 0. ? texelFetch(SUN_FLUX, diskBase + ivec2(3,1), 0).w : 0.;
    if (code < 0.) {
        int remaining = int(-code) - 1;
        if (remaining == 0) return vec3(0.);
        while (remaining != 0) activeTaps |= HIT(takeTap(remaining));
    } else
#endif
    {
        activeTaps = HIT(0) | HIT(1) | HIT(2) | HIT(3) | HIT(4) | HIT(5) | HIT(6) | HIT(7)
                   | HIT(8) | HIT(9) | HIT(10) | HIT(11) | HIT(12) | HIT(13) | HIT(14) | HIT(15);
    }
#undef HIT
    while (activeTaps != 0) {
        int i = takeTap(activeTaps);
#else
    for (int i = 0; i < 16; ++i) {
#endif
        vec2 k = vec2(i & 3, i >> 2) - 1.;
        vec2 planar = start + k;
        vec2 pos = base + k * map.w;
        float r2 = dot(planar, planar);
#ifdef PREPARED_DISKS
        ivec2 source = diskBase + ivec2((i & 3)*2, i >> 2);
        float z = texelFetch(SUN_FLUX, source, 0).w;
#else
        ivec2 source = ivec2(0);
        float z = textureLod(SUN_DEPTH, (pos + .5) * map.y, 0.).r;
#endif
        vec3 delta = vec3(planar, (uvz.z - z) * zScale);
        float incident = dot(delta, receiver);
#ifndef PREPARED_DISKS
        if (incident <= threshold || r2 >= 4.) continue;
#endif
        float weight = 1. - smoothstep(2., 4., r2);
        sum += disk(source, pos, delta, dot(delta,delta), incident, weight, pixel, uvz.z + z, clearanceScale);
    }
    return sum.rgb * (gain * smoothstep(0.0, map.w * map.y, edge) / max(1.0, sum.a));
}
#else
float smallest(vec3 v) { return min(v.x, min(v.y, v.z)); }
float largest(vec3 v) { return max(v.x, max(v.y, v.z)); }

// Segment vs oriented box (or ellipsoid, indicated by a negative node id).
// Broaden the projected silhouette by the angular size of the light. This
// estimates a penumbra from one ray; it is not a sampled area light.
float transmission(int index, vec3 ray, float distanceToLight, float slope) {
    int i = CASTERS + 4 * index;
    vec4 caster = u_data[i];
    if (abs(caster.w) == u_data[13].w) return 1.0;
    vec4 x = u_data[i+1], y = u_data[i+2], z = u_data[i+3];
    mat3 axes = mat3(x.xyz, y.xyz, z.xyz);
    vec3 p = (caster.xyz - surface) * axes;
    vec3 d = ray * axes;
    vec3 extent = vec3(x.w, y.w, z.w);
    if (caster.w < 0.0) {
        p /= extent;
        d /= extent;
        float t = clamp(dot(p,d) / dot(d,d), 0.0, distanceToLight);
        float width = min(1.0, slope * t / smallest(extent));
        return smoothstep(1.0 - width, 1.0001 + width, length(p - t*d));
    }
    // A zero direction must not turn a point on the slab into 0/0.
    vec3 inv = 1.0 / mix(d, vec3(1e-12), lessThan(abs(d), vec3(1e-12)));
    vec3 mid = p * inv;
    vec3 halfSpan = extent * abs(inv);
    float enter = largest(mid - halfSpan);
    float leave = smallest(mid + halfSpan);
    if (leave < 0.0005 || enter > distanceToLight) return 1.0;
    if (slope == 0.0) return enter <= leave ? 0.0 : 1.0;
    // Distance to the three pairs of edges of the projected box. The
    // separating axes are cross(ray, boxAxis), expressed in box space.
    vec3 a = abs(d.yzx), b = abs(d.zxy);
    vec3 margin = a * extent.zxy + b * extent.yzx - abs(cross(d, p));
    vec3 norm = a + b;
    vec3 edge = mix(vec3(1e10), margin / max(norm, vec3(1e-8)), greaterThan(norm, vec3(1e-8)));
    // When the centre ray misses, enter may be enormous for a parallel
    // slab. Limit the penumbra by the depth of the last possible blocker.
    float width = max(0.0001, slope * clamp(enter, 0.0, leave));
    return 1.0 - smoothstep(-width, width, smallest(edge));
}

float visibility(vec3 ray, float distanceToLight, float slope) {
    float visible = 1.0;
    for (int i = 0; i < int(u_data[12].y); ++i) {
        visible = min(visible, transmission(i, ray, distanceToLight, slope));
        if (visible == 0.0) break;
    }
    return visible;
}

// Short-range darkening of sky fill near contact. Use the nearest box
// point, not the centre, so long shelves and the edges of rooms stay grounded.
float skyAccess(vec3 n) {
    float access = 1.0;
    for (int k = 0; k < int(u_data[12].y); ++k) {
        int i = CASTERS + 4*k;
        vec4 caster = u_data[i];
        vec3 delta = caster.xyz - surface;
        float above = dot(delta, n);
        if (above <= 0.0 || abs(caster.w) == u_data[13].w) continue;
        vec4 x = u_data[i+1], y = u_data[i+2], z = u_data[i+3];
        vec3 p = delta * mat3(x.xyz, y.xyz, z.xyz);
        vec3 extent = vec3(x.w, y.w, z.w);
        vec3 gap = max(abs(p) - extent, vec3(0.0));
        if (caster.w < 0.0) gap = p * (1.0 - 1.0 / max(1.0, length(p / extent)));
        float area = dot(extent, extent.yzx);
        float reach = min(area, 0.02);
        float proximity = reach / (reach + dot(gap, gap) + 0.0001);
        access *= 1.0 - 0.52 * proximity * smoothstep(0.0, 0.06, above);
    }
    return max(0.28, access);
}

// A finite disk approximation to the diffuse form factor. Area / pi
// regularizes the inverse square near the patch; both cosines are required.
vec3 indirect(vec3 n) {
    vec3 result = vec3(0.0);
    for (int k = 0; k < int(u_data[12].z); ++k) {
        int i = PATCHES + 3*k;
        vec4 patchCenter = u_data[i], axis = u_data[i+1], source = u_data[i+2];
        vec3 delta = patchCenter.xyz - surface;
        float incident = dot(n, delta), outgoing = -dot(axis.xyz, delta);
        if (min(incident, outgoing) <= 0.0005) continue;
        float r2 = dot(delta, delta);
        float factor = (incident * outgoing / r2) * (patchCenter.w / (r2 + patchCenter.w));
        float distanceToPatch = sqrt(r2);
        vec3 ray = delta / distanceToPatch;
        if (axis.w >= 0.0 && transmission(int(axis.w), ray, distanceToPatch, 0.0) == 0.0) continue;
        int blocker = (int(source.w) & 31) - 1;
        if (blocker >= 0 && transmission(blocker, ray, distanceToPatch, 0.0) == 0.0) continue;
        int column = (int(source.w) >> 5) - 1;
        if (column >= 0) {
            vec3 encoded = texelFetch(u_texture1, ivec2(column, 0), 0).rgb;
            source.rgb *= encoded * encoded;
        }
        result += source.rgb * factor;
    }
    return result * u_data[12].w;
}
#endif

struct Surface {
    vec3 n, view, diffuse, f0;
    float nv, roughness;
};

// Lambert + GGX, Schlick Fresnel and height-correlated Smith visibility.
vec3 direct(Surface s, vec3 ray, float distanceToLight, float slope, vec3 power, bool sun) {
    float nl = dot(s.n, ray);
    if (nl <= 0.0) return vec3(0.0);
#ifdef OUTDOOR
    float visible = sun ? sunlight() : 1.0;
#else
    float visible = visibility(ray, distanceToLight, slope);
#endif
    if (visible == 0.0) return vec3(0.0);
    vec3 h = normalize(s.view + ray);
    float nh = clamp(dot(s.n, h), 0.0, 1.0);
    float vh = clamp(dot(s.view, h), 0.0, 1.0);
    vec3 fresnel = s.f0 + (1.0 - s.f0) * pow(1.0 - vh, 5.0);
    float alpha = s.roughness * s.roughness;
    float a2 = min(1.0, alpha*alpha + 0.25*slope*slope);
    float denom = 1.0 + nh*nh*(a2 - 1.0);
    float distribution = a2 / (PI * denom * denom);
    float gv = nl * sqrt(a2 + (1.0 - a2)*s.nv*s.nv);
    float gl = s.nv * sqrt(a2 + (1.0 - a2)*nl*nl);
    vec3 specular = fresnel * (distribution * 0.5 / max(0.00001, gv + gl));
    return ((1.0 - fresnel) * s.diffuse / PI + specular) * power * (visible * nl);
}

// Public inputs for eye-pass surface functions. Keep the packed lighting
// layout private so custom materials also work with the room solver.
#define SCENE_LIGHTING 1
vec3 sceneView() { return normalize(-surface); }
vec3 sceneEye() { return -surface; }
bool sceneCoverageOnly() {
#ifdef COVERAGE
    return true;
#else
    return false;
#endif
}
float sceneCoverage = 1.;
void sceneOpacity(float fraction) { sceneCoverage = clamp(fraction, 0., 1.); }
#ifdef OUTDOOR
// A surface may ask for both incident sunlight and the actual cloud
// column (or use sunlight twice for translucency and direct shading).
float localCover = -1.;
float coverHere() {
    if (u_data[37].y <= 0.) return 0.;
    if (localCover < 0.) localCover = cloudCover(surface, u_data[38], u_data[39], u_data[40]);
    return localCover;
}
#endif
float sceneCloudCover(vec3 delta) {
#ifdef OUTDOOR
    if (delta == vec3(0.)) return coverHere();
    if (u_data[37].y > 0.) return cloudCover(surface + delta, u_data[38], u_data[39], u_data[40]);
#endif
    return 0.;
}
vec3 sceneSky() { return vec3(u_data[17].w, u_data[19].w, u_data[21].w); }
vec3 sceneSun() { return u_data[10].xyz; }
vec3 sceneSunlight() {
#ifdef OUTDOOR
    return u_data[11].rgb * (1. - u_data[37].y * coverHere());
#else
    return u_data[11].rgb;
#endif
}
float sceneSunVisibility(vec3 normal) {
    float nl = dot(normal, sceneSun());
    if (nl <= 0.0) return 0.0;
#ifdef OUTDOOR
    return sunlight();
#else
    return visibility(sceneSun(), 1e20, 0.005);
#endif
}

// SURFACE_FUNCTION

// Keep derivative-dependent custom and normal-map shading ahead of discard.
void storeSurface(vec4 value) {
#ifdef ORDERED_FADE
    // Nested 4x4 Bayer masks: exactly a checker at half coverage. Front,
    // back and overlapping pieces of a blocker leave the same holes.
    const int rank[16] = int[16](0,8,2,10, 12,4,14,6, 3,11,1,9, 15,7,13,5);
    ivec2 cell = ivec2(gl_FragCoord.xy) & 3;
    if (instanceColor.a * 16.0 < float(rank[cell.x + 4*cell.y]) + .5) discard;
#endif
    color = value;
}

void main() {
#ifdef SOLID_COLOR
    const vec4 texel = vec4(1.);
#else
    vec4 texel = texture(u_texture0, st);
#endif
#ifdef OUTDOOR
    // A clipped triangle can interpolate a different world position
    // after a change of tessellation. Evaluate one camera ray for this
    // sample instead. Clip W is forward distance, not device depth.
    vec3 ray = u_data[41].xyz * gl_FragCoord.x + u_data[42].xyz * gl_FragCoord.y + u_data[43].xyz;
    surface = ray / gl_FragCoord.w;
    vec3 face = cross(dFdx(surface), dFdy(surface));
    receiverPlane = dot(face, face) > 0.0 ? normalize(face) : normalize(worldNormal);
#endif
    vec4 base = u_data[8], material = u_data[9];
#ifdef VERTEX_COLORS
    base *= vertexColor;
#endif
#ifdef ORDERED_FADE
    base.rgb *= instanceColor.rgb;
#elif defined(INSTANCED)
    base *= instanceColor;
#endif
    if (material.w > 0.0) {
        storeSurface(base * texel);
        return;
    }
    vec3 albedo = base.rgb * linearRGB(texel.rgb);
    vec3 view = sceneView();
    vec3 n = normalize(worldNormal);
    if (dot(n, view) < 0.0) n = -n;
#ifdef SCENE_NORMAL_MAP
    n = mappedNormal(n);
#endif
    float occlusion = 1.0;
#ifdef SCENE_ORM_MAP
    vec3 orm = texture(SCENE_ORM_MAP, st).rgb;
    occlusion = orm.r;
    material.y = max(0.06, material.y * orm.g);
    material.x *= orm.b;
#endif
    vec3 radiance = albedo * material.z;
#ifdef CUSTOM_SURFACE
    shade(surface - u_data[7].xyz, st, u_data[7].w, albedo, n, radiance, material.y);
    albedo = max(albedo, vec3(0.0));
    n = normalize(n);
    material.y = clamp(material.y, 0.06, 1.0);
#endif
#ifdef COVERAGE
    // The driver can remove everything not needed to decide discard.
    // Keep the exact wind, derivatives and ordered mask of the eye draw.
    storeSurface(vec4(0.));
    return;
#endif
#ifndef EMISSION_ONLY
    Surface s = Surface(n, view, albedo * (1.0 - material.x), mix(vec3(0.04), albedo, material.x),
                        max(0.0001, dot(n, view)), material.y);
    // Soft hemispheric sky and ground fill; independent of the diffuse bounce.
    vec3 sky = vec3(0.86, 0.93, 1.06), ground = vec3(0.46, 0.40, 0.35);
    vec3 fill = mix(ground, sky, n.y * 0.5 + 0.5);
    vec3 reflection = mix(ground, sky, reflect(-view, n).y * 0.5 + 0.5);
    if (u_data[10].w > 0.0) {
        vec3 ambient = fill * s.diffuse * 0.96 + reflection * s.f0 * (1.0 - 0.5*s.roughness);
#ifndef OUTDOOR
        ambient *= skyAccess(n);
#endif
        // atmosphere_vector in lighting.y packs linear sky power and
        // display-space fog into the w lanes of the lamp powers.
        radiance += sceneSky() * ambient * occlusion;
    }
    radiance += s.diffuse * 0.96 * indirect(n) * occlusion;
    radiance += direct(s, sceneSun(), 1e20, 0.005, sceneSunlight(), true);
    for (int k = 0; k < int(u_data[12].x); ++k) {
        int i = LAMPS + 2*k;
        vec3 delta = u_data[i].xyz - surface;
        float radius = u_data[i].w;
        float r2 = dot(delta, delta);
        if (r2 <= 1e-8) continue;
        float distanceToLight = sqrt(r2);
        vec3 power = u_data[i+1].rgb / (r2 + radius*radius);
        radiance += direct(s, delta / distanceToLight, distanceToLight, radius / distanceToLight, power, false);
    }
#endif
    vec3 rgb = displayRGB(radiance, u_data[11].w);
    float density = u_data[31].w;
    if (density > 0.0) {
        vec3 fog = vec3(u_data[25].w, u_data[27].w, u_data[29].w);
        float path = max(0.0, length(surface) - u_data[23].w);
        rgb = mix(fog, rgb, exp(-density * path));
    }
    storeSurface(vec4(rgb, base.a * texel.a * sceneCoverage));
}
#endif // REFLECTIVE
#endif // REDUCE_EMISSION
#endif // DEPTH_ONLY
