// std/sync.y — concurrency primitives and synchronization helpers.
// Generic channel and map types (`Chan<T>`, `SyncMap<K, V>`) live in
// `sync.generic.y` and are available directly under `sync.*`.

export { WaitGroup, done, add, wait };

/** Tracks completion of a dynamic group of concurrent tasks. */
type WaitGroup = { mu: mutex, done_sem: sem, count: long };

/** Create a zero-count wait group. */
def new WaitGroup() {
    { mu: mutex(), done_sem: sem(0), count: 0 }
};

/** Add `delta` (typically positive) to the pending task count. */
def (wg: WaitGroup) add(delta: long) -> void {
    lock(wg.mu, def () -> long {
        wg.count = wg.count + delta;
        if (wg.count <= 0) {
            wg.count = 0;
            post(wg.done_sem);
        };
        0
    });
};

/** Mark one pending task as finished. */
def (wg: WaitGroup) done() -> void {
    lock(wg.mu, def () -> long {
        wg.count = wg.count - 1;
        if (wg.count <= 0) {
            wg.count = 0;
            post(wg.done_sem);
        };
        0
    });
};

/** Block until the pending task count reaches zero. */
def (wg: WaitGroup) wait() -> void {
    let busy = lock(wg.mu, def () -> bool { wg.count > 0 });
    if (busy) { wait(wg.done_sem); };
};
