// std.par -- N-core CPU parallelism: persistent worker pool, lock-free
// chunk claiming, structured scopes. Generic pipelines (ParArr<T>) and
// zero-copy N-D views (View2<T>, View3<T>, View4<T>) live in par.generic.y.

export {
    threads, pool, default_pool,
    each, for_range, for_2d, scope,
    close, run_chunks, spawn,
    Pool, Scope, ParJob,
};

/** Number of usable logical CPU cores (respects sched_getaffinity/cgroups on Linux). */
def threads() -> long {
    let n = os_call("y_os_cpu_count");
    if (n < 1) { 1 } else { n }
}

type ParJob = {
    lo: long,
    hi: long,
    chunk: long,
    next: [long],
    remaining: [long],
    done: sem,
    body: (long, long) -> void,
};

type Pool = {
    n: long,
    mu: mutex,
    wake: [sem],
    job: [ParJob],
    stop: [bool],
    workers: [() -> void],
};

// Claim a bounded interval, never advancing the cursor beyond hi. An
// unconditional fetch-add can wrap even on the final, unsuccessful claim.
def run_job(j: ParJob) -> void {
    let start = j.lo;
    while (start < j.hi) {
        let end = if (start > 9223372036854775807 - j.chunk) { j.hi } else { min(start + j.chunk, j.hi) };
        let prev = atomic_cas(j.next, 0, start, end);
        if (prev == start) {
            j.body(start, end);
            start = end;
        } else {
            start = prev;
        };
    };
    if (atomic_add(j.remaining, 0, -1) == 1) { post(j.done); };
}

def pool_worker(p: Pool, wid: long) -> void {
    while (true) {
        wait(p.wake[wid]);
        // A shutdown wake is sent only when there is no active job.
        if (len(p.job) == 0) { return; };
        run_job(p.job[0]);
    };
}

/** Create a persistent worker pool with `n` threads (`0` = auto-detect cores). */
def pool(n: long) -> Pool {
    let count = if (n == 0) { threads() } else if (n < 1) { 1 } else { n };
    let wakes: [sem] = [];
    for i in 0..count { wakes += sem(0); };
    let p: Pool = {
        n: count,
        mu: mutex(),
        wake: wakes,
        job: [],
        stop: [false],
        workers: [],
    };
    for wid in 1..count {
        p.workers += spawn { pool_worker(p, wid); };
    };
    p
}

let global_pool_mu = mutex();
let global_pool_box: [Pool] = [];

/** Return the lazy process-wide default pool sized to `par.threads()`. */
def default_pool() -> Pool {
    lock(global_pool_mu, () => {
        if (len(global_pool_box) == 0) {
            global_pool_box += pool(threads());
        };
    });
    global_pool_box[0]
}

// Called under p.mu with no active job, never from one of these workers.
def stop_workers(p: Pool) -> void {
    for wid in 1..p.n { post(p.wake[wid]); };
    for worker in p.workers { join worker; };
    p.workers = [];
}

/** Stop background workers after any active job completes. Safe to call
multiple times, including from a callback on this pool. */
def (p: Pool) close() -> void {
    if (p.n <= 1) { return; };
    lock p.mu {
        if (!p.stop[0]) {
            p.stop[0] = true;
            if (len(p.job) == 0) { stop_workers(p); };
        };
    };
}

/** Run `body(start, end)` over contiguous chunks covering `[lo, hi)`. */
def (p: Pool) run_chunks(lo: long, hi: long, chunk_hint: long, body: (long, long) -> void) -> void {
    if (hi <= lo) { return; };
    if (p.n <= 1 || lo == hi - 1) {
        body(lo, hi);
        return;
    };
    let chunk = chunk_hint;
    if (chunk <= 0) {
        // Divide before subtracting: a range can span more than LONG_MAX.
        let slices = p.n * 4;
        chunk = 1 + (hi - 1) / slices - lo / slices;
    } else if (lo > 9223372036854775807 - chunk || lo + chunk >= hi) {
        body(lo, hi);
        return;
    };
    // Hold the mutex only while changing pool state. Callbacks can reenter
    // the pool or request shutdown without blocking any worker.
    let started = lock p.mu {
        if (p.stop[0] || len(p.job) != 0) {
            false
        } else {
            let j: ParJob = {
                lo: lo,
                hi: hi,
                chunk: chunk,
                next: [lo],
                remaining: [p.n],
                done: sem(0),
                body: body,
            };
            p.job += j;
            true
        }
    };
    if (!started) {
        body(lo, hi);
        return;
    };
    let j = p.job[0];
    for wid in 1..p.n { post(p.wake[wid]); };
    run_job(j);
    wait(j.done);
    lock p.mu {
        p.job.pop();
        if (p.stop[0]) { stop_workers(p); };
    };
}

/** Parallel range `[lo, hi)` on this pool. */
def (p: Pool) for_range(lo: long, hi: long, f: (long) -> void) -> void {
    p.run_chunks(lo, hi, 0, (s: long, e: long) => {
        for i in s..e { f(i); };
    });
}

/** Parallel 2D iteration `(x, y)` in `[0, w) x [0, h)` on this pool. */
def (p: Pool) for_2d(w: long, h: long, f: (long, long) -> void) -> void {
    if (w <= 0 || h <= 0) { return; };
    p.run_chunks(0, h, 1, (s: long, e: long) => {
        for y in s..e {
            for x in 0..w { f(x, y); };
        };
    });
}

/** Parallel range `[lo, hi)` using the default pool. */
def for_range(lo: long, hi: long, f: (long) -> void) -> void {
    default_pool().for_range(lo, hi, f);
}

/** Alias for `for_range`. */
def each(lo: long, hi: long, f: (long) -> void) -> void {
    default_pool().for_range(lo, hi, f);
}

/** Parallel 2D iteration `(x, y)` in `[0, w) x [0, h)` using the default pool. */
def for_2d(w: long, h: long, f: (long, long) -> void) -> void {
    default_pool().for_2d(w, h, f);
}

// ── Structured task scopes ─────────────────────────────────────────────────

type Scope = {
    pool: Pool,
    mu: mutex,
    tasks: [() -> void],
};

/** Queue a task onto this scope to execute in parallel before `scope()` returns. */
def (s: Scope) spawn(task: () -> void) -> void {
    lock s.mu { s.tasks += task; };
}

/** Run heterogeneous tasks queued via `s.spawn(...)` in parallel and wait for all. */
def (p: Pool) scope(body: (Scope) -> void) -> void {
    let s: Scope = { pool: p, mu: mutex(), tasks: [] };
    body(s);
    // Tasks may themselves queue children. Only swap batches between
    // dispatches, when all producers from the previous batch have returned.
    while (len(s.tasks) != 0) {
        let tasks = s.tasks;
        s.tasks = [];
        p.run_chunks(0, len(tasks), 1, (lo: long, hi: long) => {
            for i in lo..hi { tasks[i](); };
        });
    };
}

/** Structured parallel scope using the default pool. */
def scope(body: (Scope) -> void) -> void {
    default_pool().scope(body);
}
