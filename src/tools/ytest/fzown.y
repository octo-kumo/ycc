// fzown.y -- `ytest fuzz --own`: random programs over strings and arrays of
// strings, against the compiler that decides when to free them.
//
// A program is a tree. The tree is printed as Y source and also run HERE, by a
// small interpreter that knows nothing of ownership: its output is what every
// build must print. So a string freed too early shows as a wrong answer, a trap
// or a crash and never as two builds agreeing on the same mistake.
//
//   --gc=always   the interpreter's own check: a difference there is a bug of
//                 this file or of the language, not of ownership
//   --gc=poison   a freed string is overwritten: a use after a free, a second
//                 free
//   --gc=never    the shipped mode, where freed memory is handed out again;
//                 then few and many rounds, after which as many blocks must be
//                 allocated: a string nobody frees
//
// The compiler may refuse a program ("lifetime:"), which is counted and is no
// finding. A finding is reduced by deleting statements while it still fails.
import fs;
import yt;
import yc;

type T = { k: str, s: str, n: long, kids: [T] };
type Var = { name: str, ty: str, global: bool };
type Fn = { name: str, params: [str], ptys: [str], ret: str, body: [T], mutates: bool };
type Prog = { globals: [T], fns: [Fn], main: [T] };

// ── the generator ───────────────────────────────────────────────────────

type Gen = { x: long, vars: [Var], fns: [Fn], uid: long, wide: bool, pure: long, frozen: [str], loops: long, fn: long, mutated: bool, budget: long };

def rnd(g: Gen, n: long) -> long {
    g.x = (g.x * 6364136223846793005 + 1442695040888963407);
    ((g.x >>> 33) % n)
}
def pick(g: Gen, xs: [str]) -> str { xs[rnd(g, xs.length)] }

def tn(k: str, s: str, n: long, kids: [T]) -> T { { k: k, s: s, n: n, kids: kids } }
def t0(k: str, s: str, n: long) -> T { tn(k, s, n, []) }

def names(g: Gen, ty: str) -> [str] {
    let out: [str] = [];
    for v in g.vars { if v.ty == ty { out += v.name } }
    out
}
def fresh(g: Gen, p: str) -> str { g.uid += 1; p + g.uid as str }

def lit(g: Gen) -> T {
    let w = pick(g, ["", "a", "bc", " d ", "a,b", "xyz ", "hello", ",q", "A-b"]);
    if g.wide && rnd(g, 2) == 0 { w = w + "w".repeat(300 + rnd(g, 300)) }
    t0("lit", w, 0)
}

def callable(g: Gen, ret: str) -> [long] {
    let out: [long] = [];
    for i in 0..g.fns.length {
        if g.fns[i].ret == ret && (g.pure == 0 || !g.fns[i].mutates) { out += i }
    }
    out
}

def call(g: Gen, i: long, d: long) -> T {
    let f = g.fns[i];
    if f.mutates { g.mutated = true }
    let kids: [T] = [];
    for ty in f.ptys { kids += ty == "S" ? gs(g, d - 1) : ty == "N" ? gn(g, d - 1) : t0("var", pick(g, names(g, "A")), 0) }
    tn("call", f.name, 0, kids)
}

def joined(k: str, kids: [T]) -> T { tn(k, "", 0, k == "three" ? kids[:3] : kids) }

def gs(g: Gen, d: long) -> T {
    let vs = names(g, "S");
    if d <= 0 { return rnd(g, 4) == 0 || vs.length == 0 ? lit(g) : t0("var", pick(g, vs), 0) }
    let r = rnd(g, 26);
    if r > 23 {                                     // joined at once: every part waits for the last
        let kids: [T] = [];
        for j in 0..3 + rnd(g, 3) { kids += gs(g, d - 1) }
        return joined(pick(g, ["chain", "list", "three"]), kids)
    }
    if r == 20 { return tn("maybe", "", 0, [gs(g, d - 1), gn(g, 0), gs(g, d - 1)]) }
    if r == 21 && rnd(g, 2) == 0 { return tn("apply", "", 0, [quiet(g, d - 1)]) }
    if r == 22 && rnd(g, 2) == 0 && names(g, "R").length > 0 { return t0("field", pick(g, names(g, "R")), 0) }
    if r == 23 && names(g, "O").length > 0 { return t0("oget", pick(g, names(g, "O")), 0) }
    if r == 22 && names(g, "F").length > 0 { return t0("callf", pick(g, names(g, "F")), 0) }
    if r == 21 && names(g, "M").length > 0 { return tn("get", pick(g, names(g, "M")), 0, [gs(g, d - 1)]) }
    if r > 19 { return tn(rnd(g, 2) == 0 ? "cat" : "pair", "", 0, [gs(g, d - 1), gs(g, d - 1)]) }
    if r < 5 && vs.length > 0 { return t0("var", pick(g, vs), 0) }
    if r < 6 { return lit(g) }
    if r < 8 { return tn("str", "", 0, [gn(g, d - 1)]) }
    if r < 11 { return tn("cat", "", 0, [gs(g, d - 1), gs(g, d - 1)]) }
    if r == 11 { return tn("slice", "", rnd(g, 3), [gs(g, d - 1), t0("num", "", 2 + rnd(g, 9))]) }
    if r == 12 { return tn("trim", "", 0, [gs(g, d - 1)]) }
    if r == 13 { return tn(pick(g, ["upper", "replace"]), "", 0, [gs(g, d - 1)]) }
    if r == 14 { return tn("cond", "", 0, [gc(g, d - 1), gs(g, d - 1), gs(g, d - 1)]) }
    if r == 15 { return tn("piece", "", 0, [gs(g, d - 1), gn(g, 0)]) }
    if r == 16 { return tn("fmt", "", 0, [gn(g, 0), t0("var", pick(g, vs), 0)]) }
    if r == 17 {
        let cs = callable(g, "S");
        if cs.length > 0 { return call(g, cs[rnd(g, cs.length)], d) }
    }
    let as_ = names(g, "A");
    if as_.length == 0 { return lit(g) }
    if r == 18 { return tn("at", pick(g, as_), 0, [gn(g, d - 1)]) }
    tn("elem", pick(g, as_), 0, [gn(g, 0)])
}

def gn(g: Gen, d: long) -> T {
    let vs = names(g, "N");
    let r = rnd(g, 8);
    if (d <= 0 || r < 3) && vs.length > 0 && r != 0 { return t0("var", pick(g, vs), 0) }
    if d <= 0 || r < 4 { return t0("num", "", rnd(g, 30)) }
    if r == 4 { return tn("len", "", 0, [gs(g, d - 1)]) }
    if r == 5 {
        let as_ = names(g, "A");
        if as_.length > 0 { return t0("alen", pick(g, as_), 0) }
    }
    if r == 6 {
        let cs = callable(g, "N");
        if cs.length > 0 { return call(g, cs[rnd(g, cs.length)], d) }
    }
    tn("add", "", 0, [gn(g, d - 1), gn(g, d - 1)])
}

def gc(g: Gen, d: long) -> T {
    let r = rnd(g, 5);
    if r == 0 { return tn("eq", "", 0, [gs(g, d - 1), gs(g, d - 1)]) }
    if r == 1 { return tn("has", pick(g, ["a", "b", ","]), 0, [gs(g, d - 1)]) }
    if r == 2 { return tn("mod", "", 2 + rnd(g, 3), [gn(g, d - 1)]) }
    tn("lt", "", 0, [gn(g, d - 1), gn(g, d - 1)])
}

def block(g: Gen, n: long, d: long) -> T {
    let mark = g.vars.length;
    let out: [T] = [];
    for i in 0..n { if g.budget > 0 { stmt(g, d, out) } }
    g.vars = g.vars[:mark];
    tn("block", "", 0, out)
}

// What a statement stores. A string that already has an owner is stored as a
// copy two times in three: the rest are the compiler's to judge, and most of
// those it refuses.
def stored(g: Gen, e: T) -> T { rnd(g, 3) > 0 && holds(e) ? tn("dup", "", 0, [e]) : e }
def holds(t: T) -> bool {
    if t.k == "cond" || t.k == "maybe" || t.k == "at" { return true }
    t.k in ["var", "elem", "trim", "replace", "call", "callv", "callf", "apply", "field", "get", "oget"]
}

// An expression that must leave every array alone: it runs between an index
// and the store through it.
def quiet(g: Gen, d: long) -> T {
    g.pure += 1;
    let e = gs(g, d);
    g.pure -= 1;
    e
}

def stmt(g: Gen, d: long, out: [T]) -> void {
    g.budget -= 1;
    let vs = names(g, "S");
    let as_: [str] = [];
    for a in names(g, "A") { if !(a in g.frozen) { as_ += a } }
    let r = rnd(g, 50);
    if r > 45 { other(g, as_, out); return }
    if r == 34 {                                    // something else holds a string
        let ty = pick(g, ["R", "M"]);
        let v = fresh(g, ty == "R" ? "b" : "m");
        out += tn(ty == "R" ? "rec" : "map", v, 0, [gs(g, 2)]);
        g.vars += { name: v, ty: ty, global: false };
        return
    }
    if r == 35 {
        let bs = names(g, "R");
        let ms = names(g, "M");
        if bs.length > 0 && rnd(g, 2) == 0 { out += tn("setf", pick(g, bs), 0, [gs(g, 2)]); return }
        if ms.length > 0 { out += tn("setm", pick(g, ms), 0, [gs(g, 1), gs(g, 2)]); return }
    }
    if r == 36 {                                    // an array of this scope
        let v = fresh(g, "l");
        let init: [T] = [];
        for j in 0..rnd(g, 3) { init += gs(g, 1) }
        if rnd(g, 3) == 0 { out += tn("cut2", v, 0, [gs(g, 2)]) } else { out += tn("arr", v, 0, init) }
        g.vars += { name: v, ty: "A", global: false };
        return
    }
    if r == 37 && d > 0 {
        g.loops += 1;
        let e = quiet(g, 1);
        let b = block(g, 1 + rnd(g, 2), d - 1);
        g.loops -= 1;
        out += tn("chars", fresh(g, "c"), 0, [e, b]);
        return
    }
    if r > 37 && (g.pure == 0 || r == 38) { clash(g, out); return }
    if r < 4 {
        let e = gs(g, 2);
        let v = fresh(g, "s");
        out += tn("let", v, 0, [e]);
        g.vars += { name: v, ty: "S", global: false };
        return
    }
    if r < 6 && vs.length > 0 {                     // a second name for one string
        let v = fresh(g, "t");
        out += tn("let", v, 0, [t0("var", pick(g, vs), 0)]);
        g.vars += { name: v, ty: "S", global: false };
        return
    }
    if r < 10 && vs.length > 0 { out += tn("set", pick(g, vs), 0, [stored(g, gs(g, 2))]); return }
    if r < 13 && vs.length > 0 { out += tn(rnd(g, 4) == 0 ? "appb" : "app", pick(g, vs), rnd(g, 26), [gs(g, 2)]); return }
    if r < 18 && as_.length > 0 {
        g.mutated = true;
        out += tn(pick(g, ["push", "push", "push", "plus", "front"]), pick(g, as_), 0, [stored(g, gs(g, 2))]);
        return
    }
    if r == 18 && as_.length > 0 { g.mutated = true; out += tn("put", pick(g, as_), 0, [gn(g, 0), stored(g, quiet(g, 2))]); return }
    if r == 19 && as_.length > 0 {
        g.mutated = true;
        let op = pick(g, ["pop", "shift", "del", "sort", "ins"]);
        out += tn(op, pick(g, as_), 0, op == "del" ? [gn(g, 0)] : op == "ins" ? [gn(g, 0), stored(g, quiet(g, 2))] : []);
        return
    }
    if r == 20 && as_.length > 0 && d > 0 {         // the element moves to a name
        g.mutated = true;
        let v = fresh(g, "p");
        let mark = g.vars.length;
        let op = pick(g, ["pop", "shift", "remove"]);
        let a = pick(g, as_);
        g.vars += { name: v, ty: "S", global: false };
        let b = block(g, 1 + rnd(g, 3), d - 1);
        g.vars = g.vars[:mark];
        out += tn("take", v + ":" + op + ":" + a, 0, [b]);
        return
    }
    if r < 24 && d > 0 {
        let c = gc(g, 2);
        let kids = [c, block(g, 1 + rnd(g, 3), d - 1)];
        if rnd(g, 2) == 0 { kids += block(g, 1 + rnd(g, 2), d - 1) }
        out += tn("if", "", 0, kids);
        return
    }
    if r == 24 && d > 0 {
        let v = fresh(g, "i");
        let mark = g.vars.length;
        g.vars += { name: v, ty: "N", global: false };
        g.loops += 1;
        let b = block(g, 1 + rnd(g, 3), d - 1);
        g.loops -= 1;
        g.vars = g.vars[:mark];
        out += tn("for", v, 1 + rnd(g, 4), [b]);
        return
    }
    if r == 25 && d > 0 && names(g, "A").length > 0 { // an element's name, over code that may drop it
        let v = fresh(g, "e");
        let a = pick(g, names(g, "A"));
        let mark = g.vars.length;
        g.vars += { name: v, ty: "S", global: false };
        let b = block(g, 1 + rnd(g, 3), d - 1);
        g.vars = g.vars[:mark];
        out += tn("bind", v + ":" + a, 0, [gn(g, 0), b]);
        return
    }
    if r == 26 && d > 0 && names(g, "A").length > 0 {
        let v = fresh(g, "e");
        let a = pick(g, names(g, "A"));
        let mark = g.vars.length;
        g.vars += { name: v, ty: "S", global: false };
        // the walked array keeps its length: every array does, as two names
        // may be one array
        let was = g.frozen;
        g.frozen = names(g, "A");
        g.loops += 1;
        g.pure += 1;
        let b = block(g, 1 + rnd(g, 2), d - 1);
        g.pure -= 1;
        g.loops -= 1;
        g.frozen = was;
        g.vars = g.vars[:mark];
        out += tn("each", v + ":" + a, 0, [b]);
        return
    }
    if r == 27 && g.loops > 0 && d < 2 { out += tn("jump", pick(g, ["break", "continue"]), 0, [gc(g, 1)]); return }
    if r == 28 && g.fn > 0 { out += tn("ret", g.fn == 1 ? "S" : g.fn == 2 ? "N" : "V", 0, [gc(g, 1), g.fn == 2 ? gn(g, 1) : gs(g, 1)]); return }
    if r < 31 {
        let cs = callable(g, "V");
        if cs.length > 0 { out += tn("do", "", 0, [call(g, cs[rnd(g, cs.length)], 2)]); return }
    }
    out += tn(rnd(g, 5) == 0 ? "print" : "mix", "", 0, [gs(g, 2)])
}

// What a program does more seldom: two names for one array, a push used for its
// result, new arrays made from old ones, code that runs when its scope ends.
def other(g: Gen, as_: [str], out: [T]) -> void {
    let r = rnd(g, 9);
    let gav: [str] = [];
    for v in g.vars { if v.ty == "A" && v.global && v.name in as_ { gav += v.name } }
    if r == 0 && gav.length > 1 { g.mutated = true; out += t0("setarr", pick(g, gav) + ":" + pick(g, gav), 0); return }
    if r < 3 && as_.length > 0 { g.mutated = true; out += tn("pushn", pick(g, as_), rnd(g, 2), [stored(g, gs(g, 2))]); return }
    if r < 5 {
        let v = fresh(g, "l");
        if as_.length > 0 && rnd(g, 2) == 0 { out += tn("grown", v + ":" + pick(g, as_), rnd(g, 3), [gs(g, 1)]) }
        else { out += tn("made", v, 0, [gs(g, 1), gs(g, 1)]) }
        g.vars += { name: v, ty: "A", global: false };
        return
    }
    if r == 5 {
        let v = fresh(g, "o");
        out += tn("opt", v, 0, [gc(g, 1), gs(g, 1)]);
        g.vars += { name: v, ty: "O", global: false };
        return
    }
    if r == 6 { out += tn("later", "", rnd(g, 2), [gs(g, 2)]); return }
    let vs = names(g, "S");
    if r == 7 && vs.length > 0 { out += tn("defer", "", 0, [tn("block", "", 0, [tn("set", pick(g, vs), 0, [stored(g, gs(g, 1))])])]); return }
    if vs.length > 0 {
        let v = fresh(g, "y");
        out += tn("lam", v, 0, [t0("var", pick(g, vs), 0)]);
        g.vars += { name: v, ty: "F", global: false }
    }
}

// Hold a string that belongs to somebody, make its owner let go of it, then use
// it. Random statements seldom come in this order, and it is the one that shows
// a string freed too early.
def clash(g: Gen, out: [T]) -> void {
    let gsv: [str] = [];
    let gav: [str] = [];
    for v in g.vars { if v.ty == "S" && v.global { gsv += v.name }; if v.ty == "A" && v.global && !(v.name in g.frozen) { gav += v.name } }
    let of_arr = gav.length > 0 && g.pure == 0 && rnd(g, 2) == 0;
    let own = of_arr ? pick(g, gav) : pick(g, gsv);
    let src = of_arr ? tn("elem", own, 0, [t0("num", "", 0)]) : t0("var", own, 0);
    let plain = src;
    if rnd(g, 4) == 0 { src = tn(pick(g, ["trim", "replace"]), "", 0, [src]) }
    if rnd(g, 5) == 0 { src = tn("cond", "", 0, [gc(g, 1), src, lit(g)]) }
    // the drop: a new value for the variable, or the element gone
    let num = t0("num", "", rnd(g, 30));             // no local names: this may be another function's code
    let fresh_ = tn("cat", "", 0, [tn("slice", "", 0, [t0("var", own, 0), t0("num", "", 5)]), tn("str", "", 0, [num])]);
    if of_arr && gav.length > 1 && rnd(g, 6) == 0 && g.fn == 0 {
        // the store's value gives the name another array first
        let name = "d" + g.uid as str;
        g.uid += 1;
        g.fns += { name: name, params: [], ptys: [], ret: "S", body: [t0("setarr", own + ":" + pick(g, gav), 0), tn("tail", "", 0, [lit(g)])], mutates: true };
        g.mutated = true;
        let c = t0("call", name, 0);
        out += rnd(g, 3) == 0 ? tn("put", own, 0, [t0("num", "", 0), c]) : tn(pick(g, ["push", "plus", "front", "pushn"]), own, 0, [c]);
        return
    }
    let drop = of_arr ? (rnd(g, 2) == 0 ? t0("shift", own, 0) : tn("put", own, 0, [t0("num", "", 0), tn("str", "", 0, [num])]))
        : rnd(g, 3) == 0 ? tn("app", own, 0, [lit(g)]) : tn("set", own, 0, [fresh_]);
    if of_arr && rnd(g, 6) == 0 {                    // the element being walked is replaced
        g.mutated = true;
        let v = fresh(g, "k");
        let at = rnd(g, 2) == 0 ? t0("num", "", rnd(g, 3)) : t0("var", "r", 0);
        if at.k == "var" && g.fn != 0 { at = t0("num", "", 0) }
        out += tn("each", v + ":" + own, 0, [tn("block", "", 0, [tn("put", own, 0, [at, tn("str", "", 0, [num])]), tn("mix", "", 0, [t0("var", v, 0)])])]);
        return
    }
    if of_arr { g.mutated = true; out += tn("push", own, 0, [tn("str", "", 0, [gn(g, 0)])]) }
    // often from a function: the holder's own code never names the owner
    let way = rnd(g, 11);
    if g.fn == 0 && way > 8 {
        // the code that lets go of it is reached by a name this one never says,
        // or runs in the array that is being built
        let name = "d" + g.uid as str;
        g.uid += 1;
        let v = fresh(g, "k");
        if way == 9 {
            g.fns += { name: name, params: ["x" + name], ptys: ["N"], ret: "V", body: [drop], mutates: true };
            out += tn("let", v, 0, [src]);
            out += t0("pass", name, 0);
            out += tn("mix", "", 0, [t0("var", v, 0)]);
            return
        }
        let w = fresh(g, "k");
        g.fns += { name: name, params: [], ptys: [], ret: "S", body: [drop, tn("tail", "", 0, [lit(g)])], mutates: true };
        g.fns += { name: "m" + name, params: [], ptys: [], ret: "A", body: [tn("let", w, 0, [plain]), tn("tailarr", "", 0, [t0("call", name, 0), t0("var", w, 0)])], mutates: true };
        out += tn("leta", v, 0, [t0("call", "m" + name, 0)]);
        out += tn("mix", "", 0, [tn("at", v, 0, [t0("num", "", 1)])]);
        return
    }
    if g.fn == 0 && way < 5 {
        let name = "d" + g.uid as str;
        g.uid += 1;
        // the function's own value is the string, and its owner changes after
        if way == 0 {
            let k = rnd(g, 3);
            let body = k == 0 ? [tn("defer", "", 0, [tn("block", "", 0, [drop])]), tn("tail", "", 0, [plain])]
                : of_arr ? [tn("tailput", own, 0, [tn("str", "", 0, [num])])] : [tn("tailset", own, 0, [fresh_])];
            g.fns += { name: name, params: [], ptys: [], ret: "S", body: body, mutates: true };
            let v = fresh(g, "k");
            out += tn("let", v, 0, [t0("call", name, rnd(g, 2))]);
            out += drop;
            out += tn("mix", "", 0, [t0("var", v, 0)]);
            return
        }
        let ret = rnd(g, 3) > 0 ? "S" : "V";
        let body = [drop];
        if ret == "S" { body += tn("tail", "", 0, [t0("var", pick(g, gsv), 0)]) }
        g.fns += { name: name, params: [], ptys: [], ret: ret, body: body, mutates: true };
        let c = tn("call", name, rnd(g, 3) == 0 ? 1 : 0, []);
        // held only by the expression that makes the call
        if ret == "S" && rnd(g, 3) > 0 { out += tn("mix", "", 0, [rnd(g, 2) == 0 ? tn(rnd(g, 2) == 0 ? "cat" : "pair", "", 0, [src, c])
            : joined(pick(g, ["chain", "chain", "chain", "list", "three"]), rnd(g, 2) == 0 ? [lit(g), src, c, lit(g)] : [lit(g), src, c])]); return }
        drop = ret == "S" ? tn("mix", "", 0, [c]) : tn("do", "", 0, [c])
    } else if way == 5 || way == 6 { drop = tn("each1", fresh(g, "z"), way - 5, [tn("block", "", 0, [drop])]) }
    let h = rnd(g, 14);
    let v = fresh(g, "k");
    if h == 13 && of_arr {                          // a store used for its value
        out += tn("letput", v + ":" + own, 0, [tn("str", "", 0, [num])]);
        out += drop;
        out += tn("mix", "", 0, [t0("var", v, 0)]);
        return
    }
    if h == 6 { out += tn("opt", v, 0, [gc(g, 1), src]); out += drop; out += tn("mix", "", 0, [t0("oget", v, 0)]) }
    else if h == 7 { out += tn("nest", v, 0, [src, lit(g)]); out += drop; if rnd(g, 2) == 0 { out += tn("rows", v, 0, [tn("str", "", 0, [num])]) }; out += tn("mix", "", 0, [t0("nget", v, rnd(g, 2))]) }
    else if h == 8 {
        let a = names(g, "A");
        out += a.length > 0 ? tn("grown", v + ":" + pick(g, a), rnd(g, 3), [src]) : tn("made", v, 0, [src, lit(g)]);
        out += drop;
        out += tn("mix", "", 0, [tn("at", v, 0, [t0("num", "", 0)])]);
        out += tn("mix", "", 0, [tn("at", v, 0, [t0("alen", v, 0)])])
    }
    else if h == 9 { out += tn("letblk", v, 0, [tn("block", "", 0, [drop]), src]); out += tn("mix", "", 0, [t0("var", v, 0)]) }
    else if h == 10 { out += tn("later", "", rnd(g, 2), [rnd(g, 2) == 0 ? src : tn("cat", "", 0, [src, tn("str", "", 0, [num])])]); out += drop }
    else if h == 11 {                               // a closure over the name
        let f = fresh(g, "y");
        out += tn("let", v, 0, [src]);
        out += tn("lam", f, 0, [t0("var", v, 0)]);
        out += drop;
        out += tn("mix", "", 0, [t0("callf", f, 0)])
    }
    else if h == 12 {                               // the loop's own name is given the string
        let a = fresh(g, "l");
        out += tn("arr", a, 0, [lit(g), lit(g)]);
        out += tn("each", v + ":" + a, 0, [tn("block", "", 0, [tn("set", v, 0, [src]), drop, tn("mix", "", 0, [t0("var", v, 0)])])])
    }
    else if h == 0 { out += tn("rec", v, 0, [src]); out += drop; out += tn("mix", "", 0, [t0("field", v, 0)]) }
    else if h == 1 { out += tn("map", v, 0, [src]); out += drop; out += tn("mix", "", 0, [tn("get", v, 0, [t0("lit", "a", 0)])]) }
    else if h == 2 { out += tn("arr", v, 0, [src]); out += drop; out += tn("mix", "", 0, [tn("at", v, 0, [t0("num", "", 0)])]) }
    else if h == 3 {
        out += tn("chars", fresh(g, "c"), rnd(g, 2), [src, tn("block", "", 0, [drop])]);
        return
    } else { out += tn("let", v, 0, [src]); out += drop; out += tn("mix", "", 0, [t0("var", v, 0)]) }
}

def gen_fn(g: Gen, i: long) -> void {
    let saved = g.vars;
    let kind = rnd(g, 4);
    let ptys = kind == 0 ? ["S", "N"] : kind == 1 ? ["A", "S"] : kind == 2 ? ["S"] : ["N"];
    let ret = kind == 1 ? "V" : kind == 2 ? pick(g, ["S", "N", "V"]) : pick(g, ["S", "S", "V"]);
    let params: [str] = [];
    let vars: [Var] = [];
    for v in saved { if v.global { vars += v } }
    g.vars = vars;
    for ty in ptys {
        let p = fresh(g, "q");
        params += p;
        g.vars += { name: p, ty: ty, global: false };
    }
    g.fn = ret == "S" ? 1 : ret == "N" ? 2 : 3;
    g.mutated = false;
    let body: [T] = [];
    for j in 0..1 + rnd(g, 4) { stmt(g, 2, body) }
    if ret == "S" && rnd(g, 2) == 0 {               // a string built here and handed out
        let v = fresh(g, "o");
        let was = g.vars;
        let first = tn("let", v, 0, [lit(g)]);
        let grow = tn(pick(g, ["app", "set"]), v, 0, [tn("cat", "", 0, [t0("var", v, 0), tn("str", "", 0, [t0("var", "w" + v, 0)])])]);
        body += first;
        body += tn("for", "w" + v, 3, [tn("block", "", 0, [grow])]);
        if rnd(g, 2) == 0 { body += tn("ret", "S", 0, [gc(g, 1), t0("var", v, 0)]) }
        body += tn("tail", "", 0, [t0("var", v, 0)]);
        g.vars = was
    } else if ret == "S" { body += tn("tail", "", 0, [gs(g, 2)]) }
    if ret == "N" { body += tn("tail", "", 0, [gn(g, 2)]) }
    g.fn = 0;
    g.vars = saved;
    g.fns += { name: "f" + i as str, params: params, ptys: ptys, ret: ret, body: body, mutates: g.mutated }
}

// `simple` programs hold little besides loops that push, append and
// overwrite: the shapes a checked build is meant to accept.
def generate(seed: long) -> Prog {
    let g: Gen = { x: seed * 7919 + 17, vars: [], fns: [], uid: 0, wide: seed % 3 == 0, pure: 0, frozen: [], loops: 0, fn: 0, mutated: false, budget: 0 };
    for i in 0..5 { rnd(g, 9) }
    let globals: [T] = [];
    let simple = seed % 2 == 0;
    for i in 0..1 + rnd(g, simple ? 2 : 3) {
        globals += tn("let", "g" + i as str, 0, [lit(g)]);
        g.vars += { name: "g" + i as str, ty: "S", global: true }
    }
    for i in 0..1 + rnd(g, 2) {
        let init: [T] = [];
        for j in 0..rnd(g, 3) { init += lit(g) }
        if i > 0 && rnd(g, 4) == 0 { globals += t0("alias", "a" + i as str + ":a0", 0) }
        else { globals += rnd(g, 4) == 0 ? tn("made", "a" + i as str, 0, [lit(g), lit(g)]) : tn("arr", "a" + i as str, 0, init) }
        g.vars += { name: "a" + i as str, ty: "A", global: true }
    }
    g.budget = simple ? 5 : 16;
    for i in 0..rnd(g, simple ? 2 : 4) { gen_fn(g, i) }
    g.vars += { name: "r", ty: "N", global: false };
    g.loops = 1;
    g.budget = simple ? 1 + rnd(g, 4) : 3 + rnd(g, 9);
    let main: [T] = [];
    while g.budget > 0 { stmt(g, 2, main) }
    { globals: globals, fns: g.fns, main: main }
}

// ── the printer ─────────────────────────────────────────────────────────

def quote(s: str) -> str { "\"" + s + "\"" }

def se(t: T) -> str {
    let k = t.k;
    let ks = t.kids;
    if k == "lit" { quote(t.s) }
    else if k == "var" { t.s }
    else if k == "num" { t.n as str }
    else if k == "str" { "(" + se(ks[0]) + " as str)" }
    else if k == "dup" { se(ks[0]) + "[:]" }
    else if k == "chain" { "(" + join(ks.map((x) => se(x)), " + ") + ")" }
    else if k == "list" { "join([" + join(ks.map((x) => se(x)), ", ") + "], \"\")" }
    else if k == "three" { "three(" + se(ks[0]) + ", " + se(ks[1]) + ", " + se(ks[2]) + ")" }
    else if k == "pair" { "pair(" + se(ks[0]) + ", " + se(ks[1]) + ")" }
    else if k == "cat" { "(" + se(ks[0]) + " + " + se(ks[1]) + ")" }
    else if k == "slice" { se(ks[0]) + "[" + t.n as str + ":" + ks[1].n as str + "]" }
    else if k == "trim" { se(ks[0]) + ".trim()" }
    else if k == "upper" { se(ks[0]) + ".upper()" }
    else if k == "replace" { se(ks[0]) + ".replace(\"b\", \"yy\")" }
    else if k == "cond" { "(" + se(ks[0]) + " ? " + se(ks[1]) + " : " + se(ks[2]) + ")" }
    else if k == "piece" { "at(" + se(ks[0]) + ".split(\",\"), " + se(ks[1]) + ")" }
    else if k == "fmt" { "f\"{" + se(ks[0]) + "}|{" + ks[1].s + "}\"" }
    else if k == "at" { "at(" + t.s + ", " + se(ks[0]) + ")" }
    else if k == "elem" { "(" + t.s + ".length > 0 ? " + t.s + "[" + se(ks[0]) + " % " + t.s + ".length] : \"-\")" }
    else if k == "maybe" { "(maybe(" + se(ks[0]) + ", " + se(ks[1]) + ") ?? " + se(ks[2]) + ")" }
    else if k == "apply" { "apply(() => " + se(ks[0]) + ")" }
    else if k == "field" { t.s + ".s" }
    else if k == "get" { "(" + t.s + "[" + se(ks[0]) + "] ?? \"-\")" }
    else if k == "len" { se(ks[0]) + ".length" }
    else if k == "alen" { t.s + ".length" }
    else if k == "add" { "(" + se(ks[0]) + " + " + se(ks[1]) + ")" }
    else if k == "eq" { se(ks[0]) + " == " + se(ks[1]) }
    else if k == "lt" { se(ks[0]) + " < " + se(ks[1]) }
    else if k == "has" { se(ks[0]) + ".contains(" + quote(t.s) + ")" }
    else if k == "mod" { se(ks[0]) + " % " + t.n as str + " == 0" }
    else if k == "call" {
        let xs: [str] = [];
        for a in ks { xs += se(a) }
        let name = t.n == 1 ? "v" + t.s : t.s;
        name + "(" + join(xs, ", ") + ")"
    }
    else if k == "tailarr" { "[" + join(ks.map((x) => se(x)), ", ") + "]" }
    else if k == "oget" { "(" + t.s + " ?? \"-\")" }
    else if k == "callf" { t.s + "()" }
    else if k == "nget" { t.s + "[0][" + t.n as str + "]" }
    else { "?" + k }
}

def body_text(xs: [T], pad: str) -> str {
    let out = "";
    for t in xs { let s = st(t, pad); out += pad + s + (s.ends_with("}") ? ";" : "") + "\n" }
    out
}
def braces(t: T, pad: str) -> str { "{\n" + body_text(t.kids, pad + "    ") + pad + "}" }

def st(t: T, pad: str) -> str {
    let k = t.k;
    let ks = t.kids;
    let p = t.s.split(":");
    if k == "let" { "let " + t.s + " = " + se(ks[0]) + ";" }
    else if k == "arr" {
        let xs: [str] = [];
        for e in ks { xs += se(e) }
        "let " + t.s + ": [str] = [" + join(xs, ", ") + "];"
    }
    else if k == "alias" { "let " + p[0] + " = " + p[1] + ";" }
    else if k == "setarr" { p[0] + " = " + p[1] + ";" }
    else if k == "made" { "let " + t.s + " = made(" + se(ks[0]) + ", " + se(ks[1]) + ");" }
    else if k == "grown" { "let " + p[0] + " = " + (t.n == 0 ? p[1] + " + " + se(ks[0]) : t.n == 1 ? se(ks[0]) + " :: " + p[1] : "[" + se(ks[0]) + "] + " + p[1]) + ";" }
    else if k == "pushn" { "mix(" + t.s + (t.n == 0 ? ".push(" : ".unshift(") + se(ks[0]) + ") as str);" }
    else if k == "opt" { "let " + t.s + ": str? = " + se(ks[0]) + " ? some(" + se(ks[1]) + ") : none;" }
    else if k == "nest" { "let " + t.s + " = [[" + se(ks[0]) + ", " + se(ks[1]) + "]];" }
    else if k == "rows" { "for row in " + t.s + " { row[1] = " + se(ks[0]) + "; }" }
    else if k == "lam" { "let " + t.s + " = () => " + se(ks[0]) + ";" }
    else if k == "letblk" { "let " + t.s + " = { defer " + braces(ks[0], pad) + "; " + se(ks[1]) + " };" }
    else if k == "defer" { "defer " + braces(ks[0], pad) }
    else if k == "later" { (t.n == 0 ? "defer mix(" : "defer println(") + se(ks[0]) + ");" }
    else if k == "each1" {
        t.n == 0 ? "[0].foreach((" + t.s + ") => " + braces(ks[0], pad) + ");"
            : "let " + t.s + " = (x: long) => " + braces(ks[0], pad) + ";\n" + pad + "[0].foreach(" + t.s + ");"
    }
    else if k == "tailput" { "if " + t.s + ".length == 0 { " + t.s + ".push(\"e\"); };\n" + pad + t.s + "[0] = " + se(ks[0]) }
    else if k == "tailset" { t.s + " = " + se(ks[0]) }
    else if k == "tailarr" { se(t) }
    else if k == "leta" { "let " + t.s + " = " + se(ks[0]) + ";" }
    else if k == "letput" { "if " + p[1] + ".length == 0 { " + p[1] + ".push(\"e\"); };\n" + pad + "let " + p[0] + " = { " + p[1] + "[0] = " + se(ks[0]) + " };" }
    else if k == "pass" { "[0].foreach(v" + t.s + ");" }
    else if k == "rec" { "let " + t.s + " = { s: " + se(ks[0]) + ", n: 1 };" }
    else if k == "map" { "let " + t.s + ": {str => str} = {};\n" + pad + t.s + "[\"a\"] = " + se(ks[0]) + ";" }
    else if k == "setf" { t.s + ".s = " + se(ks[0]) + ";" }
    else if k == "setm" { t.s + "[" + se(ks[0]) + "] = " + se(ks[1]) + ";" }
    else if k == "cut2" { "let " + t.s + " = " + se(ks[0]) + ".split(\",\");" }
    else if k == "chars" { "for " + t.s + " in " + se(ks[0]) + (t.n == 1 ? "" : "[:3]") + " { h += " + t.s + " as long; " + body_text(ks[1].kids, pad + "    ").trim() + " }" }
    else if k == "set" { t.s + " = " + se(ks[0]) + ";" }
    else if k == "app" { t.s + " += " + se(ks[0]) + ";" }
    else if k == "appb" { t.s + " += " + (97 + t.n) as str + " as byte;" }
    else if k == "push" { t.s + ".push(" + se(ks[0]) + ");" }
    else if k == "plus" { t.s + " += " + se(ks[0]) + ";" }
    else if k == "front" { t.s + ".unshift(" + se(ks[0]) + ");" }
    else if k == "put" { "if " + t.s + ".length > 0 { " + t.s + "[" + se(ks[0]) + " % " + t.s + ".length] = " + se(ks[1]) + "; }" }
    else if k == "del" { "if " + t.s + ".length > 0 { " + t.s + ".remove(" + se(ks[0]) + " % " + t.s + ".length); }" }
    else if k == "ins" { "if " + t.s + ".length > 0 { " + t.s + ".insert(" + se(ks[0]) + " % " + t.s + ".length, " + se(ks[1]) + "); }" }
    else if k == "sort" { t.s + ".sort((x, y) => x < y ? -1 : x == y ? 0 : 1);" }
    else if k == "pop" || k == "shift" { "if " + t.s + ".length > 0 { " + t.s + "." + k + "(); }" }
    else if k == "take" {
        "if " + p[2] + ".length > 0 {\n" + pad + "    let " + p[0] + " = " + p[2] + "." + p[1] + (p[1] == "remove" ? "(0);\n" : "()!;\n") + body_text(ks[0].kids, pad + "    ") + pad + "}"
    }
    else if k == "if" { "if (" + se(ks[0]) + ") " + braces(ks[1], pad) + (ks.length > 2 ? " else " + braces(ks[2], pad) : "") }
    else if k == "for" { "for " + t.s + " in 0.." + t.n as str + " " + braces(ks[0], pad) }
    else if k == "bind" {
        "if " + p[1] + ".length > 0 {\n" + pad + "    let " + p[0] + " = " + p[1] + "[" + se(ks[0]) + " % " + p[1] + ".length];\n"
            + body_text(ks[1].kids, pad + "    ") + pad + "}"
    }
    else if k == "each" { "for " + p[0] + " in " + p[1] + " " + braces(ks[0], pad) }
    else if k == "jump" { "if (" + se(ks[0]) + ") { " + t.s + " }" }
    else if k == "ret" { "if (" + se(ks[0]) + ") { return" + (t.s == "V" ? "" : " " + se(ks[1])) + "; }" }
    else if k == "do" { se(ks[0]) + ";" }
    else if k == "tail" { se(ks[0]) }
    else if k == "trimto" { "while " + t.s + ".length > " + t.n as str + " { " + t.s + ".shift(); }" }
    else if k == "cut" { "if " + t.s + ".length > " + t.n as str + " { " + t.s + " = " + t.s + "[:" + t.n as str + "]; }" }
    else if k == "print" { "println(" + se(ks[0]) + ");" }
    else { "mix(" + se(ks[0]) + ");" }
}

def source(p: Prog) -> str {
    let out = "ndef live() -> long = \"y_own_live\";\nlet h = 7;\ndef mix(s: str) -> void { for c in s { h = (h * 31 + c as long) % 1000003 }; h = (h * 31 + s.length) % 1000003; }\n"
        + "def at(a: [str], k: long) -> str { if a.length == 0 { \"none\" } else { a[k % a.length] } }\n"
        + "def maybe(s: str, k: long) -> str? { if k % 2 == 0 { some(s) } else { none } }\ndef apply(f: () -> str) -> str { f() }\n"
        + "def pair(a: str, b: str) -> str { a + b }\ndef three(a: str, b: str, c: str) -> str { a + b + c }\n"
        + "def made(a: str, b: str) -> [str] { [a, \"m\", b] }\n"
        + body_text(p.globals, "");
    for f in p.fns {
        let ps: [str] = [];
        for i in 0..f.params.length { ps += f.params[i] + ": " + (f.ptys[i] == "S" ? "str" : f.ptys[i] == "N" ? "long" : "[str]") }
        let ret = f.ret == "S" ? "str" : f.ret == "N" ? "long" : f.ret == "A" ? "[str]" : "void";
        out += "def " + f.name + "(" + join(ps, ", ") + ") -> " + ret + " {\n" + body_text(f.body, "    ") + "}\nlet v" + f.name + " = " + (f.params.length == 1 && f.params[0] == "x" + f.name ? "(x: long) => { " + f.name + "(x); }" : f.name) + ";\n"
    }
    out += "let rounds = 6;\nif argv().length > 1 { rounds = (argv()[1] to long)!; }\nfor r in 0..rounds {\n" + body_text(p.main, "    ") + "}\n";
    for t in p.globals {
        if t.k == "let" { out += "mix(" + t.s + ");\n" }
        else { out += "mix(join(" + t.s.split(":")[0] + ", \"/\"));\n" }
    }
    // Asked to, it also counts the blocks still allocated.
    out + "println(h);\nif argv().length > 2 { eprintln(live()); }\n"
}

// ── the interpreter ─────────────────────────────────────────────────────

type Val = { s: str, n: long, a: [str], m: {str => str} };
type Env = { g: {str => Val}, l: {str => Val}, clo: {str => T}, fns: [Fn], h: long, out: str, steps: long, big: bool, ret: Val };
type Due = { t: T, v: Val, now: bool };
const RUN = 0;
const BRK = 1;
const CONT = 2;
const RET = 3;

def vs(s: str) -> Val { { s: s, n: 0, a: [], m: {} } }
def vn(n: long) -> Val { { s: "", n: n, a: [], m: {} } }

// The name a program used without binding it: a reduction cut its `let`, or the
// generator is wrong.
let unbound = "";
def look(e: Env, name: str) -> Val {
    if name in e.l { return e.l[name]! }
    if name in e.g { return e.g[name]! }
    unbound = name;
    e.big = true;
    vs("")
}

def mix(e: Env, s: str) -> void {
    for c in s { e.h = (e.h * 31 + c as long) % 1000003 }
    e.h = (e.h * 31 + s.length) % 1000003
}

def upper(s: str) -> str {
    let out = "";
    for c in s { out += c >= 97 && c <= 122 ? (c as long - 32) as byte : c }
    out
}

def ex(e: Env, t: T) -> Val {
    e.steps += 1;
    let k = t.k;
    let ks = t.kids;
    if k == "lit" { return vs(t.s) }
    if k == "var" { return look(e, t.s) }
    if k == "num" { return vn(t.n) }
    if k == "alen" { return vn(look(e, t.s).a.length) }
    if k == "cond" { return ex(e, ks[0]).n != 0 ? ex(e, ks[1]) : ex(e, ks[2]) }
    if k == "maybe" { let s = ex(e, ks[0]); return ex(e, ks[1]).n % 2 == 0 ? vs(s.s) : ex(e, ks[2]) }
    if k == "apply" { return vs(ex(e, ks[0]).s) }
    if k == "dup" { return vs(ex(e, ks[0]).s) }
    if k == "field" { return vs(look(e, t.s).s) }
    if k == "oget" { let o = look(e, t.s); return vs(o.n == 1 ? o.s : "-") }
    if k == "nget" { let a = look(e, t.s).a; return vs(t.n < a.length ? a[t.n] : "") }
    if k == "callf" {
        if !(t.s in e.clo) { unbound = t.s; e.big = true; return vs("") }
        return vs(ex(e, e.clo[t.s]!).s)
    }
    if k == "get" { let m = look(e, t.s).m; return vs(m[ex(e, ks[0]).s] ?? "-") }
    if k == "elem" {
        let a = look(e, t.s).a;
        if a.length == 0 { return vs("-") }
        return vs(a[ex(e, ks[0]).n % a.length])
    }
    let v: [Val] = [];
    // an array argument is the array: a callee's push is the caller's
    for x in ks { let y = ex(e, x); v += { s: y.s, n: y.n, a: y.a, m: y.m } }
    if k == "str" { return vs(v[0].n as str) }
    if k == "chain" || k == "list" || k == "three" {
        let s = "";
        for j in 0..(k == "three" ? 3 : v.length) { s += v[j].s }
        if s.length > 6000 { e.big = true }
        return vs(s)
    }
    if k == "cat" || k == "pair" {
        let s = v[0].s + v[1].s;
        if s.length > 6000 { e.big = true }
        return vs(s)
    }
    if k == "slice" { return vs(v[0].s[t.n:v[1].n]) }
    if k == "trim" { return vs(v[0].s.trim()) }
    if k == "upper" { return vs(upper(v[0].s)) }
    if k == "replace" { return vs(join(v[0].s.split("b"), "yy") + (v[0].s.ends_with("b") ? "yy" : "")) }
    if k == "piece" {
        let ps = v[0].s.split(",");
        return vs(ps.length == 0 ? "none" : ps[v[1].n % ps.length])
    }
    if k == "fmt" { return vs(v[0].n as str + "|" + v[1].s) }
    if k == "at" {
        let a = look(e, t.s).a;
        return vs(a.length == 0 ? "none" : a[v[0].n % a.length])
    }
    if k == "len" { return vn(v[0].s.length) }
    if k == "add" { return vn(v[0].n + v[1].n) }
    if k == "eq" { return vn(v[0].s == v[1].s ? 1 : 0) }
    if k == "lt" { return vn(v[0].n < v[1].n ? 1 : 0) }
    if k == "has" { return vn(v[0].s.contains(t.s) ? 1 : 0) }
    if k == "mod" { return vn(v[0].n % t.n == 0 ? 1 : 0) }
    // a call
    let f = e.fns[0];
    for c in e.fns { if c.name == t.s { f = c } }
    let saved = e.l;
    let frame: {str => Val} = {};
    for i in 0..f.params.length { frame[f.params[i]] = v[i] }
    e.l = frame;
    e.ret = vs("");
    run_list(e, f.body);
    e.l = saved;
    e.ret
}

def assign(e: Env, name: str, v: Val) -> void { if name in e.l { e.l[name] = v } else { e.g[name] = v } }

def run_list(e: Env, xs: [T]) -> long {
    let due: [Due] = [];                             // what `defer` left for the end of these
    let end = RUN;
    for t in xs {
        if t.k == "defer" { due += { t: t, v: vs(""), now: false }; continue }
        if t.k == "later" { due += { t: t, v: vs(ex(e, t.kids[0]).s), now: true }; continue }
        end = step(e, t);
        if end != RUN { break }
        if e.steps > 60000 || e.big { e.big = true; end = RET; break }
    }
    while due.length > 0 {
        let d = due.pop()!;
        let was = e.ret;
        if !d.now { run_list(e, d.t.kids[0].kids); }
        else if d.t.n == 0 { mix(e, d.v.s) }
        else { e.out += d.v.s + "\n"; if e.out.length > 200000 { e.big = true } }
        e.ret = was
    }
    end
}

def step(e: Env, t: T) -> long {
    e.steps += 1;
    let k = t.k;
    let ks = t.kids;
    let p = t.s.split(":");
    if k == "let" || k == "rec" { let v = ex(e, ks[0]); e.l[t.s] = vs(v.s) }
    else if k == "map" { let v = ex(e, ks[0]); let m: Val = vs(""); m.m["a"] = v.s; e.l[t.s] = m }
    else if k == "setf" { let v = ex(e, ks[0]); let b = look(e, t.s); b.s = v.s }
    else if k == "setm" { let x = ex(e, ks[0]).s; let v = ex(e, ks[1]).s; look(e, t.s).m[x] = v }
    else if k == "arr" { let a: [str] = []; for x in ks { a += ex(e, x).s }; e.l[t.s] = { s: "", n: 0, a: a, m: {} } }
    else if k == "cut2" { let v = ex(e, ks[0]).s.split(","); e.l[t.s] = { s: "", n: 0, a: v, m: {} } }
    else if k == "alias" || k == "setarr" { let a = look(e, p[1]); if k == "alias" { e.l[p[0]] = a } else { assign(e, p[0], a) } }
    else if k == "made" { let a = [ex(e, ks[0]).s, "m"]; a += ex(e, ks[1]).s; e.l[t.s] = { s: "", n: 0, a: a, m: {} } }
    else if k == "grown" {
        let a: [str] = [];
        if t.n > 0 { a += ex(e, ks[0]).s }
        for x in look(e, p[1]).a { a += x }
        if t.n == 0 { a += ex(e, ks[0]).s }
        e.l[p[0]] = { s: "", n: 0, a: a, m: {} }
    }
    else if k == "pushn" { let a = look(e, t.s).a; let v = ex(e, ks[0]).s; mix(e, (t.n == 0 ? a.push(v) : a.unshift(v)) as str); if a.length > 400 { e.big = true } }
    else if k == "opt" { let c = ex(e, ks[0]).n != 0; e.l[t.s] = { s: c ? ex(e, ks[1]).s : "", n: c ? 1 : 0, a: [], m: {} } }
    else if k == "nest" { let a = [ex(e, ks[0]).s]; a += ex(e, ks[1]).s; e.l[t.s] = { s: "", n: 0, a: a, m: {} } }
    else if k == "rows" { let a = look(e, t.s).a; let v = ex(e, ks[0]).s; if a.length > 1 { a[1] = v } }
    else if k == "lam" { e.clo[t.s] = ks[0] }
    else if k == "letblk" { let v = vs(ex(e, ks[1]).s); run_list(e, ks[0].kids); e.l[t.s] = v }
    else if k == "each1" { run_list(e, ks[0].kids); }
    else if k == "tailput" { let a = look(e, t.s).a; if a.length == 0 { a.push("e"); }; let v = ex(e, ks[0]); a[0] = v.s; e.ret = vs(v.s); return RET }
    else if k == "tailarr" { let a = [ex(e, ks[0]).s]; a += ex(e, ks[1]).s; e.ret = { s: "", n: 0, a: a, m: {} }; return RET }
    else if k == "leta" { e.l[t.s] = ex(e, ks[0]) }
    else if k == "letput" { let a = look(e, p[1]).a; if a.length == 0 { a.push("e"); }; let v = ex(e, ks[0]).s; a[0] = v; e.l[p[0]] = vs(v) }
    else if k == "pass" { let c: T = { k: "call", s: t.s, n: 0, kids: [t0("num", "", 0)] }; ex(e, c); }
    else if k == "tailset" { let v = ex(e, ks[0]); assign(e, t.s, vs(v.s)); e.ret = vs(v.s); return RET }
    else if k == "chars" {
        let over = ex(e, ks[0]).s;
        for c in t.n == 1 ? over : over[:3] {
            e.h += c as long;
            let r = run_list(e, ks[1].kids);
            if r == RET { return r }
            if r == BRK { break }
        }
    }
    else if k == "set" { let v = ex(e, ks[0]); assign(e, t.s, vs(v.s)) }
    else if k == "app" { let was = look(e, t.s).s; let v = ex(e, ks[0]); assign(e, t.s, vs(was + v.s)); if was.length > 6000 { e.big = true } }
    else if k == "appb" { assign(e, t.s, vs(look(e, t.s).s + (97 + t.n) as byte)) }
    else if k == "push" || k == "plus" { let to = look(e, t.s); let v = ex(e, ks[0]); to.a.push(v.s); if k == "plus" { assign(e, t.s, to) }; if to.a.length > 400 { e.big = true } }
    else if k == "front" { let a = look(e, t.s).a; let v = ex(e, ks[0]); a.unshift(v.s) }
    else if k == "put" {
        let a = look(e, t.s).a;
        if a.length > 0 { let i = ex(e, ks[0]).n % a.length; let v = ex(e, ks[1]); a[i] = v.s }
    }
    else if k == "del" { let a = look(e, t.s).a; if a.length > 0 { a.remove(ex(e, ks[0]).n % a.length); } }
    else if k == "ins" {
        let a = look(e, t.s).a;
        if a.length > 0 { let i = ex(e, ks[0]).n % a.length; a.insert(i, ex(e, ks[1]).s); if a.length > 400 { e.big = true } }
    }
    else if k == "sort" {                           // insertion sort: not the runtime's own
        let a = look(e, t.s).a;
        for i in 1..a.length { let j = i; while j > 0 && a[j] < a[j - 1] { let x = a[j]; a[j] = a[j - 1]; a[j - 1] = x; j -= 1 } }
    }
    else if k == "pop" { let a = look(e, t.s).a; if a.length > 0 { a.pop(); } }
    else if k == "shift" { let a = look(e, t.s).a; if a.length > 0 { a.shift(); } }
    else if k == "take" {
        let a = look(e, p[2]).a;
        if a.length > 0 {
            e.l[p[0]] = vs(p[1] == "pop" ? a.pop()! : p[1] == "remove" ? a.remove(0) : a.shift()!);
            return run_list(e, ks[0].kids)
        }
    }
    else if k == "if" {
        if ex(e, ks[0]).n != 0 { return run_list(e, ks[1].kids) }
        if ks.length > 2 { return run_list(e, ks[2].kids) }
    }
    else if k == "for" {
        for i in 0..t.n {
            e.l[t.s] = vn(i);
            let r = run_list(e, ks[0].kids);
            if r == RET { return r }
            if r == BRK { break }
        }
    }
    else if k == "bind" {
        let a = look(e, p[1]).a;
        if a.length > 0 { e.l[p[0]] = vs(a[ex(e, ks[0]).n % a.length]); return run_list(e, ks[1].kids) }
    }
    else if k == "each" {
        let a = look(e, p[1]).a;
        for i in 0..a.length {
            e.l[p[0]] = vs(a[i]);
            let r = run_list(e, ks[0].kids);
            if r == RET { return r }
            if r == BRK { break }
        }
    }
    else if k == "jump" { if ex(e, ks[0]).n != 0 { return t.s == "break" ? BRK : CONT } }
    else if k == "ret" { if ex(e, ks[0]).n != 0 { if t.s != "V" { e.ret = ex(e, ks[1]) }; return RET } }
    else if k == "do" { ex(e, ks[0]); }
    else if k == "tail" { e.ret = ex(e, ks[0]); return RET }
    else if k == "trimto" { let a = look(e, t.s).a; while a.length > t.n { a.shift(); } }
    else if k == "cut" { let s = look(e, t.s).s; if s.length > t.n { assign(e, t.s, vs(s[:t.n])) } }
    else if k == "print" { let v = ex(e, ks[0]).s; e.out += v + "\n"; if e.out.length > 200000 { e.big = true } }   // a call in it prints first
    else { mix(e, ex(e, ks[0]).s) }
    RUN
}

// What the program prints for `rounds` rounds, or none when it grew too large.
def expect(p: Prog, rounds: long) -> str? {
    let e: Env = { g: {}, l: {}, clo: {}, fns: p.fns, h: 7, out: "", steps: 0, big: false, ret: vs("") };
    for t in p.globals {
        if t.k == "let" { e.g[t.s] = vs(t.kids[0].s) }
        else if t.k == "alias" { let p = t.s.split(":"); e.g[p[0]] = e.g[p[1]]! }
        else { let a: [str] = []; for x in t.kids { a += x.s; if t.k == "made" && a.length == 1 { a += "m" } }; e.g[t.s] = { s: "", n: 0, a: a, m: {} } }
    }
    for r in 0..rounds {
        e.steps = 0;
        e.l = {};
        e.l["r"] = vn(r);
        let j = run_list(e, p.main);
        if e.big { return none }
        if j == BRK { break }
    }
    e.l = {};
    for t in p.globals { let v = e.g[t.s.split(":")[0]]!; mix(e, t.k == "let" ? v.s : join(v.a, "/")) }
    some(e.out + e.h as str + "\n")
}

// ── one input ───────────────────────────────────────────────────────────

type Verdict = { kind: str, detail: str };

// A copy whose every global stays bounded from round to round, so that memory
// that grows with the rounds is a leak.
def bounded(p: Prog) -> Prog {
    let head: [T] = [];
    for t in p.globals { head += t0(t.k == "let" ? "cut" : "trimto", t.s.split(":")[0], t.k == "let" ? 900 : 12) }
    { globals: p.globals, fns: p.fns, main: head + p.main }
}

const ROUNDS = 6;
const FEW = 100;
const MANY = 2100;
const LEAK = 500;           // a block every four rounds; the arrays' lengths differ by less

def build(src: str, mode: str, bin: str) -> yt.Res {
    let c = yt.raw_cmd([yc.YCC, "--gc=" + mode, src, "-o", bin]);
    c.merge = true;
    c.timeout = 30 * yt.SCALE;
    yt.run(c)
}

def play(bin: str, args: [str], cap: long, secs: long = 10) -> yt.Res {
    let c = yt.raw_cmd([bin] + args);
    c.timeout = secs * yt.SCALE;
    if cap > 0 { c.mem_kb = cap }
    yt.run(c)
}

// "" when every build agrees with the interpreter; "refused" when the checked
// build turned the program down.
// `only` names the finding a reduction is after: the builds that cannot show it
// are skipped.
def judge(p: Prog, dir: str, only: str) -> Verdict {
    unbound = "";
    let want = expect(p, ROUNDS);
    if unbound != "" { return { kind: "generator", detail: "'" + unbound + "' is used and never bound" } }
    if want == none { return { kind: "large", detail: "" } }
    let src = dir + "/p.y";
    yt.write(src, source(p));
    let c = build(src, "always", dir + "/a");
    if c.code != 0 { return { kind: "generator", detail: yt.clip(c.out, 400) } }
    let r = play(dir + "/a", [], 0);
    if r.code != 0 || r.out != want! { return { kind: "generator", detail: "exit " + r.code as str + ", " + yt.first_diff(want!, r.out) } }
    if only == "leak" || only == "growth" { return grow(p, src, dir) }
    c = build(src, "poison", dir + "/p");
    if c.code != 0 { return { kind: c.code == 1 && c.out.contains("lifetime:") ? "refused" : "compiler", detail: yt.clip(c.out.replace("\n", " "), 400) } }
    r = play(dir + "/p", [], 2000000);
    if r.code != 0 || r.out != want! { return { kind: "poison", detail: "exit " + r.code as str + ", " + yt.first_diff(want!, r.out) } }
    c = build(src, "never", dir + "/n");
    if c.code != 0 { return { kind: "compiler", detail: yt.clip(c.out, 400) } }
    r = play(dir + "/n", [], 2000000);
    if r.code != 0 || r.out != want! { return { kind: "reuse", detail: "exit " + r.code as str + ", " + yt.first_diff(want!, r.out) } }
    if only == "reuse" { return { kind: "", detail: "" } }
    grow(p, src, dir)
}

// Many rounds. The interpreter is too slow for these; the collected build has
// just been shown to agree with it.
def grow(p: Prog, src: str, dir: str) -> Verdict {
    let b = bounded(p);
    let none_: Verdict = { kind: "", detail: "" };
    // a string that doubles inside an array would only measure itself
    if expect(b, 60) == none { return none_ }
    yt.write(src, source(b));
    // the trims can make two owners of something: no claim then
    if build(src, "never", dir + "/n").code != 0 || build(src, "always", dir + "/a").code != 0 { return none_ }
    let few = play(dir + "/n", [FEW as str, "live"], 2000000);
    if few.ms > 300 { return none_ }
    // strings that start doubling later still: the collected build shows it first
    let a = play(dir + "/a", [MANY as str], 2000000, 2);
    if a.code != 0 { return none_ }
    let many = play(dir + "/n", [MANY as str, "live"], 2000000);
    if many.code != 0 || many.out != a.out { return { kind: "growth", detail: "exit " + many.code as str + " after " + MANY as str + " rounds, " + yt.first_diff(a.out, many.out) } }
    let more = yt.num(many.err.trim(), 0) - yt.num(few.err.trim(), 0);
    if more > LEAK { return { kind: "leak", detail: more as str + " more blocks after " + MANY as str + " rounds than after " + FEW as str } }
    { kind: "long", detail: "" }
}

def finding(kind: str) -> bool { !(kind in ["", "long", "large", "refused"]) }

// ── reduction ───────────────────────────────────────────────────────────

// Every statement list in the program, so one statement can be cut from any.
def lists(xs: [T], out: [[T]]) -> void {
    out += [xs];
    for t in xs { for k in t.kids { if k.k == "block" { lists(k.kids, out) } } }
}

def smaller(p: Prog, kind: str, dir: str) -> Prog {
    let best = p;
    let again = true;
    let left = 60;
    while again && left > 0 {
        again = false;
        let all: [[T]] = [];
        lists(best.main, all);
        for f in best.fns { lists(f.body, all) }
        for xs in all {
            let i = xs.length - 1;
            while i >= 0 && left > 0 {
                let t = xs[i];
                if t.k != "tail" {
                    // a cut that unbinds a name makes the generator's own check fail
                    xs.remove(i);
                    left -= 1;
                    if judge(best, dir, kind).kind == kind { again = true } else { xs.insert(i, t) }
                }
                i -= 1
            }
        }
    }
    best
}

def one(seed: long, out: str) -> str {
    let t0_ = clock_us();
    let dir = yt.tmp_dir("fzown");
    let p = generate(seed);
    let v = judge(p, dir, "");
    if finding(v.kind) {
        // cutting a binding is the generator's own kind of error
        let s = v.kind == "generator" ? p : smaller(p, v.kind, dir);
        let w = judge(s, dir, v.kind);
        let f = out + "/own-" + v.kind + "-" + seed as str;
        let q = w.kind == v.kind ? s : p;
        yt.write(f + ".y", source(v.kind == "leak" || v.kind == "growth" ? bounded(q) : q));
        yt.write(f + ".txt", "ytest fuzz --own 1 " + seed as str + "\n" + v.kind + ": " + (w.kind == v.kind ? w.detail : v.detail) + "\n");
        v.detail = f + ".y: " + yt.first_line(w.kind == v.kind ? w.detail : v.detail)
    }
    fs.remove_all(dir);
    v.kind + "\t" + v.detail.replace("\t", " ") + "\t" + ((clock_us() - t0_) / 1000) as str
}

// ytest fuzz --own [ITER] [SEED]
def main(av: [str]) -> long {
    let iter = av.length > 0 ? yt.num(av[0], 500) : 500;
    let seed = av.length > 1 ? yt.num(av[1], 1) : clock_us() % 1000000;
    // FUZZ_SHOW=1 prints the program of one seed instead of running any
    if yt.env("FUZZ_SHOW", "") != "" { print(source(bounded(generate(seed)))); return 0 }
    let out = yc.abs_path(yt.env("FUZZ_OUT", "_check/fuzz"));
    fs.make_dirs(out);
    let jobs = yt.num(yt.env("FUZZ_JOBS", "8"), 8);
    println("fuzz --own: " + iter as str + " programs from seed " + seed as str + ", findings in " + out);
    let rs = yt.par_map(iter, jobs, (i: long) => one(seed + i, out));
    let n: {str => long} = {};
    let slow = 0;
    let why = yt.env("FUZZ_WHY", "") != "";   // say why each refused program was
    let slowest = 0;
    for i in 0..rs.length {
        let r = rs[i];
        let f = r.split("\t");
        let ms = f.length > 2 ? yt.num(f[2].trim(), 0) : 0;
        if ms > slow { slow = ms; slowest = seed + i }
        let kind = f.length > 0 ? f[0] : "lost";
        if r == "" || r.starts_with("FAIL") { kind = "lost"; f = [kind, "seed " + (seed + i) as str + ": " + r.trim().replace("\n", " ")] }
        n[kind] = (n[kind] ?? 0) + 1;
        if kind == "refused" && why { println("refused " + (seed + i) as str + ": " + f[1].replace("|", " ")) }
        if finding(kind) { println(kind + ": " + (f.length > 1 ? f[1] : "no result")) }
    }
    let ok = (n[""] ?? 0) + (n["long"] ?? 0);
    let bad = 0;
    for k in n { if finding(k) { bad += n[k]! } }
    println("fuzz --own: " + ok as str + " ran checked (" + (n["long"] ?? 0) as str + " of them " + MANY as str + " rounds in constant memory), "
        + (n["refused"] ?? 0) as str + " refused, " + (n["large"] ?? 0) as str + " too large, " + bad as str + " finding(s)");
    if slow > 5000 { println("fuzz --own: seed " + slowest as str + " took " + slow as str + " ms") }
    bad == 0 ? 0 : 1
}

export { main };
