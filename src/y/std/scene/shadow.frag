// Reflective pass body in scene.frag. Share the eye pass's surface inputs.
uniform vec4 u_data[18];

// Native depth holds the sample position. RGBA8 holds three compressed
// 6-bit radiances and a signed octahedral normal (7+7 bits). No filtering.
vec4 encodeSource(vec3 radiance, vec3 n) {
    vec3 value = sqrt(radiance / (1.0 + radiance));
    uvec3 rgb = uvec3(min(vec3(63.0), floor(value * 64.0 + 0.5)));
    n /= dot(abs(n), vec3(1.0));
    if (n.z < 0.0) {
        n.xy = (1.0 - abs(n.yx)) * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xy, vec2(0.0)));
    }
    uvec2 oct = uvec2(round(n.xy * 63.0 + 63.0));
    uint bits = rgb.x | (rgb.y << 6) | (rgb.z << 12) | (oct.x << 18) | (oct.y << 25);
    // Oct coordinates are 0..126. Reserve (127,127) for the exact
    // plane normal carried separately by PREPARE_DISKS.
    if (u_data[13].w < 0.) bits |= 0xfffc0000u;
    return vec4(uvec4(bits, bits >> 8, bits >> 16, bits >> 24) & 255u) / 255.0;
}

void main() {
    // Only lattice texels are ever fetched for reflected colour. Write
    // depth for every texel (PCF and midpoint occlusion), but avoid the
    // material, cloud and radiance math between reflective samples. A
    // normal map needs its complete derivative quad, even between taps.
#ifdef SCENE_NORMAL_MAP
    vec3 normal = mappedNormal(normalize(worldNormal));
#else
    vec3 normal = worldNormal;
#endif
    vec3 lattice = u_data[16].xyz;
    vec2 phase = mod(gl_FragCoord.xy - lattice.xy, lattice.z);
    if (max(phase.x, phase.y) >= 1.) {
        color = vec4(0.);
        return;
    }
    vec3 base = u_data[8].rgb;
#ifdef VERTEX_COLORS
    base *= vertexColor.rgb;
#endif
#ifdef INSTANCED
    base *= instanceColor.rgb;
#endif
    vec4 material = u_data[9];
#ifdef SOLID_COLOR
    const vec3 texel = vec3(1.);
#else
    vec3 texel = textureLod(u_texture0, st, 0.).rgb;
#endif
    // Orthographic depth spans twice the XY extent and runs away from
    // the sun. Undo that scale to obtain an orthonormal light frame.
    mat3 light = mat3(u_data[0].xyz, u_data[1].xyz, u_data[2].xyz);
#ifdef SCENE_ORM_MAP
    material.x *= textureLod(SCENE_ORM_MAP, st, 0.).b;
#endif
    vec3 n = normalize((light * normal) * vec3(1.0, 1.0, -2.0));
    vec3 outgoing;
    if (material.w > 0.0) {
        outgoing = linearRGB(base * texel) * material.z;
    } else {
        float diffuse = (1.0 - material.x) * (0.96 / 3.14159265) * max(n.z, 0.0);
        float lightThrough = cloudLight(surface, u_data[10], u_data[12], u_data[17], u_data[11].w);
        outgoing = base * linearRGB(texel) * (material.z + diffuse * lightThrough * u_data[11].rgb);
    }
    color = encodeSource(outgoing, n);
}
