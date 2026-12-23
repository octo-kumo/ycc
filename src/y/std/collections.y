// std/collections.y — non-generic indexed collections: Queue, DSU, BitSet.
// Generic collections (Heap<T>, Deque<T>, Ring<T>, TreeMap<K, V>, TreeSet<T>,
// LruCache<K, V>) and map/filter/fold live in collections.generic.y.

export {
    Queue, Entry, DSU, BitSet, BitSetIter,
    len, is_empty, push, pop, peek,
    find, union, same, size, sets,
    set, clear, toggle, has, count, and_with, or_with, iter, next
};

/** A min-priority queue of long pairs. Entries with equal keys have no
specified order. Parallel arrays avoid per-entry allocation on insertion. */
type Queue = { keys: [long], vals: [long] };
type Entry = { key: long, val: long };

/** Create an empty min-priority queue. */
def new Queue() { { keys: [], vals: [] } };

/** Number of pairs in the queue. */
def (q: Queue) len() -> long { q.keys.length };

/** True when the queue has no entries. */
def (q: Queue) is_empty() -> bool { q.keys.length == 0 };

/** Insert a pair in O(log n). */
def (q: Queue) push(key: long, val: long) -> void {
    let i = q.keys.length;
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
def (q: Queue) peek() -> Entry? {
    if (q.keys.length == 0) { return none; };
    some({ key: q.keys[0], val: q.vals[0] })
};

/** Remove the least pair by key in O(log n), or return none when empty. */
def (q: Queue) pop() -> Entry? {
    let top = q.peek();
    if (top == none) { return none; };
    let key = q.keys.pop()!;
    let val = q.vals.pop()!;
    let n = q.keys.length;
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
type DSU = { parent: [long], sizes: [long], count: long };

/** Start with one set per element. */
def new DSU(n: long) {
    let d: DSU = { parent: [], sizes: [], count: n };
    for i in 0..n {
        d.parent += i;
        d.sizes += 1;
    };
    d
};

/** Total number of elements tracked. */
def (d: DSU) len() -> long { d.parent.length };

/** The representative of the set containing x. */
def (d: DSU) find(x: long) -> long {
    let v = x;
    while (d.parent[v] != v) {
        d.parent[v] = d.parent[d.parent[v]];
        v = d.parent[v];
    };
    v
};

/** Merge two sets. False if they were already one. */
def (d: DSU) union(a: long, b: long) -> bool {
    let x = d.find(a);
    let y = d.find(b);
    if (x == y) { return false; };
    if (d.sizes[x] < d.sizes[y]) {
        let t = x;
        x = y;
        y = t;
    };
    d.parent[y] = x;
    d.sizes[x] += d.sizes[y];
    d.count--;
    true
};

def (d: DSU) same(a: long, b: long) -> bool { d.find(a) == d.find(b) };
def (d: DSU) size(x: long) -> long { d.sizes[d.find(x)] };
def (d: DSU) sets() -> long { d.count };

/** Compact fixed-width bitset over 0..nbits-1 stored in 64-bit words. */
type BitSet = { words: [long], nbits: long };
type BitSetIter = { bs: BitSet, idx: long };

/** Create a zeroed bitset with capacity `nbits`. */
def new BitSet(nbits: long) {
    let n = if (nbits <= 0) { 0 } else { nbits };
    let nw = (n + 63) / 64;
    let words: [long] = [];
    for i in 0..nw { words += 0; };
    { words: words, nbits: n }
};

/** Bit capacity of the set. */
def (b: BitSet) len() -> long { b.nbits };

/** Set bit `i`. Out-of-range indices are ignored. */
def (b: BitSet) set(i: long) -> void {
    if (i < 0 || i >= b.nbits) { return; };
    let w = i >> 6;
    b.words[w] = b.words[w] | (1 << (i & 63));
};

/** Clear bit `i`. Out-of-range indices are ignored. */
def (b: BitSet) clear(i: long) -> void {
    if (i < 0 || i >= b.nbits) { return; };
    let w = i >> 6;
    b.words[w] = b.words[w] & ~(1 << (i & 63));
};

/** Flip bit `i`. Out-of-range indices are ignored. */
def (b: BitSet) toggle(i: long) -> void {
    if (i < 0 || i >= b.nbits) { return; };
    let w = i >> 6;
    b.words[w] = b.words[w] ^ (1 << (i & 63));
};

/** Test bit `i` (supports `i in bs`). */
def (b: BitSet) has(i: long) -> bool {
    if (i < 0 || i >= b.nbits) { return false; };
    ((b.words[i >> 6] >>> (i & 63)) & 1) != 0
};

/** Number of set bits (population count). */
def (b: BitSet) count() -> long {
    let total = 0;
    for w in b.words {
        let v = w;
        while (v != 0) {
            v = v & (v - 1);
            total++;
        };
    };
    total
};

/** Bitwise AND in place against `other`. */
def (b: BitSet) and_with(other: BitSet) -> void {
    let n = if (b.words.length < other.words.length) { b.words.length } else { other.words.length };
    for i in 0..n { b.words[i] = b.words[i] & other.words[i]; };
    for i in n..b.words.length { b.words[i] = 0; };
};

/** Bitwise OR in place against `other`. */
def (b: BitSet) or_with(other: BitSet) -> void {
    let n = if (b.words.length < other.words.length) { b.words.length } else { other.words.length };
    for i in 0..n { b.words[i] = b.words[i] | other.words[i]; };
};

/** Iterate over set bit indices in ascending order. */
def (b: BitSet) iter() -> BitSetIter { { bs: b, idx: 0 } };

def (it: BitSetIter) next() -> long? {
    while (it.idx < it.bs.nbits) {
        let i = it.idx;
        it.idx = i + 1;
        if (it.bs.has(i)) { return some(i); };
    };
    none
};
