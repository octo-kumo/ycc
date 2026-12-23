// ── Chan<T> (bounded MPMC channel) ──────────────────────────────────────

type Chan<T> = {
    buf: [T],
    cap_val: long,
    head: long,
    count: long,
    closed: bool,
    mu: mutex,
    free_sem: sem,
    used_sem: sem
};

/** Create a bounded FIFO channel with capacity `cap` (minimum 1). */
def new Chan<T>(cap: long) {
    let c = if (cap < 1) { 1 } else { cap };
    {
        buf: [],
        cap_val: c,
        head: 0,
        count: 0,
        closed: false,
        mu: mutex(),
        free_sem: sem(c),
        used_sem: sem(0)
    }
};

def (ch: Chan<T>) len() -> long {
    lock(ch.mu, def () -> long { ch.count })
};

def (ch: Chan<T>) is_closed() -> bool {
    lock(ch.mu, def () -> bool { ch.closed })
};

/** Send `item`, blocking while full. Returns false if the channel is closed. */
def (ch: Chan<T>) send(item: T) -> bool {
    wait(ch.free_sem);
    let ok = lock(ch.mu, def () -> bool {
        if (ch.closed) { return false; };
        if (len(ch.buf) < ch.cap_val) {
            ch.buf += item;
        } else {
            let idx = (ch.head + ch.count) % ch.cap_val;
            ch.buf[idx] = item;
        };
        ch.count = ch.count + 1;
        true
    });
    if (!ok) {
        post(ch.free_sem);
        return false;
    };
    post(ch.used_sem);
    true
};

/** Receive the next item, blocking while empty. Returns none once closed and drained. */
def (ch: Chan<T>) recv() -> T? {
    wait(ch.used_sem);
    let out: T? = lock(ch.mu, def () -> T? {
        if (ch.count == 0) { return none; };
        let v = ch.buf[ch.head];
        ch.head = (ch.head + 1) % ch.cap_val;
        ch.count = ch.count - 1;
        if (ch.count == 0 && len(ch.buf) == ch.cap_val) {
            ch.head = 0;
            ch.buf = [];
        };
        some(v)
    });
    if (out == none) {
        post(ch.used_sem);
        return none;
    };
    post(ch.free_sem);
    out
};

/** Close the channel and wake all blocked senders and receivers. */
def (ch: Chan<T>) close() -> void {
    let was_open = lock(ch.mu, def () -> bool {
        if (ch.closed) { return false; };
        ch.closed = true;
        true
    });
    if (was_open) {
        post(ch.free_sem);
        post(ch.used_sem);
    };
};

// ── SyncMap<K, V> (mutex-guarded map) ───────────────────────────────────

type SyncMap<K, V> = { mu: mutex, data: { K => V } };

/** Create an empty thread-safe map. */
def new SyncMap<K, V>() {
    let m: { K => V } = {};
    { mu: mutex(), data: m }
};

def (m: SyncMap<K, V>) len() -> long {
    lock(m.mu, def () -> long { len(m.data) })
};

def (m: SyncMap<K, V>) has(k: K) -> bool {
    lock(m.mu, def () -> bool { k in m.data })
};

def (m: SyncMap<K, V>) get(k: K) -> V? {
    lock(m.mu, def () -> V? { m.data[k] })
};

def (m: SyncMap<K, V>) set(k: K, v: V) -> void {
    lock(m.mu, def () -> long {
        m.data[k] = v;
        0
    });
};

def (m: SyncMap<K, V>) remove(k: K) -> V? {
    lock(m.mu, def () -> V? { m.data.remove(k) })
};

def (m: SyncMap<K, V>) clear() -> void {
    lock(m.mu, def () -> long {
        m.data.clear();
        0
    });
};
