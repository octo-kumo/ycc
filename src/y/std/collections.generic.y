// A binary heap ordered by a strict comparison. The comparator may capture
// state, but the order must not change while elements are in the heap.
type Heap<T> = { items: [T], less: (T, T) -> bool };

def heap_new<T>(less: (T, T) -> bool) -> Heap<T> {
    { items: [], less: less }
};

def heap_len<T>(h: Heap<T>) -> long { len(h.items) };

def heap_peek<T>(h: Heap<T>) -> T? {
    if (len(h.items) == 0) { return none; };
    some(h.items[0])
};

def heap_push<T>(h: Heap<T>, item: T) -> void {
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

def heap_pop<T>(h: Heap<T>) -> T? {
    let xs = h.items;
    if (len(xs) == 0) { return none; };
    let first = xs[0];
    let item = xs.pop();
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

// These build a fresh array even for an empty input. Selection and
// transformation preserve input order; fold is left-to-right.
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
