import std.spatial as s;
import std.color as clr;

// Repack the batch's display RGBA, multiplying any source vertex color
// before rounding. Instance tints use the same normalized bytes on the GPU.
def baked_color(c: Color, data: [f32], k: long) -> Color {
    clr.rgba((clr.red(c) as f32 * data[k] + 0.5f) as long,
        (clr.green(c) as f32 * data[k + 1] + 0.5f) as long,
        (clr.blue(c) as f32 * data[k + 2] + 0.5f) as long,
        (clr.alpha(c) as f32 * data[k + 3] + 0.5f) as long)
}

/** Snapshot instance-local geometry and tints, in batch then instance order.
The result has one material at draw time. Mesh node transforms, overrides,
materials, visibility and sway are not baked. Requires at least one copy,
invertible local transforms and valid f32 triangles after transformation. */
def bake(batches: [Batch]) -> Result<Geometry, Error> {
    // Reject oversized combinations before expanding any instances.
    let count = 0
    let elements = 0
    for b in batches {
        let g = b.mesh.mesh.geometry
        count += b.count() * (len(g.vertices) / VERTEX_STRIDE)
        elements += b.count() * len(g.indices)
        if count > 0xffffffff || elements > 0x7fffffff { fail geometry_error("baked geometry too large") }
    }
    if !count { fail geometry_error("no instances to bake") }
    let vertices: [f32] = []
    let indices: [long] = []
    let colors: [Color] = []
    for b in batches {
        let g = b.mesh.mesh.geometry
        for i in 0..b.count() {
            let m = instance_matrix(b, i)
            let inverse = m.inverse()
            if !inverse { fail geometry_error(f"noninvertible transform at instance {i}") }
            let inv = inverse!
            let offset = len(vertices) / VERTEX_STRIDE
            let k = i * INSTANCE_STRIDE + 12
            let tint = baked_color(0xffffffff, b.data, k)
            let painted = len(colors) != 0 || len(g.colors) != 0 || tint != 0xffffffff
            // Preserve the compact, uncolored layout when every copy is white.
            if painted && !len(colors) { for j in 0..offset { colors += 0xffffffff } }
            for j in 0..len(g.vertices) / VERTEX_STRIDE {
                let at = j * VERTEX_STRIDE
                let p = m.point(read_xyz(g.vertices, at))
                let n = read_xyz(g.vertices, at + 3)
                let normal = s.vec3(inv.c0.xyz().dot(n), inv.c1.xyz().dot(n), inv.c2.xyz().dot(n)).unit()
                let uv = read_uv(g.vertices, at)
                add_vertex(vertices, p, normal, uv.x, uv.y)
                if painted { colors += len(g.colors) ? baked_color(g.colors[j], b.data, k) : tint }
            }
            // Reflections reverse winding relative to the inverse-transposed
            // normals. Keep front faces consistent for room bounce and reuse.
            let flip = m.c0.xyz().cross(m.c1.xyz()).dot(m.c2.xyz()) < 0
            for j in 0..len(g.indices) / 3 {
                let at = j * 3
                indices += offset + g.indices[at]
                indices += offset + g.indices[at + (flip ? 2 : 1)]
                indices += offset + g.indices[at + (flip ? 1 : 2)]
            }
        }
    }
    try check_triangles(vertices, indices, colors)
    geometry_resource("triangles", vertices, indices, colors)
}
