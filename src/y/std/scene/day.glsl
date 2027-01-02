// A quiet horizon, a cooler zenith and a small disc with a broad aureole.
vec3 sky(vec3 ray, vec3 sun, vec3 sunlight, vec3 ambient, float seconds) {
    float up = smoothstep(-.06, .7, ray.y);
    float ground = 1.0 - smoothstep(-.35, 0.0, ray.y);
    vec3 blue = mix(vec3(1.4, 2.1, 3.0), vec3(.27, .89, 2.5), up);
    vec3 dome = ambient * mix(blue, vec3(.42, .39, .34), ground);
    float d = max(0.0, 1.0 - dot(ray, sun));
    float disc = 1.0 - smoothstep(.00006, .00013, d);
    return dome + sunlight * (4.0*disc + .12*exp(-32.0*d));
}
