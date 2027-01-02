// Vulkan graphics pipelines. Binding 0 is the optional vec4 uniform block,
// 1..N are consecutive combined image samplers. Vertex rate is fixed pipeline
// state in 1.1, so specialize per mesh/instance split and color format.
import std.syslib as dl;
import vk_stages as stages;
import { Op, Error, create, checked, pair, invoke, copy_bytes } from vk_api;
import { Driver, Program, Batch, Passes, retire, reserve, transition, READ } from vk_queue;

export { link, release, variant, bind };

def shader(d: Driver, spirv: [byte]) -> Result<long, Error> {
    let info: [long; 5] = [16, 0, 0, len(spirv), ptr_addr(&spirv[0])];
    try create(Op.CreateShaderModule, d.device, ptr_addr(&info[0]))
}

def layouts(d: Driver, p: Program) -> Result<void, Error> {
    // Up to one UBO and 16 samplers, accessible from either stage.
    let entries: [long; 51] = [0; 51];
    let count = 0;
    for i in 0..p.samplers + 1 {
        if !i && !p.vectors { continue }
        entries[3 * count] = pair(i, i ? 1 : 6);
        entries[3 * count + 1] = pair(1, 0x11);
        count++;
    }
    let bindings: [long; 4] = [32, 0, pair(0, count), ptr_addr(&entries[0])];
    p.bindings = try create(Op.CreateDescriptorSetLayout, d.device, ptr_addr(&bindings[0]));
    let sets: [long; 1] = [p.bindings];
    let info: [long; 6] = [30, 0, pair(0, 1), ptr_addr(&sets[0]), 0, 0];
    p.layout = try create(Op.CreatePipelineLayout, d.device, ptr_addr(&info[0]));
}

def release(d: Driver, p: Program) -> void {
    for handle in values(p.variants) { retire(d, Op.DestroyPipeline, handle); }
    retire(d, Op.DestroyPipelineLayout, p.layout);
    retire(d, Op.DestroyDescriptorSetLayout, p.bindings);
    retire(d, Op.DestroyShaderModule, p.vs);
    retire(d, Op.DestroyShaderModule, p.fs);
}

def build(d: Driver, p: Program, code: stages.Stages) -> Result<void, Error> {
    p.vs = try shader(d, code.vertex);
    p.fs = try shader(d, code.fragment);
    try layouts(d, p);
}

def link(d: Driver, vertex: str, fragment: str, inputs: [long], depth: bool, blend: bool,
    write_depth: bool, bias_bits: long, depth_equal: bool, cull_back: bool) -> Result<Program, Error> {
    let code = try stages.compile(vertex, fragment, inputs, d.max_textures);
    let p: Program = {
        vs: 0, fs: 0, inputs: inputs[:], depth, blend, write_depth, bias_bits, depth_equal, cull_back,
        vectors: code.vectors, samplers: code.samplers, bindings: 0, layout: 0, variants: {}
    };
    if let { error: e } = build(d, p, code) { release(d, p); fail e }
    p
}

def variant(d: Driver, p: Program, split: long, passes: Passes) -> Result<long, Error> {
    let key = pair(split, passes.format);
    if let some(handle) = p.variants[key] { return handle }
    let entry = dl.cstr("main");
    let shaders: [long; 12] = [
        18, 0, pair(0, 1), p.vs, entry, 0,
        18, 0, pair(0, 16), p.fs, entry, 0
    ];
    let attributes: [long; 128] = [0; 128];
    let strides: [long; 2] = [0, 0];
    for i in 0..len(p.inputs) {
        let binding = i < split ? 0 : 1;
        let width = p.inputs[i];
        attributes[2 * i] = pair(i, binding);
        attributes[2 * i + 1] = pair(100 + 3 * (width - 1), strides[binding]); // R32..R32G32B32A32_SFLOAT
        strides[binding] += 4 * width;
    }
    let streams: [long; 3] = [pair(0, strides[0]), pair(0, 1), pair(strides[1], 1)];
    let inputs: [long; 6] = [19, 0, pair(0, strides[1] ? 2 : 1), ptr_addr(&streams[0]), len(p.inputs), ptr_addr(&attributes[0])];
    let assembly: [long; 4] = [20, 0, pair(0, 3), 0]; // TRIANGLE_LIST
    let viewport: [long; 6] = [22, 0, pair(0, 1), 0, 1, 0];
    // depthBiasEnable and depthBiasConstantFactor; no clamp or slope term.
    let bias = pair(p.bias_bits ? 1 : 0, p.bias_bits);
    // Our positive viewport makes projected CCW triangles clockwise in
    // Vulkan's Y-down framebuffer. Keep that front face even without culling.
    let faces = pair(p.cull_back ? 2 : 0, 1); // BACK_BIT or NONE, CLOCKWISE
    let raster: [long; 8] = [23, 0, 0, 0, faces, bias, 0, 0x3f800000]; // line width 1
    let samples: [long; 6] = [24, 0, pair(0, 1), 0, 0, 0];
    let test = p.depth ? 1 : 0;
    let compare = p.depth_equal ? 2 : 1; // VK_COMPARE_OP_EQUAL or LESS
    let depth: [long; 13] = [25, 0, pair(0, test), pair(p.write_depth ? 1 : 0, compare), 0, 0, 0, 0, 0, 0, 0, 0, 0];
    // RGB: SRC_ALPHA, ONE_MINUS_SRC_ALPHA. Alpha: ONE, ONE_MINUS_SRC_ALPHA.
    let factors: [long; 4] = [pair(p.blend ? 1 : 0, 6), 7, pair(1, 7), pair(0, 15)];
    let blend: [long; 7] = [26, 0, 0, pair(0, 1), ptr_addr(&factors[0]), 0, 0];
    let states: [long; 1] = [pair(0, 1)]; // VIEWPORT, SCISSOR
    let dynamic: [long; 4] = [27, 0, pair(0, 2), ptr_addr(&states[0])];
    let info: [long; 18] = [
        28, 0, pair(0, 2), ptr_addr(&shaders[0]), ptr_addr(&inputs[0]), ptr_addr(&assembly[0]), 0,
        ptr_addr(&viewport[0]), ptr_addr(&raster[0]), ptr_addr(&samples[0]), ptr_addr(&depth[0]),
        ptr_addr(&blend[0]), ptr_addr(&dynamic[0]), p.layout, passes.load, 0, 0, -1
    ];
    let handle: [long; 1] = [0];
    try checked(invoke(Op.CreateGraphicsPipelines, d.device, 0, 1, ptr_addr(&info[0]), 0, ptr_addr(&handle[0])), "vkCreateGraphicsPipelines");
    p.variants[key] = handle[0];
    handle[0]
}

def bind(d: Driver, b: Batch, p: Program, data: [f32], textures: [long]) -> Result<void, Error> {
    if !p.vectors && !p.samplers { return; }
    let layout: [long; 1] = [p.bindings];
    let allocation: [long; 5] = [34, 0, b.descriptors, 1, ptr_addr(&layout[0])];
    let sets: [long; 1] = [0];
    try checked(invoke(Op.AllocateDescriptorSets, d.device, ptr_addr(&allocation[0]), ptr_addr(&sets[0])), "vkAllocateDescriptorSets");
    let uniform: [long; 3] = [0; 3];
    if p.vectors {
        let size = 16 * p.vectors;
        let slot = try reserve(d, b, size);
        copy_bytes(slot.address, ptr_addr(&data[0]), size);
        uniform[0] = slot.handle;
        uniform[1] = slot.offset;
        uniform[2] = size;
    }
    let images: [long; 48] = [0; 48];
    for i in 0..p.samplers {
        let name = textures[i];
        let t = d.targets[abs(name)]!;
        let image = name < 0 ? t.z : t.rgba;
        transition(b, image, READ);
        images[i * 3] = name > 0 && t.linear ? d.linear : d.nearest;
        images[i * 3 + 1] = image.view;
        images[i * 3 + 2] = READ;
    }
    // The sampler declarations are consecutive with identical descriptor
    // type, stage flags and no immutable samplers: one write spans all of them.
    let writes: [long; 16] = [
        35, 0, sets[0], 0, pair(1, 6), 0, ptr_addr(&uniform[0]), 0,
        35, 0, sets[0], 1, pair(p.samplers, 1), ptr_addr(&images[0]), 0, 0
    ];
    let count = p.vectors && p.samplers ? 2 : 1;
    invoke(Op.UpdateDescriptorSets, d.device, count, ptr_addr(&writes[p.vectors ? 0 : 8]), 0, 0);
    invoke(Op.CmdBindDescriptorSets, b.cmd, 0, p.layout, 0, 1, ptr_addr(&sets[0]), 0, 0);
}
