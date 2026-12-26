// std/gpu/gpu_web.js -- WebGPU compute bridge loaded by gpu_web.y via web.eval.
(() => {
  const host = globalThis.__ywebHost;
  if (!host || typeof host.register !== 'function' || typeof navigator === 'undefined' || !navigator.gpu) return 'no';
  const devices = new Map();
  let nextId = 1;
  const bytes = (p, n) => new Uint8Array(host.memory.buffer, p, n);

  // The host translates rejected calls to -EIO. Pop both scopes before yielding
  // so another green thread's WebGPU operations cannot enter this call's scopes.
  async function checked(device, issue) {
    device.pushErrorScope('out-of-memory');
    device.pushErrorScope('validation');
    try {
      return issue();
    } finally {
      const errors = await Promise.all([device.popErrorScope(), device.popErrorScope()]);
      for (const error of errors) if (error) throw error;
    }
  }

  host.register('gpu.available', async () => (await navigator.gpu.requestAdapter()) ? 1n : 0n);
  host.register('gpu.open', async () => {
    const adapter = await navigator.gpu.requestAdapter();
    if (!adapter) return -2n;
    const device = await adapter.requestDevice();
    const id = nextId++;
    const ctx = { device, bufs: new Map(), pipes: new Map(), batches: new Map(), fences: new Map(), lost: false };
    device.lost.then(() => { ctx.lost = true; });
    devices.set(id, ctx);
    return BigInt(id);
  });

  host.register('gpu.close', ([handle]) => {
    const id = Number(handle);
    const ctx = devices.get(id);
    if (ctx) {
      devices.delete(id);
      ctx.device.destroy();
    }
    return 0n;
  });

  function register(name, fn) {
    host.register('gpu.' + name, ([handle, ...args]) => {
      const ctx = devices.get(Number(handle));
      return ctx && !ctx.lost ? fn(ctx, ...args.map(Number)) : -1n;
    });
  }

  register('alloc', async ({ device, bufs }, nbytes) => {
    const size = Math.max(4, nbytes);
    if (size > device.limits.maxStorageBufferBindingSize || size > device.limits.maxBufferSize) return -1n;
    const usage = GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST;
    const buf = await checked(device, () => device.createBuffer({ size, usage }));
    const id = nextId++;
    bufs.set(id, buf);
    return BigInt(id);
  });

  register('upload', ({ device, bufs }, id, ptr, size) => checked(device, () => {
    device.queue.writeBuffer(bufs.get(id), 0, bytes(ptr, size));
    return 0n;
  }));

  register('read', async ({ device, bufs }, id, ptr, size) => {
    const staging = device.createBuffer({ size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
    try {
      await checked(device, () => {
        const enc = device.createCommandEncoder();
        enc.copyBufferToBuffer(bufs.get(id), 0, staging, 0, size);
        device.queue.submit([enc.finish()]);
      });
      await staging.mapAsync(GPUMapMode.READ);
      bytes(ptr, size).set(new Uint8Array(staging.getMappedRange()));
      return 0n;
    } finally {
      staging.destroy();
    }
  });

  register('copy', ({ device, bufs }, src, dst, size) => checked(device, () => {
    const enc = device.createCommandEncoder();
    enc.copyBufferToBuffer(bufs.get(src), 0, bufs.get(dst), 0, size);
    device.queue.submit([enc.finish()]);
    return 0n;
  }));

  register('free', ({ bufs }, id) => {
    bufs.get(id).destroy();
    bufs.delete(id);
    return 0n;
  });

  register('pipeline', async ({ device, pipes }, ptr, size, nbufs, pbytes) => {
    if (nbufs > device.limits.maxStorageBuffersPerShaderStage) return -1n;
    const code = new TextDecoder().decode(bytes(ptr, size).slice());
    // Automatic layout drops statically unused parameters, but dispatch binds
    // every declared argument, including those unused by a particular kernel.
    const entries = [];
    for (let binding = 0; binding < nbufs; binding++) {
      entries.push({ binding, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'storage' } });
    }
    if (pbytes) entries.push({ binding: nbufs, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'uniform' } });
    const group = device.createBindGroupLayout({ entries });
    const layout = device.createPipelineLayout({ bindGroupLayouts: [group] });
    const module = device.createShaderModule({ code });
    const pipe = await device.createComputePipelineAsync({ layout, compute: { module, entryPoint: 'main' } });
    const id = nextId++;
    pipes.set(id, pipe);
    return BigInt(id);
  });

  register('begin', ({ device, batches }) => {
    const id = nextId++;
    batches.set(id, { encoder: device.createCommandEncoder(), uniforms: [] });
    return BigInt(id);
  });

  register('dispatch', ({ device, batches, bufs, pipes }, cmd, pid, gx, gy, gz, nbufs, bptr, pptr, pbytes) => checked(device, () => {
    const { encoder, uniforms } = batches.get(cmd);
    const pipe = pipes.get(pid);
    const entries = [];
    const handles = new BigInt64Array(host.memory.buffer, bptr, nbufs);
    for (let i = 0; i < nbufs; i++) {
      entries.push({ binding: i, resource: { buffer: bufs.get(Number(handles[i])) } });
    }
    if (pbytes) {
      const buffer = device.createBuffer({
        size: (pbytes + 15) & ~15, usage: GPUBufferUsage.UNIFORM, mappedAtCreation: true,
      });
      uniforms.push(buffer);
      new Uint8Array(buffer.getMappedRange()).set(bytes(pptr, pbytes));
      buffer.unmap();
      entries.push({ binding: nbufs, resource: { buffer } });
    }
    const group = device.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries });
    const pass = encoder.beginComputePass();
    pass.setPipeline(pipe);
    pass.setBindGroup(0, group);
    pass.dispatchWorkgroups(gx, gy, gz);
    pass.end();
    return 0n;
  }));

  function discard({ batches }, cmd) {
    const batch = batches.get(cmd);
    if (batch) {
      for (const buffer of batch.uniforms) buffer.destroy();
      batches.delete(cmd);
    }
    return 0n;
  }
  register('discard', discard);

  register('submit', (ctx, cmd) => checked(ctx.device, () => {
    const { device, batches, fences } = ctx;
    device.queue.submit([batches.get(cmd).encoder.finish()]);
    discard(ctx, cmd);
    const done = device.queue.onSubmittedWorkDone().then(() => {
      fences.delete(cmd);
      return 0n;
    }, () => -1n);
    fences.set(cmd, done);
    return 0n;
  }));
  register('wait', ({ fences }, cmd) => fences.get(cmd) ?? 0n);
  register('poll', ({ fences }, cmd) => fences.has(cmd) ? 0n : 1n);
  return 'ok';
})()
