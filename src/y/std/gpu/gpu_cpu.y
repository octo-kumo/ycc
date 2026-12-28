// std/gpu/gpu_cpu.y -- N-core CPU compute backend sharing the std.gpu API via std.par.
import std.par;
import gpu_types as ty;

export { CpuDev, Job, open, close, empty, alloc, copy, run };

type CpuDev = {
    pool: par.Pool,
    threads: long,
    closed: bool,
};

type Job = { nx: long, ny: long, nz: long, group: ty.GroupEntry, inputs: [ty.HostArg] }

def open(threads: long) -> CpuDev {
    let nw = if threads <= 0 { par.threads() } else { threads };
    { pool: par.pool(nw), threads: nw, closed: false }
}

def close(d: CpuDev) -> void {
    if d.closed { return; };
    d.closed = true;
    d.pool.close();
}

def empty() -> ty.HostArg {
    {floats: [], signed: [], unsigned: [], wide: [], doubles: [], flags: []}
}

def alloc(kind: long, n: long) -> ty.HostArg {
    let b = empty()
    if kind == ty.PK_F32 { for i in 0..n { b.floats += 0.0f } }
    else if kind == ty.PK_I32 { for i in 0..n { b.signed += 0 as i32 } }
    else { for i in 0..n { b.unsigned += 0 as u32 } }
    b
}

def copy(src: ty.HostArg, dst: ty.HostArg, count: long) -> void {
    if len(src.floats) { for i in 0..count { dst.floats[i] = src.floats[i] } }
    else if len(src.signed) { for i in 0..count { dst.signed[i] = src.signed[i] } }
    else { for i in 0..count { dst.unsigned[i] = src.unsigned[i] } }
}

// A pool worker owns a whole group, even on a one-worker pool. The generated
// entry iterates lanes. Finishing a job orders it before the next dispatch.
def run(d: CpuDev, jobs: [Job]) -> void {
    for job in jobs {
        let plane = job.nx * job.ny
        d.pool.for_range(0, plane * job.nz, i => {
            job.group(i % job.nx, (i / job.nx) % job.ny, i / plane, job.inputs)
        })
    }
}
