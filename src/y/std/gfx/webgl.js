// std/gfx/webgl.js -- the WebGL 2 driver behind gfx.web.y. Like the Vulkan backend it
// works on whole operations: one host call per draw, one per buffer or texture upload.
// The Y side validates ownership, sizes and layouts; integer IDs are local to a device.
(() => {
  const host = globalThis.__ywebHost;
  if (!host || typeof host.register !== 'function' || typeof document === 'undefined') return 'no';
  if (host.hostSym('gfx.open')) return 'ok';
  const utf8 = new TextDecoder(), toUtf8 = new TextEncoder();
  // ?gfx=check asks WebGL for an error after every operation. That waits for
  // the GPU process, so ordinary runs only check allocations and links.
  const checking = new URLSearchParams(location.search).get('gfx') === 'check';
  const devices = new Map();
  let serial = 1, problem = '';
  let heap = null, u8 = null, i32 = null, u32 = null, f32 = null;
  const stats = globalThis.__ygfx = { calls: 0, draws: 0, uploads: 0, bytes: 0, presents: 0, latency: 0, lose: null };

  class Failure extends Error { constructor(code, message) { super(message); this.code = code; } }
  function views() {
    if (heap === host.memory.buffer) return;
    heap = host.memory.buffer; // replaced whenever wasm memory grows
    u8 = new Uint8Array(heap); i32 = new Int32Array(heap); u32 = new Uint32Array(heap); f32 = new Float32Array(heap);
  }
  const text = (p, n) => utf8.decode(u8.slice(p, p + n));
  const put = (p, values) => { new BigInt64Array(heap, p, values.length).set(values.map(BigInt)); };
  function reject(e) { problem = (e.code || 'webgl') + '\n' + (e.message || e); return -1; }

  const REASON = { 0x500: 'invalid enum', 0x501: 'invalid value', 0x502: 'invalid operation', 0x505: 'out of memory', 0x506: 'invalid framebuffer' };
  function verify(d, action) {
    if (d.gl.isContextLost()) throw new Failure('lost', 'WebGL context lost');
    const code = d.gl.getError();
    if (code) throw new Failure('webgl', `${action}: WebGL ${REASON[code] || 'error ' + code}`);
  }

  // Register fn(device, ...numbers). Negative results carry a gfx.error text.
  function on(name, fn) {
    host.register('gfx.' + name, (args) => {
      stats.calls++;
      try {
        views();
        const d = devices.get(Number(args[0]));
        if (!d) throw new Failure('closed', 'graphics device closed');
        if (d.lost) throw new Failure('lost', 'WebGL context lost');
        const r = fn(d, ...args.slice(1).map(Number));
        if (checking && name !== 'link') verify(d, name);
        return r && r.then ? r.catch(reject) : r || 0;
      } catch (e) { return reject(e); }
    });
  }

  // ---- cached state: nothing else draws with this context ----
  function useTarget(d, t) {
    if (d.fbo === t) return;
    d.fbo = t;
    d.gl.bindFramebuffer(d.gl.FRAMEBUFFER, t.fbo);
    d.gl.viewport(0, 0, t.w, t.h);
  }
  function useArray(d, vao) { if (d.vao !== vao) { d.vao = vao; d.gl.bindVertexArray(vao); } }
  function useProgram(d, p) { if (d.program !== p) { d.program = p; d.gl.useProgram(p.handle); } }
  function toggle(d, key, cap, enabled) {
    if (d[key] === enabled) return;
    d[key] = enabled;
    if (enabled) d.gl.enable(cap); else d.gl.disable(cap);
  }
  function depthMask(d, enabled) { if (d.mask !== enabled) { d.mask = enabled; d.gl.depthMask(enabled); } }
  function useTexture(d, unit, name) {
    if (d.units[unit] === name) return;
    d.units[unit] = name;
    if (d.unit !== unit) { d.unit = unit; d.gl.activeTexture(d.gl.TEXTURE0 + unit); }
    d.gl.bindTexture(d.gl.TEXTURE_2D, name);
  }
  const sampled = (d, name) => (name < 0 ? d.targets.get(-name).z : d.targets.get(name).rgba);

  // ---- devices ----
  // window, out, text buffer and room -> id; limits in out; renderer, vendor and version as lines
  host.register('gfx.open', (args) => {
    try {
      views();
      const [windowed, out, to, room] = args.map(Number);
      const win = globalThis.__ywindow;
      const canvas = windowed ? win && win.canvas : document.createElement('canvas');
      if (!canvas) throw new Failure('unsupported', 'no browser window');
      const gl = canvas.getContext('webgl2', {
        alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'high-performance',
      });
      if (!gl || gl.isContextLost()) {
        throw new Failure('unsupported', 'WebGL 2 is unavailable. Turn on hardware acceleration or update this browser and its graphics driver.');
      }
      const d = {
        gl, canvas, windowed: !!windowed, lost: false, abort: new AbortController(),
        targets: new Map(), meshes: new Map(), streams: new Map(), programs: new Map(),
        fbo: null, vao: null, program: null, mask: true, units: [], unit: 0, equal: false,
        depth: false, blend: false, cull: false, bias: 0, fence: null, latency: 0,
        parallel: gl.getExtension('KHR_parallel_shader_compile'),
      };
      canvas.addEventListener('webglcontextlost', () => { d.lost = true; }, { signal: d.abort.signal });
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.pixelStorei(gl.PACK_ALIGNMENT, 1);
      gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      const id = serial++;
      devices.set(id, d);
      // Firefox names the GPU directly and warns about the extension; others mask it.
      const masked = /^WebKit/.test(gl.getParameter(gl.RENDERER)), info = masked && gl.getExtension('WEBGL_debug_renderer_info');
      const names = [gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER),
        gl.getParameter(info ? info.UNMASKED_VENDOR_WEBGL : gl.VENDOR), gl.getParameter(gl.VERSION)];
      const line = toUtf8.encode(names.map((s) => String(s).replace(/\n/g, ' ')).join('\n')).subarray(0, room);
      u8.set(line, to);
      const [vw, vh] = gl.getParameter(gl.MAX_VIEWPORT_DIMS);
      put(out, [Math.min(gl.getParameter(gl.MAX_TEXTURE_SIZE), gl.getParameter(gl.MAX_RENDERBUFFER_SIZE), vw, vh),
        gl.getParameter(gl.MAX_VERTEX_ATTRIBS), gl.getParameter(gl.MAX_TEXTURE_IMAGE_UNITS),
        gl.getExtension('EXT_color_buffer_float') ? 1 : 0, line.length]);
      stats.lose = () => { const x = gl.getExtension('WEBGL_lose_context'); if (x) x.loseContext(); };
      return id;
    } catch (e) { return reject(e); }
  });
  host.register('gfx.error', (args) => {
    views();
    const line = toUtf8.encode(problem).subarray(0, Number(args[1]));
    u8.set(line, Number(args[0]));
    return line.length;
  });
  host.register('gfx.close', (args) => {
    const d = devices.get(Number(args[0]));
    if (!d) return 0;
    devices.delete(Number(args[0]));
    d.abort.abort();
    const { gl } = d;
    for (const p of d.programs.values()) gl.deleteProgram(p.handle);
    for (const id of [...d.streams.keys()]) dropStream(d, id);
    for (const id of [...d.meshes.keys()]) dropMesh(d, id);
    for (const t of d.targets.values()) dropTarget(d, t);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    // A window's canvas cannot get a second context; leave its context usable.
    const lose = !d.windowed && gl.getExtension('WEBGL_lose_context');
    if (lose) lose.loseContext();
    return 0;
  });
  on('ready', (d) => d.latency);
  // Time from the end of a frame's commands until the GPU has finished them,
  // one frame at a time. A fence only changes between tasks, so poll it.
  function measure(d) {
    if (d.fence) return;
    const { gl } = d, start = performance.now();
    d.fence = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0);
    gl.flush();
    const poll = () => {
      if (d.lost || d.abort.signal.aborted) return;
      if (gl.getSyncParameter(d.fence, gl.SYNC_STATUS) !== gl.SIGNALED) { setTimeout(poll, 1); return; }
      gl.deleteSync(d.fence);
      d.fence = null;
      d.latency = stats.latency = Math.round(1000 * (performance.now() - start));
    };
    setTimeout(poll, 1);
  }
  // readPixels waits for the GPU; finish alone does not in every browser.
  on('finish', (d) => {
    const { gl } = d;
    gl.finish();
    if (d.targets.size) {
      useTarget(d, d.targets.values().next().value);
      gl.readPixels(0, 0, 1, 1, gl.RGBA, d.fbo.float ? gl.FLOAT : gl.UNSIGNED_BYTE, d.fbo.float ? new Float32Array(4) : new Uint8Array(4));
    }
    verify(d, 'finish workload');
  });

  // ---- color and depth attachments ----
  function storage(d, format, w, h) {
    const { gl } = d, name = gl.createTexture();
    useTexture(d, 0, name);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST],
      [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.texStorage2D(gl.TEXTURE_2D, 1, format, w, h);
    return name;
  }
  function dropTarget(d, t) {
    d.gl.deleteFramebuffer(t.fbo);
    d.gl.deleteTexture(t.rgba);
    if (t.sampled) d.gl.deleteTexture(t.z); else d.gl.deleteRenderbuffer(t.z);
    d.units = d.units.map((u) => (u === t.rgba || u === t.z ? undefined : u));
    if (d.fbo === t) d.fbo = null;
  }
  on('target', (d, w, h, sampled, float) => {
    const { gl } = d;
    const t = { w, h, sampled: !!sampled, float: !!float, fbo: gl.createFramebuffer(), rgba: null, z: null };
    t.rgba = storage(d, float ? gl.RGBA32F : gl.RGBA8, w, h);
    t.z = sampled ? storage(d, gl.DEPTH_COMPONENT24, w, h) : gl.createRenderbuffer();
    useTarget(d, t);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t.rgba, 0);
    if (sampled) gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, t.z, 0);
    else {
      gl.bindRenderbuffer(gl.RENDERBUFFER, t.z);
      gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, w, h);
      gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, t.z);
    }
    const status = gl.checkFramebufferStatus(gl.FRAMEBUFFER);
    try {
      verify(d, 'allocate color + depth24');
      if (status !== gl.FRAMEBUFFER_COMPLETE) throw new Failure(float ? 'unsupported' : 'framebuffer', 'incomplete framebuffer: ' + status);
    } catch (e) { dropTarget(d, t); throw e; }
    const id = serial++;
    d.targets.set(id, t);
    return id;
  });
  on('release', (d, id) => { dropTarget(d, d.targets.get(id)); d.targets.delete(id); });
  on('clear', (d, id, color) => {
    const { gl } = d;
    useTarget(d, d.targets.get(id));
    depthMask(d, true);
    gl.clearBufferfv(gl.COLOR, 0, [16, 8, 0, 24].map((s) => (color / 2 ** s & 255) / 255));
    gl.clearBufferfv(gl.DEPTH, 0, [1]);
  });
  on('linear', (d, id, enabled) => {
    const { gl } = d;
    useTexture(d, 0, d.targets.get(id).rgba);
    if (d.unit !== 0) { d.unit = 0; gl.activeTexture(gl.TEXTURE0); }
    for (const k of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, k, enabled ? gl.LINEAR : gl.NEAREST);
  });
  // CPU images are top first, textures bottom first.
  function flipped(from, row, h) {
    const out = new Uint8Array(row * h);
    for (let y = 0; y < h; y++) out.set(from.subarray(row * y, row * (y + 1)), row * (h - 1 - y));
    return out;
  }
  on('upload', (d, id, x, y, w, h, from) => {
    const { gl } = d;
    useTexture(d, 0, d.targets.get(id).rgba);
    if (d.unit !== 0) { d.unit = 0; gl.activeTexture(gl.TEXTURE0); }
    gl.texSubImage2D(gl.TEXTURE_2D, 0, x, y, w, h, gl.RGBA, gl.UNSIGNED_BYTE, flipped(u8.subarray(from, from + 4 * w * h), 4 * w, h));
    stats.uploads++; stats.bytes += 4 * w * h;
  });
  on('capture', (d, id, to) => {
    const { gl } = d, t = d.targets.get(id), image = new Uint8Array(4 * t.w * t.h);
    useTarget(d, t);
    gl.readPixels(0, 0, t.w, t.h, gl.RGBA, gl.UNSIGNED_BYTE, image);
    verify(d, 'capture');
    u8.set(flipped(image, 4 * t.w, t.h), to);
  });
  // Target 0 is the page's canvas, resized here so it never shows a cleared frame.
  on('blit', (d, from, to, w, h, depth) => {
    const { gl } = d, src = d.targets.get(from), dst = to ? d.targets.get(to).fbo : null;
    if (!to && (d.canvas.width !== w || d.canvas.height !== h)) { d.canvas.width = w; d.canvas.height = h; }
    depthMask(d, true);
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, src.fbo);
    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, dst);
    gl.blitFramebuffer(0, 0, src.w, src.h, 0, 0, w, h, depth ? gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT : gl.COLOR_BUFFER_BIT, gl.NEAREST);
    d.fbo = null;
    if (!to) { stats.presents++; measure(d); if (globalThis.__ywindow) globalThis.__ywindow.paint(); }
  });

  // ---- indexed geometry ----
  // layout points at i64 component counts; locations are consecutive.
  function attributes(gl, layout, first, divisor) {
    const step = 4 * layout.reduce((a, b) => a + b, 0);
    let offset = 0;
    layout.forEach((n, i) => {
      gl.enableVertexAttribArray(first + i);
      gl.vertexAttribPointer(first + i, n, gl.FLOAT, false, step, offset);
      if (divisor) gl.vertexAttribDivisor(first + i, 1);
      offset += 4 * n;
    });
  }
  const shape = (p, n) => Array.from({ length: n }, (_, i) => i32[(p >>> 2) + 2 * i]);
  function dropMesh(d, id) {
    const { gl } = d, m = d.meshes.get(id);
    d.meshes.delete(id);
    for (const s of d.streams.values()) if (s.mesh === m) { gl.deleteVertexArray(s.vao); s.mesh = s.vao = null; }
    gl.deleteVertexArray(m.vao);
    gl.deleteBuffer(m.vertices);
    gl.deleteBuffer(m.indices);
    d.vao = null;
  }
  function dropStream(d, id) {
    const s = d.streams.get(id);
    d.streams.delete(id);
    if (s.vao) d.gl.deleteVertexArray(s.vao);
    d.gl.deleteBuffer(s.buffer);
    d.vao = null;
  }
  on('mesh', (d, vertices, n, elements, count, layout, parts) => {
    const { gl } = d;
    const m = { count, layout: shape(layout, parts), vao: gl.createVertexArray(), vertices: gl.createBuffer(), indices: gl.createBuffer() };
    useArray(d, m.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, m.vertices);
    gl.bufferData(gl.ARRAY_BUFFER, f32, gl.STATIC_DRAW, vertices >>> 2, n);
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, m.indices);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, u32, gl.STATIC_DRAW, elements >>> 2, count);
    attributes(gl, m.layout, 0, false);
    stats.uploads++; stats.bytes += 4 * (n + count);
    const id = serial++;
    d.meshes.set(id, m);
    try { verify(d, 'upload indexed triangles'); } catch (e) { dropMesh(d, id); throw e; }
    return id;
  });
  on('drop_mesh', dropMesh);
  on('stream', (d, layout, parts) => {
    const id = serial++;
    d.streams.set(id, { layout: shape(layout, parts), buffer: d.gl.createBuffer(), room: 0, mesh: null, vao: null });
    return id;
  });
  on('drop_stream', dropStream);
  on('update', (d, id, from, n) => {
    const { gl } = d, s = d.streams.get(id);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.buffer);
    if (n > s.room) {
      gl.bufferData(gl.ARRAY_BUFFER, f32, gl.DYNAMIC_DRAW, from >>> 2, n);
      s.room = n;
    } else gl.bufferSubData(gl.ARRAY_BUFFER, 0, f32, from >>> 2, n);
    stats.uploads++; stats.bytes += 4 * n;
  });
  // One private vertex array per stream, rebuilt when it moves to another mesh.
  function batch(d, m, s) {
    const { gl } = d;
    if (s.mesh === m) return s.vao;
    if (s.vao) { gl.deleteVertexArray(s.vao); d.vao = null; }
    s.mesh = m;
    s.vao = gl.createVertexArray();
    useArray(d, s.vao);
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, m.indices);
    gl.bindBuffer(gl.ARRAY_BUFFER, m.vertices);
    attributes(gl, m.layout, 0, false);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.buffer);
    attributes(gl, s.layout, m.layout.length, true);
    return s.vao;
  }

  // ---- programs ----
  function compile(d, kind, source) {
    const s = d.gl.createShader(kind);
    d.gl.shaderSource(s, source);
    d.gl.compileShader(s);
    return s;
  }
  // Keep the page alive while the browser compiles in the background.
  const linked = (d, handle) => new Promise((done) => {
    const poll = () => {
      if (d.lost || d.gl.getProgramParameter(handle, d.parallel.COMPLETION_STATUS_KHR)) done(); else setTimeout(poll, 1);
    };
    poll();
  });
  const WIDTH = { 0x1406: 1, 0x8b50: 2, 0x8b51: 3, 0x8b52: 4 };
  function reflect(d, p, layout, declared, units) {
    const { gl } = d, { handle } = p;
    for (let i = 0; i < gl.getProgramParameter(handle, gl.ACTIVE_ATTRIBUTES); i++) {
      const a = gl.getActiveAttrib(handle, i);
      if (a.name.startsWith('gl_')) continue;
      const width = WIDTH[a.type], location = gl.getAttribLocation(handle, a.name);
      if (!width || a.size !== 1) throw new Failure('layout', `unsupported vertex input ${a.name}; use float or vec2/3/4`);
      if (layout[location] !== width) {
        throw new Failure('layout', `incompatible vertex input ${a.name} at location ${location}; expected ${width} f32 components`);
      }
    }
    useProgram(d, p);
    let highest = -1;
    for (let i = 0; i < gl.getProgramParameter(handle, gl.ACTIVE_UNIFORMS); i++) {
      const u = gl.getActiveUniform(handle, i), location = gl.getUniformLocation(handle, u.name);
      const index = /^u_texture(0|[1-9][0-9]*)$/.exec(u.name);
      if ((u.name === 'u_data[0]' || u.name === 'u_data') && u.type === gl.FLOAT_VEC4) { p.data = location; p.vectors = u.size; }
      else if (index && u.type === gl.SAMPLER_2D && u.size === 1) {
        if (Number(index[1]) >= units) throw new Failure('uniform', 'invalid sampler: ' + u.name);
        // A driver may drop a uniform the browser still lists. Its null
        // location is a no-op here and in draw.
        gl.uniform1i(location, Number(index[1]));
        highest = Math.max(highest, Number(index[1]));
        p.samplers++;
      } else throw new Failure('uniform', 'unsupported uniform: ' + u.name);
    }
    if (declared) p.samplers = highest + 1;
    else if (highest + 1 !== p.samplers) throw new Failure('uniform', 'active samplers must start at u_texture0 without gaps');
  }
  // flags: 1 depth, 2 blend, 4 write depth, 8 EQUAL, 16 cull back, 32 declared layout
  on('link', async (d, vertex, vn, fragment, fn, layout, parts, flags, bias, units, out) => {
    const { gl } = d, form = shape(layout, parts);
    const vs = compile(d, gl.VERTEX_SHADER, text(vertex, vn)), fs = compile(d, gl.FRAGMENT_SHADER, text(fragment, fn));
    const handle = gl.createProgram();
    gl.attachShader(handle, vs);
    gl.attachShader(handle, fs);
    gl.linkProgram(handle);
    if (d.parallel) await linked(d, handle);
    const p = {
      handle, data: null, vectors: 0, samplers: 0, depth: !!(flags & 1), blend: !!(flags & 2), write: !!(flags & 4),
      equal: !!(flags & 8), cull: !!(flags & 16), bias: new Float32Array(new Int32Array([bias]).buffer)[0],
    };
    try {
      if (gl.isContextLost()) throw new Failure('lost', 'WebGL context lost');
      if (!gl.getProgramParameter(handle, gl.LINK_STATUS)) {
        for (const [s, label] of [[vs, 'vertex'], [fs, 'fragment']]) {
          if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Failure('shader', label + ': ' + gl.getShaderInfoLog(s));
        }
        throw new Failure('link', 'link: ' + gl.getProgramInfoLog(handle));
      }
      reflect(d, p, form, flags & 32, units);
      verify(d, 'reflect pipeline');
    } catch (e) {
      gl.deleteProgram(handle);
      d.program = null;
      throw e;
    } finally { gl.deleteShader(vs); gl.deleteShader(fs); }
    views();
    put(out, [p.vectors, p.samplers]);
    const id = serial++;
    d.programs.set(id, p);
    return id;
  });
  on('drop_program', (d, id) => {
    d.gl.deleteProgram(d.programs.get(id).handle);
    d.programs.delete(id);
    d.program = null;
  });

  // One packed block of i64: device, target, program, mesh, stream, instances,
  // uniforms, textures (i64 names, negative for a depth attachment) and their count.
  host.register('gfx.draw', (args) => {
    stats.calls++;
    stats.draws++;
    views();
    const a = Number(args[0]) >>> 2, d = devices.get(i32[a]);
    if (!d) return reject(new Failure('closed', 'graphics device closed'));
    if (d.lost) return reject(new Failure('lost', 'WebGL context lost'));
    const { gl } = d, p = d.programs.get(i32[a + 4]), m = d.meshes.get(i32[a + 6]), stream = i32[a + 8];
    useTarget(d, d.targets.get(i32[a + 2]));
    depthMask(d, p.write);
    toggle(d, 'cull', gl.CULL_FACE, p.cull);
    toggle(d, 'depth', gl.DEPTH_TEST, p.depth);
    toggle(d, 'blend', gl.BLEND, p.blend);
    if (p.depth && d.equal !== p.equal) { d.equal = p.equal; gl.depthFunc(p.equal ? gl.EQUAL : gl.LESS); }
    if (d.bias !== p.bias) {
      toggle(d, 'offset', gl.POLYGON_OFFSET_FILL, p.bias !== 0);
      gl.polygonOffset(0, p.bias);
      d.bias = p.bias;
    }
    useProgram(d, p);
    if (p.vectors) gl.uniform4fv(p.data, f32, i32[a + 12] >>> 2, 4 * p.vectors);
    const names = i32[a + 14] >>> 2;
    for (let i = 0, n = i32[a + 16]; i < n; i++) useTexture(d, i, sampled(d, i32[names + 2 * i]));
    useArray(d, stream ? batch(d, m, d.streams.get(stream)) : m.vao);
    if (stream) gl.drawElementsInstanced(gl.TRIANGLES, m.count, gl.UNSIGNED_INT, 0, i32[a + 10]);
    else gl.drawElements(gl.TRIANGLES, m.count, gl.UNSIGNED_INT, 0);
    if (checking) { try { verify(d, 'draw indexed triangles'); } catch (e) { return reject(e); } }
    return 0;
  });
  return 'ok';
})()
