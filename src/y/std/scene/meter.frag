#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D u_texture0; // scene, before grading, bloom or UI
uniform highp sampler2D u_texture1; // last exposure, local to this view
uniform vec4 u_data[1]; // elapsed world seconds (zero for a cut)
out vec4 color;

void main() {
    // A sparse centre-weighted log average. Stagger rows and columns to
    // resist aliasing with regular features; clip outliers before metering.
    float total = 0., sum = 0.;
    for (int y = 0; y < 10; ++y) {
        for (int x = 0; x < 16; ++x) {
            vec2 p = vec2(x, y);
            vec2 uv = (p + .1 + .8*fract(p.yx * vec2(.618, .414))) / vec2(16, 10);
            vec4 c = textureLod(u_texture0, uv, 0.);
            vec2 d = uv - .5;
            float w = c.a / (1. + 8.*dot(d,d));
            float luma = dot(c.rgb, vec3(.2126, .7152, .0722));
            sum += w * log2(clamp(luma, .065, .91));
            total += w;
        }
    }
    float stops = total > 0. ? clamp(log2(.46) - sum/total, -.68, .91) : 0.;
    float dt = u_data[0].x;
    if (dt > 0.) {
        vec2 prev = texelFetch(u_texture1, ivec2(0), 0).rg;
        float last = 2.*(prev.x + prev.y/255.) - 1.;
        // Bright light closes the iris faster than night vision recovers.
        float rate = stops < last ? 4.8 : 1.65;
        stops = mix(stops, last, exp(-dt*rate));
    }
    // Store a fractional byte too: a single UNORM channel would stall
    // gradual adaptation at high frame rates.
    float scaled = (stops*.5 + .5)*255.;
    color = vec4(floor(scaled)/255., fract(scaled), 0., 1.);
}
