// Generic collections with inherent `new T(...)` constructors, receiver
// methods, and collection hooks (`len`, `in`, `for ... in`).

// ── Heap<T> ─────────────────────────────────────────────────────────────

type Heap<T> = { items: [T], less: (T, T) -> bool };

def new Heap<T>(less: (T, T) -> bool) {
    { items: [], less: less }
};

def (h: Heap<T>) len() -> long { len(h.items) };
def (h: Heap<T>) is_empty() -> bool { len(h.items) == 0 };

def (h: Heap<T>) peek() -> T? {
    if (len(h.items) == 0) { return none; };
    some(h.items[0])
};

def (h: Heap<T>) push(item: T) -> void {
    let xs = h.items;
    let i = len(xs);
    xs += item;
    while (i > 0) {
        let p = (i - 1) / 2;
        if (!h.less(item, xs[p])) { break; };
        xs[i] = xs[p];
        i = p;
    };
    xs[i] = item;
};

def (h: Heap<T>) pop() -> T? {
    let xs = h.items;
    if (len(xs) == 0) { return none; };
    let first = xs[0];
    let item = xs.pop()!;
    let n = len(xs);
    if (n == 0) { return some(first); };
    let i = 0;
    while (2 * i + 1 < n) {
        let c = 2 * i + 1;
        if (c + 1 < n && h.less(xs[c + 1], xs[c])) { c++; };
        if (!h.less(xs[c], item)) { break; };
        xs[i] = xs[c];
        i = c;
    };
    xs[i] = item;
    some(first)
};

// ── Deque<T> ────────────────────────────────────────────────────────────

type Deque<T> = { head: [T], tail: [T] };
type DequeIter<T> = { dq: Deque<T>, i: long };

def new Deque<T>() { { head: [], tail: [] } };

def (d: Deque<T>) len() -> long { len(d.head) + len(d.tail) };
def (d: Deque<T>) is_empty() -> bool { len(d.head) + len(d.tail) == 0 };

def (d: Deque<T>) push_back(item: T) -> void { d.tail += item; };
def (d: Deque<T>) push_front(item: T) -> void { d.head += item; };
def (d: Deque<T>) enq(item: T) -> void { d.tail += item; };

def (d: Deque<T>) pop_front() -> T? {
    if (len(d.head) > 0) { return d.head.pop(); };
    if (len(d.tail) == 0) { return none; };
    while (len(d.tail) > 1) {
        d.head += d.tail.pop()!;
    };
    d.tail.pop()
};

def (d: Deque<T>) pop_back() -> T? {
    if (len(d.tail) > 0) { return d.tail.pop(); };
    if (len(d.head) == 0) { return none; };
    while (len(d.head) > 1) {
        d.tail += d.head.pop()!;
    };
    d.head.pop()
};

def (d: Deque<T>) deq() -> T? { d.pop_front() };

def (d: Deque<T>) front() -> T? {
    if (len(d.head) > 0) { return some(d.head[len(d.head) - 1]); };
    if (len(d.tail) > 0) { return some(d.tail[0]); };
    none
};

def (d: Deque<T>) back() -> T? {
    if (len(d.tail) > 0) { return some(d.tail[len(d.tail) - 1]); };
    if (len(d.head) > 0) { return some(d.head[0]); };
    none
};

def (d: Deque<T>) clear() -> void {
    d.head = [];
    d.tail = [];
};

def (d: Deque<T>) iter() -> DequeIter<T> { { dq: d, i: 0 } };

def (it: DequeIter<T>) next() -> T? {
    let nh = len(it.dq.head);
    let nt = len(it.dq.tail);
    if (it.i >= nh + nt) { return none; };
    let v = if (it.i < nh) { it.dq.head[nh - 1 - it.i] } else { it.dq.tail[it.i - nh] };
    it.i = it.i + 1;
    some(v)
};

// ── Ring<T> ─────────────────────────────────────────────────────────────

type Ring<T> = { buf: [T], head: long, count: long, max_cap: long };
type RingIter<T> = { r: Ring<T>, off: long };

def new Ring<T>(cap: long) {
    let c = if (cap < 0) { 0 } else { cap };
    { buf: [], head: 0, count: 0, max_cap: c }
};

def (r: Ring<T>) len() -> long { r.count };
def (r: Ring<T>) cap() -> long { r.max_cap };
def (r: Ring<T>) is_empty() -> bool { r.count == 0 };
def (r: Ring<T>) is_full() -> bool { r.count >= r.max_cap };

def (r: Ring<T>) push(item: T) -> bool {
    if (r.max_cap == 0) { return false; };
    if (len(r.buf) < r.max_cap) {
        r.buf += item;
        r.count = r.count + 1;
        return true;
    };
    if (r.count == r.max_cap) {
        r.buf[r.head] = item;
        r.head = (r.head + 1) % r.max_cap;
        return false;
    };
    let idx = (r.head + r.count) % r.max_cap;
    r.buf[idx] = item;
    r.count = r.count + 1;
    true
};

def (r: Ring<T>) peek() -> T? {
    if (r.count == 0) { return none; };
    some(r.buf[r.head])
};

def (r: Ring<T>) pop() -> T? {
    if (r.count == 0) { return none; };
    let v = r.buf[r.head];
    r.head = (r.head + 1) % len(r.buf);
    r.count = r.count - 1;
    if (r.count == 0) { r.head = 0; r.buf = []; };
    some(v)
};

def (r: Ring<T>) clear() -> void {
    r.buf = [];
    r.head = 0;
    r.count = 0;
};

def (r: Ring<T>) iter() -> RingIter<T> { { r: r, off: 0 } };

def (it: RingIter<T>) next() -> T? {
    if (it.off >= it.r.count) { return none; };
    let v = it.r.buf[(it.r.head + it.off) % len(it.r.buf)];
    it.off = it.off + 1;
    some(v)
};

// ── TreeMap<K, V> (sorted map via binary search on parallel arrays) ─────

type TreeMap<K: Ordered, V> = { keys: [K], vals: [V] };
type TreeMapIter<K: Ordered, V> = { m: TreeMap<K, V>, i: long };

def new TreeMap<K: Ordered, V>() { { keys: [], vals: [] } };

def (m: TreeMap<K, V>) len() -> long { len(m.keys) };
def (m: TreeMap<K, V>) is_empty() -> bool { len(m.keys) == 0 };

def (m: TreeMap<K, V>) find_pos(k: K) -> long {
    let lo = 0;
    let hi = len(m.keys);
    while (lo < hi) {
        let mid = lo + (hi - lo) / 2;
        if (m.keys[mid] < k) { lo = mid + 1; }
        else { hi = mid; };
    };
    lo
};

def (m: TreeMap<K, V>) has(k: K) -> bool {
    let i = m.find_pos(k);
    i < len(m.keys) && m.keys[i] == k
};

def (m: TreeMap<K, V>) get(k: K) -> V? {
    let i = m.find_pos(k);
    if (i < len(m.keys) && m.keys[i] == k) { some(m.vals[i]) } else { none }
};

def (m: TreeMap<K, V>) set(k: K, v: V) -> void {
    let i = m.find_pos(k);
    if (i < len(m.keys) && m.keys[i] == k) {
        m.vals[i] = v;
        return;
    };
    let n = len(m.keys);
    m.keys += k;
    m.vals += v;
    let j = n;
    while (j > i) {
        m.keys[j] = m.keys[j - 1];
        m.vals[j] = m.vals[j - 1];
        j = j - 1;
    };
    m.keys[i] = k;
    m.vals[i] = v;
};

def (m: TreeMap<K, V>) remove(k: K) -> bool {
    let i = m.find_pos(k);
    if (i >= len(m.keys) || m.keys[i] != k) { return false; };
    m.keys.remove(i);
    m.vals.remove(i);
    true
};

def (m: TreeMap<K, V>) clear() -> void {
    m.keys = [];
    m.vals = [];
};

def (m: TreeMap<K, V>) iter() -> TreeMapIter<K, V> { { m: m, i: 0 } };

def (it: TreeMapIter<K, V>) next() -> (K, V)? {
    if (it.i >= len(it.m.keys)) { return none; };
    let p = (it.m.keys[it.i], it.m.vals[it.i]);
    it.i = it.i + 1;
    some(p)
};

// ── TreeSet<T> ──────────────────────────────────────────────────────────

type TreeSet<T: Ordered> = { items: [T] };
type TreeSetIter<T: Ordered> = { s: TreeSet<T>, i: long };

def new TreeSet<T: Ordered>() { { items: [] } };

def (s: TreeSet<T>) len() -> long { len(s.items) };
def (s: TreeSet<T>) is_empty() -> bool { len(s.items) == 0 };

def (s: TreeSet<T>) find_pos(x: T) -> long {
    let lo = 0;
    let hi = len(s.items);
    while (lo < hi) {
        let mid = lo + (hi - lo) / 2;
        if (s.items[mid] < x) { lo = mid + 1; }
        else { hi = mid; };
    };
    lo
};

def (s: TreeSet<T>) has(x: T) -> bool {
    let i = s.find_pos(x);
    i < len(s.items) && s.items[i] == x
};

def (s: TreeSet<T>) add(x: T) -> bool {
    let i = s.find_pos(x);
    if (i < len(s.items) && s.items[i] == x) { return false; };
    let j = len(s.items);
    s.items += x;
    while (j > i) {
        s.items[j] = s.items[j - 1];
        j = j - 1;
    };
    s.items[i] = x;
    true
};

def (s: TreeSet<T>) remove(x: T) -> bool {
    let i = s.find_pos(x);
    if (i >= len(s.items) || s.items[i] != x) { return false; };
    s.items.remove(i);
    true
};

def (s: TreeSet<T>) clear() -> void { s.items = []; };
def (s: TreeSet<T>) iter() -> TreeSetIter<T> { { s: s, i: 0 } };

def (it: TreeSetIter<T>) next() -> T? {
    if (it.i >= len(it.s.items)) { return none; };
    let v = it.s.items[it.i];
    it.i = it.i + 1;
    some(v)
};

// ── LruCache<K, V> ──────────────────────────────────────────────────────

type LruCache<K, V> = { max_cap: long, keys: [K], vals: [V] };

def new LruCache<K, V>(cap: long) {
    { max_cap: if (cap < 0) { 0 } else { cap }, keys: [], vals: [] }
};

def (c: LruCache<K, V>) len() -> long { len(c.keys) };
def (c: LruCache<K, V>) is_empty() -> bool { len(c.keys) == 0 };

def (c: LruCache<K, V>) index_of(k: K) -> long {
    for i in 0..len(c.keys) {
        if (c.keys[i] == k) { return i; };
    };
    -1
};

def (c: LruCache<K, V>) has(k: K) -> bool { c.index_of(k) >= 0 };

def (c: LruCache<K, V>) touch(i: long) -> void {
    let last = len(c.keys) - 1;
    if (i == last) { return; };
    let k = c.keys[i];
    let v = c.vals[i];
    c.keys.remove(i);
    c.vals.remove(i);
    c.keys += k;
    c.vals += v;
};

def (c: LruCache<K, V>) get(k: K) -> V? {
    let i = c.index_of(k);
    if (i < 0) { return none; };
    let v = c.vals[i];
    c.touch(i);
    some(v)
};

def (c: LruCache<K, V>) set(k: K, v: V) -> void {
    if (c.max_cap == 0) { return; };
    let i = c.index_of(k);
    if (i >= 0) {
        c.vals[i] = v;
        c.touch(i);
        return;
    };
    if (len(c.keys) >= c.max_cap) {
        c.keys.remove(0);
        c.vals.remove(0);
    };
    c.keys += k;
    c.vals += v;
};

def (c: LruCache<K, V>) remove(k: K) -> bool {
    let i = c.index_of(k);
    if (i < 0) { return false; };
    c.keys.remove(i);
    c.vals.remove(i);
    true
};

def (c: LruCache<K, V>) clear() -> void {
    c.keys = [];
    c.vals = [];
};

// ── Sequence helpers ────────────────────────────────────────────────────

def map<T, U>(xs: [T], transform: (T) -> U) -> [U] {
    let out: [U] = [];
    foreach (x in xs) { out += transform(x); };
    out
};

def filter<T>(xs: [T], keep: (T) -> bool) -> [T] {
    let out: [T] = [];
    foreach (x in xs) { if (keep(x)) { out += x; }; };
    out
};

def fold<T, U>(xs: [T], initial: U, combine: (U, T) -> U) -> U {
    let acc = initial;
    foreach (x in xs) { acc = combine(acc, x); };
    acc
};
