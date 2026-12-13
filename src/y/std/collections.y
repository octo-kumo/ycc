// Numeric priority queues and disjoint sets for indexed graphs.
export {
    Queue, Entry, queue_new, queue_push, queue_pop, queue_peek, queue_len,
    DSU, dsu_new, dsu_find, dsu_union, dsu_same, dsu_size, dsu_sets
};

/** A min-priority queue of long pairs. Entries with equal keys have no
specified order. Parallel arrays avoid per-entry allocation on insertion. */
type Queue = { keys: [long], vals: [long] };
type Entry = { key: long, val: long };

def queue_new() -> Queue { { keys: [], vals: [] } };
def queue_len(q: Queue) -> long { len(q.keys) };

/** Insert a pair in O(log n). */
def queue_push(q: Queue, key: long, val: long) -> void {
    let i = len(q.keys);
    q.keys += key;
    q.vals += val;
    while (i > 0) {
        let p = (i - 1) / 2;
        if (q.keys[p] <= key) { break; };
        q.keys[i] = q.keys[p];
        q.vals[i] = q.vals[p];
        i = p;
    };
    q.keys[i] = key;
    q.vals[i] = val;
};

/** Return the least pair by key, or none for an empty queue. */
def queue_peek(q: Queue) -> Entry? {
    if (len(q.keys) == 0) { return none; };
    some({ key: q.keys[0], val: q.vals[0] })
};

/** Remove the least pair by key in O(log n), or return none when empty. */
def queue_pop(q: Queue) -> Entry? {
    let top = queue_peek(q);
    if (top == none) { return none; };
    let key = q.keys.pop();
    let val = q.vals.pop();
    let n = len(q.keys);
    if (n == 0) { return top; };
    let i = 0;
    while (2 * i + 1 < n) {
        let child = 2 * i + 1;
        if (child + 1 < n && q.keys[child + 1] < q.keys[child]) { child++; };
        if (key <= q.keys[child]) { break; };
        q.keys[i] = q.keys[child];
        q.vals[i] = q.vals[child];
        i = child;
    };
    q.keys[i] = key;
    q.vals[i] = val;
    top
};

/** Disjoint sets over 0..n-1, with path halving and union by size. */
type DSU = { parent: [long], size: [long], sets: long };

/** Start with one set per element. */
def dsu_new(n: long) -> DSU {
    let d: DSU = { parent: [], size: [], sets: n };
    for i in 0..n {
        d.parent += i;
        d.size += 1;
    };
    d
};

/** The representative of the set containing x. */
def dsu_find(d: DSU, x: long) -> long {
    let v = x;
    while (d.parent[v] != v) {
        d.parent[v] = d.parent[d.parent[v]];
        v = d.parent[v];
    };
    v
};

/** Merge two sets. False if they were already one. */
def dsu_union(d: DSU, a: long, b: long) -> bool {
    let x = dsu_find(d, a);
    let y = dsu_find(d, b);
    if (x == y) { return false; };
    if (d.size[x] < d.size[y]) {
        let t = x;
        x = y;
        y = t;
    };
    d.parent[y] = x;
    d.size[x] += d.size[y];
    d.sets--;
    true
};

def dsu_same(d: DSU, a: long, b: long) -> bool { dsu_find(d, a) == dsu_find(d, b) };
def dsu_size(d: DSU, x: long) -> long { d.size[dsu_find(d, x)] };
def dsu_sets(d: DSU) -> long { d.sets };
