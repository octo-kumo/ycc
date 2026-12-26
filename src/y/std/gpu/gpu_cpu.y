// std/gpu/gpu_cpu.y -- N-core CPU compute backend sharing the std.gpu API via std.par.
import std.par;

export { CpuDev, CpuBuf, open, close, alloc_bytes, upload_bytes, read_bytes, copy_bytes };

type CpuDev = {
    pool: par.Pool,
    threads: long,
    closed: bool,
};

type CpuBuf = {
    data: [byte],
    nbytes: long,
};

def open(threads: long) -> CpuDev {
    let nw = if threads <= 0 { par.threads() } else { threads };
    { pool: par.pool(nw), threads: nw, closed: false }
}

def close(d: CpuDev) -> void {
    if d.closed { return; };
    d.closed = true;
    d.pool.close();
}

def alloc_bytes(nbytes: long) -> CpuBuf {
    let out: [byte] = [];
    for i in 0..nbytes { out += 0 as byte; };
    { data: out, nbytes: nbytes }
}

def upload_bytes(src: [byte]) -> CpuBuf {
    // The public upload has already packed its own private copy.
    { data: src, nbytes: len(src) }
}

def read_bytes(b: CpuBuf) -> [byte] { b.data }

def copy_bytes(src: CpuBuf, dst: CpuBuf, nbytes: long) -> void {
    let n = min(nbytes, min(len(src.data), len(dst.data)));
    for i in 0..n { dst.data[i] = src.data[i]; };
}
