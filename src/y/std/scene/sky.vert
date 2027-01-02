#version 300 es
precision highp float;
layout(location=0) in vec2 point;
uniform vec4 u_data[6];
out vec3 skyRay;

void main() {
    skyRay = u_data[2].xyz + point.x*u_data[0].xyz + point.y*u_data[1].xyz;
    // Last representable depth below 1 in D24 and float32 after the
    // viewport transform. LESS rejects every opaque fragment. Never write.
    gl_Position = vec4(point, .9999998807907104, 1.0);
}
