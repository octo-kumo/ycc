// test.generic.y -- callable mocks with shared and per-scope call history,
// specialized per client.
//
// Importing std.test makes these available as test.mock / test.mock0 /
// test.mock2. Every call records its argument in .calls (all calls, shared)
// and in .by_scope, keyed by test.current_scope() at the call site. A mock
// declared in a parent scope therefore keeps both the shared history and each
// child's slice while recording calls made by children. reset() clears both.

/** One-argument callable mock. m.f(x) records x and calls m.handler(x). */
type Mock<T, R> = { f: (T) -> R, handler: (T) -> R, calls: [T], by_scope: { str => [T] } };

def mock<T, R>(handler: (T) -> R) -> Mock<T, R> {
    let m: Mock<T, R> = { f: (x: T) => handler(x), handler: handler, calls: [], by_scope: {} };
    m.f = (x: T) => {
        let scope = test.current_scope();
        m.calls += x;
        if let some(xs) = m.by_scope[scope] {
            xs += x;
        } else {
            let xs: [T] = [];
            xs += x;
            m.by_scope[scope] = xs;
        };
        m.handler(x)
    };
    m
};

def (m: Mock<T, R>) calls_in(scope: str) -> [T] {
    if let some(xs) = m.by_scope[scope] { return xs; };
    let empty: [T] = [];
    empty
};

def (m: Mock<T, R>) calls_here() -> [T] { m.calls_in(test.current_scope()) };

def (m: Mock<T, R>) reset() -> void {
    m.calls = [];
    m.by_scope = {};
};

/** Two-argument callable mock. Calls are recorded as (a, b) tuples. */
type Mock2<A, B, R> = { f: (A, B) -> R, handler: (A, B) -> R, calls: [(A, B)], by_scope: { str => [(A, B)] } };

def mock2<A, B, R>(handler: (A, B) -> R) -> Mock2<A, B, R> {
    let m: Mock2<A, B, R> = { f: (a: A, b: B) => handler(a, b), handler: handler, calls: [], by_scope: {} };
    m.f = (a: A, b: B) => {
        let scope = test.current_scope();
        m.calls += (a, b);
        if let some(xs) = m.by_scope[scope] {
            xs += (a, b);
        } else {
            let xs: [(A, B)] = [];
            xs += (a, b);
            m.by_scope[scope] = xs;
        };
        m.handler(a, b)
    };
    m
};

def (m: Mock2<A, B, R>) calls_in(scope: str) -> [(A, B)] {
    if let some(xs) = m.by_scope[scope] { return xs; };
    let empty: [(A, B)] = [];
    empty
};

def (m: Mock2<A, B, R>) calls_here() -> [(A, B)] { m.calls_in(test.current_scope()) };

def (m: Mock2<A, B, R>) reset() -> void {
    m.calls = [];
    m.by_scope = {};
};

/** Zero-argument callable mock. calls counts invocations. */
type Mock0<R> = { f: () -> R, handler: () -> R, calls: long, by_scope: { str => long } };

def mock0<R>(handler: () -> R) -> Mock0<R> {
    let m: Mock0<R> = { f: () => handler(), handler: handler, calls: 0, by_scope: {} };
    m.f = () => {
        let scope = test.current_scope();
        m.calls += 1;
        m.by_scope[scope] = (m.by_scope[scope] ?? 0) + 1;
        m.handler()
    };
    m
};

def (m: Mock0<R>) calls_in(scope: str) -> long { m.by_scope[scope] ?? 0 };

def (m: Mock0<R>) calls_here() -> long { m.calls_in(test.current_scope()) };

def (m: Mock0<R>) reset() -> void {
    m.calls = 0;
    m.by_scope = {};
};
