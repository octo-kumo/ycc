#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D u_texture0; // opaque eye depth
uniform highp sampler2D u_texture1; // orthographic sun depth
// Near, far, inverse projection scales; AO radius, air height, fog start and density;
// view-to-sun clip (four columns); world up in view space, eye altitude.
// Cloud projection in eye axes (two planes) and density.
uniform vec4 u_data[11];
// CLOUD_FUNCTION
out vec4 color;

vec3 pointAt(ivec2 pixel) {
    ivec2 size = textureSize(u_texture0, 0);
    pixel = clamp(pixel, ivec2(0), size - 1);
    float d = texelFetch(u_texture0, pixel, 0).r;
    float z = u_data[0].x / ((1.0 - d) + d * (u_data[0].x / u_data[0].y));
    vec2 p = (vec2(pixel) + 0.5) * (2.0 / vec2(size)) - 1.0;
    return vec3(p * u_data[0].zw, -1.0) * z;
}

// Use the nearer depth difference across a silhouette, not a derivative
// spanning two unrelated surfaces. For each azimuth count only the highest
// local horizon, so a deep ledge doesn't occlude the same light three times.
float contacts(ivec2 pixel, vec3 p, float radius, float noise) {
    float extent = -0.5 * float(textureSize(u_texture0, 0).y) * radius / (u_data[0].w * p.z);
    if (extent < 1.0 || -p.z >= u_data[0].y * .99999) return 0.0;
    vec3 l = p - pointAt(pixel - ivec2(1, 0));
    vec3 r = pointAt(pixel + ivec2(1, 0)) - p;
    vec3 b = p - pointAt(pixel - ivec2(0, 1));
    vec3 t = pointAt(pixel + ivec2(0, 1)) - p;
    vec3 norm = cross(abs(l.z) < abs(r.z) ? l : r, abs(b.z) < abs(t.z) ? b : t);
    if (dot(norm, norm) < 1e-24) return 0.0;
    vec3 n = normalize(norm);
    float theta = noise * 1.04719755;
    vec2 dir = vec2(cos(theta), sin(theta));
    float sum = 0.0;
    float reach = min(56.0, extent) * (0.78 + 0.38 * fract(noise * 5.0));
    for (int i = 0; i < 6; ++i) {
        float h = 0.0;
        for (int j = 0; j < 3; ++j) {
            float distancePx = 1.0 + reach * (j == 0 ? .045 : (j == 1 ? .24 : .66));
            vec3 delta = pointAt(pixel + ivec2(round(dir * distancePx))) - p;
            float r2 = max(1e-14, dot(delta, delta));
            float angle = dot(n, delta) * inversesqrt(r2) - .09;
            h = max(h, angle * max(0.0, 1.0 - r2 / (radius * radius)));
        }
        sum += h;
        dir = mat2(.5, .8660254, -.8660254, .5) * dir;
    }
    return min(.8, sum * .245) * smoothstep(1.0, 3.0, extent);
}

// Integrate illuminated air along the eye ray, stopping at opaque geometry.
// Clip first to the sun map AND the low layer of mist around its centre, so
// even a distant camera spends all its taps where a shaft could be visible.
float shafts(vec3 hit, float height, float noise) {
    mat4 sun = mat4(u_data[2], u_data[3], u_data[4], u_data[5]);
    vec3 dir = normalize(hit);
    vec4 start = vec4(sun[3].xyz * .5 + .5, .5 + .25 * u_data[6].w / height);
    vec4 stepDir = vec4(mat3(sun) * dir * .5, .25 * dot(dir, u_data[6].xyz) / height);
    vec4 inv = mix(vec4(-1.0), vec4(1.0), greaterThanEqual(stepDir, vec4(0.0))) / max(vec4(1e-12), abs(stepDir));
    vec4 a = -start * inv, b = (1.0 - start) * inv;
    vec4 lo = min(a, b), hi = max(a, b);
    float enter = max(0.0, max(max(lo.x, lo.y), max(lo.z, lo.w)));
    float leave = min(length(hit), min(min(hi.x, hi.y), min(hi.z, hi.w)));
    if (leave <= enter) return 0.0;
    float stride = (leave - enter) / 24.0;
    vec4 first = start + stepDir * (enter + noise * stride);
    vec4 delta = stepDir * stride;
    float sum = 0.0, column = 0.0;
    for (int i = 0; i < 24; ++i) {
        vec4 q = first + float(i) * delta;
        float openSky = step(q.z, textureLod(u_texture1, q.xy, 0.0).r);
        vec3 edge = min(q.xyz, 1.0 - q.xyz);
        float window = smoothstep(0.0, .068, min(edge.x, min(edge.y, edge.z)));
        float density = 1.0 - smoothstep(0.0, .50, abs(q.w - .5));
        float mass = window * density * density;
        column += mass;
        sum += openSky * mass;
    }
    // Extinction depends on *all* the mist, not just the sunny portion.
    // Otherwise distant shafts disappear into a uniformly saturated wash.
    float forward = max(0.0, -dot(dir, normalize(vec3(sun[0].z, sun[1].z, sun[2].z))));
    float phase = .36 + 1.62 * forward * forward;
    float lit = sum / max(.0001, column);
    // Sample the slow cloud field once at the middle of the mist column.
    vec3 middle = dir * (.5 * (enter + leave));
    float sky = cloudLight(middle, u_data[7], u_data[8], u_data[9], u_data[10].x);
    return (1.0 - exp(-column * stride / height * phase)) * lit * sky;
}

void main() {
    // One lane at the first pixel of each 2x2 cell, also for odd sizes.
    ivec2 pixel = ivec2(gl_FragCoord.xy) * 2;
    vec3 p = pointAt(pixel);
    float noise = fract(52.982 * fract(dot(gl_FragCoord.xy, vec2(.06711, .00584))));
    float sun = u_data[1].y > 0.0 ? shafts(p, u_data[1].y, noise) : 0.0;
    // Don't outline distant, fully fogged silhouettes with near-field AO.
    float transmittance = exp(-max(0.,u_data[1].w) * max(0.,length(p)-u_data[1].z));
    float ao = u_data[1].x > 0.0 && transmittance > .0039
        ? contacts(pixel, p, u_data[1].x, noise) * transmittance : 0.0;
    color = vec4(ao, sun, 0.0, 1.0);
}
