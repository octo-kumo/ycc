// Array methods reuse ordinary values, places, calls and control flow.
#{
    import quote from "./quote_codegen.y";
    let out = "type ArrayLowerCtx = { prefix: str, line: long, col: long, obj: Node, args: [Node], arr: Type, ft: Type, result: Type, elem: Type, esz: long };\n";
    let dispatch = "def array_lower(key: str, nargs: long, q: ArrayLowerCtx) -> Node {\n";
    let a = quote.mq_var("arr");
    let i = quote.mq_var("i");
    let el = quote.mq_var("el");
    let result = quote.mq_var("out");
    let fn = quote.mq_var("fn");
    let zero = quote.mq_leaf("num", "0");
    let one = quote.mq_leaf("num", "1");
    let stop = quote.mq_leaf("kw_break", "");
    let empty = quote.mq_node("array", ", elems: []");
    let no_type = "normtype({ k: K.tnone })";
    for n in 0..3 {
        let args: [str] = [];
        if (n >= 1) { args += el; };
        if (n >= 2) { args += i; };
        let call = quote.mq_call(fn, args);
        let reducer_args: [str] = [];
        if (n >= 1) { reducer_args += result; };
        if (n >= 2) { reducer_args += el; };
        let methods: [{ name: str, init: [str], body: [str], result: str, callback: bool }] = [
            { name: "foreach",
                init: [],
                body: [call], result: quote.mq_node("void"), callback: true },
            { name: "map",
                init: [quote.mq_decl("out", "q.result", empty)],
                body: [quote.mq_op("+", result, call)],
                result: result, callback: true },
            { name: "filter",
                init: [quote.mq_decl("out", "q.result", empty)],
                body: [quote.mq_if(call, [quote.mq_op("+", result, el)])],
                result: result, callback: true },
            { name: "all",
                init: [quote.mq_decl("out", no_type, quote.mq_leaf("bool", "true"))],
                body: [quote.mq_if(quote.mq_un("!", call), [quote.mq_set("out", quote.mq_leaf("bool", "false")), stop])],
                result: result, callback: true },
            { name: "some",
                init: [quote.mq_decl("out", no_type, quote.mq_leaf("bool", "false"))],
                body: [quote.mq_if(call, [quote.mq_set("out", quote.mq_leaf("bool", "true")), stop])],
                result: result, callback: true },
            { name: "find",
                init: [quote.mq_decl("out", "q.result", quote.mq_leaf("id", "none"))],
                body: [quote.mq_if(call, [quote.mq_set("out", quote.mq_call(quote.mq_leaf("id", "some"), [el])), stop])],
                result: result, callback: true },
            { name: "reduce",
                init: [quote.mq_decl("out", "q.result", "q.args[1]")],
                body: [quote.mq_set("out", quote.mq_call(fn, reducer_args))],
                result: result, callback: true },
            { name: "flat",
                init: [quote.mq_decl("out", "q.result", empty)],
                body: [quote.mq_op("+", result, el)],
                result: result, callback: false },
            { name: "index",
                init: [quote.mq_decl("value", "q.elem", "q.args[0]"), quote.mq_decl("out", no_type, quote.mq_leaf("num", "-1"))],
                body: [quote.mq_if(quote.mq_bin("==", el, quote.mq_var("value")), [quote.mq_set("out", i), stop])],
                result: result, callback: false },
        ];
        foreach (method in methods) {
            if (n == 0 || !(method.name in ["flat", "index"])) {
                let nodes = [quote.mq_decl("arr", "q.arr", "q.obj")];
                if (method.callback) { nodes += quote.mq_decl("fn", "q.ft", "q.args[0]", "callback"); };
                nodes += method.init;
                nodes += quote.mq_decl("i", no_type, zero);
                nodes += quote.mq_loop(quote.mq_bin("<", i, quote.mq_call(quote.mq_leaf("id", "len"), [a])),
                    [quote.mq_decl("el", "q.elem", quote.mq_index(a, i))] + method.body + [quote.mq_op("+", i, one)]);
                nodes += method.result;
                let name = "array_lower_" + method.name + n as str;
                out += "def " + name + "(q: ArrayLowerCtx) -> Node { " + quote.mq_block(nodes) + " };\n";
                dispatch += "if (key == \"" + method.name + "\"" + (method.name in ["flat", "index"] ? "" : (n == 2 ? " && nargs >= " : " && nargs == ") + n as str) + ") { return " + name + "(q); };\n";
            };
        };
    };
    let j = quote.mq_var("j");
    let value = quote.mq_var("value");
    let keyval = quote.mq_var("key");
    // One builder serves both methods and every comparator arity: the tree is
    // large, and so is the code that builds it.
    let obj = "(key == \"sort\" ? q.obj : " + quote.mq_node("slice", ", arr: q.obj, lo: " + quote.mq_node("void") + ", hi: " + quote.mq_node("void")) + ")";
    out += "def array_lower_cmp(nargs: long, q: ArrayLowerCtx) -> [Node] { let args: [Node] = []; if (nargs >= 1) { args += "
        + value + "; }; if (nargs >= 2) { args += " + keyval + "; }; args };\n";
    // Stable, in place and without allocation: runs of 16 by insertion,
    // then doubling widths merged by symmetric rotation (Kim and
    // Kutzner's SymMerge), O(n log^2 n) moves at worst and one compare
    // for a pair of runs already in order. Pending halves go on `todo`;
    // each split halves the range, so 64 levels of three words suffice.
    let v = (name: str) => quote.mq_var(name);
    let num = (value: long) => quote.mq_leaf("num", value as str);
    let let_ = (name: str, value: str) => quote.mq_decl(name, no_type, value);
    let bin = (op: str, x: str, y: str) => quote.mq_bin(op, x, y);
    let read = (name: str, index: str) => quote.mq_decl(name, "q.elem", quote.mq_index(a, index));
    // f(value, key) compared with zero
    let cmp = (op: str) => bin(op, quote.mq_node("call", ", callee: " + fn + ", args: array_lower_cmp(nargs, q), names: [], order: []"), zero);
    let push3 = (x: str, y: str, z: str) => quote.mq_block([x, y, z].map((e, k) => quote.mq_put(v("todo"), bin("+", v("sp"), num(k)), e))
        + [quote.mq_op("+", v("sp"), num(3))]);
    // reverse arr[from .. to)
    let reverse = (from: str, to: str) => quote.mq_block([let_("p", from), let_("r", bin("-", to, one)),
        quote.mq_loop(bin("<", v("p"), v("r")), [read("value", v("p")), quote.mq_put(a, v("p"), quote.mq_index(a, v("r"))),
            quote.mq_put(a, v("r"), v("value")), quote.mq_op("+", v("p"), one), quote.mq_op("-", v("r"), one)])]);
    let insertion = [read("key", i), let_("j", bin("-", i, one)),
        quote.mq_loop(bin(">=", j, v("lo")), [read("value", j), quote.mq_if(cmp("<="), [stop]),
            quote.mq_put(a, bin("+", j, one), value), quote.mq_op("-", j, one)]),
        quote.mq_put(a, bin("+", j, one), keyval), quote.mq_op("+", i, one)];
    let min_n = (name: str) => quote.mq_if(bin(">", v(name), v("n")), [quote.mq_set(name, v("n"))]);
    let half = (x: str, y: str) => bin(">>", bin("+", x, y), one);
    // Merge arr[lo..mid) with arr[mid..hi).
    let merge = [quote.mq_op("-", v("sp"), num(3)),
        let_("lo", quote.mq_index(v("todo"), v("sp"))), let_("mid", quote.mq_index(v("todo"), bin("+", v("sp"), one))),
        let_("hi", quote.mq_index(v("todo"), bin("+", v("sp"), num(2)))),
        quote.mq_if(bin("&&", bin("<", v("lo"), v("mid")), bin("<", v("mid"), v("hi"))), [
            quote.mq_block([read("value", bin("-", v("mid"), one)), read("key", v("mid")),
                quote.mq_if(cmp("<="), [quote.mq_leaf("kw_continue", "")])]),
            let_("centre", half(v("lo"), v("hi"))), let_("sum", bin("+", v("centre"), v("mid"))),
            let_("start", v("lo")), let_("stop", v("mid")),
            quote.mq_if(bin(">", v("mid"), v("centre")), [quote.mq_set("start", bin("-", v("sum"), v("hi"))), quote.mq_set("stop", v("centre"))]),
            quote.mq_loop(bin("<", v("start"), v("stop")), [let_("c", half(v("start"), v("stop"))),
                read("value", v("c")), read("key", bin("-", bin("-", v("sum"), one), v("c"))), let_("after", cmp(">")),
                quote.mq_if(v("after"), [quote.mq_set("stop", v("c"))]),
                quote.mq_if(quote.mq_un("!", v("after")), [quote.mq_set("start", bin("+", v("c"), one))])]),
            let_("end", bin("-", v("sum"), v("start"))),
            quote.mq_if(bin("&&", bin("<", v("start"), v("mid")), bin("<", v("mid"), v("end"))),
                [reverse(v("start"), v("mid")), reverse(v("mid"), v("end")), reverse(v("start"), v("end"))]),
            push3(v("lo"), v("start"), v("centre")), push3(v("centre"), v("end"), v("hi"))])];
    let nodes = [quote.mq_decl("arr", "q.arr", obj), quote.mq_decl("fn", "q.ft", "q.args[0]", "callback"),
        let_("n", quote.mq_call(quote.mq_leaf("id", "len"), [a])), let_("lo", zero),
        quote.mq_loop(bin("<", v("lo"), v("n")), [let_("hi", bin("+", v("lo"), num(16))), min_n("hi"), let_("i", bin("+", v("lo"), one)),
            quote.mq_loop(bin("<", i, v("hi")), insertion), quote.mq_set("lo", v("hi"))]),
        quote.mq_if(bin(">", v("n"), num(16)), [
            quote.mq_decl("todo", "normtype({ k: K.tarrfix, of: normtype({ k: K.tlong }), n: 192 })", quote.mq_node("arrrep", ", v: " + zero + ", n: 192")),
            let_("sp", zero), let_("width", num(16)),
            quote.mq_loop(bin("<", v("width"), v("n")), [let_("at", zero),
                quote.mq_loop(bin("<", bin("+", v("at"), v("width")), v("n")), [let_("top", bin("+", v("at"), bin("*", v("width"), num(2)))), min_n("top"),
                    push3(v("at"), bin("+", v("at"), v("width")), v("top")),
                    quote.mq_loop(bin(">", v("sp"), zero), merge), quote.mq_set("at", v("top"))]),
                quote.mq_op("*", v("width"), num(2))])]), a];
    out += "def array_lower_sort(key: str, nargs: long, q: ArrayLowerCtx) -> Node { " + quote.mq_block(nodes) + " };\n";
    dispatch += "if (key == \"sort\" || key == \"sorted\") { return array_lower_sort(key, nargs, q); };\n";
    let header = "normtype({ k: K.tptr, to: normtype({ k: K.tlong }) })";
    foreach (key in ["pop", "shift", "deq", "remove"]) {
        for n in 1..(key == "remove" ? 3 : 2) {
            let is_opt = key == "pop" || key == "shift" || key == "deq";
            let is_front = key == "shift" || key == "deq";
            let idx = key == "pop" ? quote.mq_bin("-", quote.mq_call(quote.mq_leaf("id", "len"), [a]), one) : is_front ? zero : "q.args[0]";
            let count = n == 2 ? "q.args[1]" : one;
            let limit = quote.mq_call(quote.mq_leaf("id", "len"), [a]);
            let ci = quote.mq_var("count");
            let ix = quote.mq_var("idx");
            let end = quote.mq_var("end");
            let word = (name: str, off: long) => quote.mq_decl(name, header, quote.mq_call(quote.mq_leaf("id", "ptr_from"),
                [quote.mq_bin("+", quote.mq_call(quote.mq_leaf("id", "ptr_addr"), [quote.mq_var("header")]), quote.mq_leaf("num", off as str))]));
            let bump = (name: str, op: str, by: str) => quote.mq_node("store", ", p: " + quote.mq_var(name) + ", v: "
                + quote.mq_bin(op, quote.mq_node("deref", ", e: " + quote.mq_var(name)), by));
            let nodes: [str] = [];
            if (is_opt) {
                nodes += quote.mq_decl("arr", "q.arr", "q.obj");
                nodes += quote.mq_decl("out", "q.result", quote.mq_leaf("id", "none"));
                let body: [str] = [];
                body += quote.mq_decl("idx", no_type, idx);
                body += quote.mq_decl("end", no_type, quote.mq_bin("-", limit, one));
                body += quote.mq_set("out", quote.mq_call(quote.mq_leaf("id", "some"), [quote.mq_index(a, ix)]));
                body += quote.mq_decl("header", header, quote.mq_node("narrow", ", e: " + a + ", typ: " + header));
                body += quote.mq_node("store", ", p: " + quote.mq_var("header") + ", v: " + end);
                if (is_front) {
                    body += word("cap", 8);
                    body += bump("cap", "-", one);
                    body += word("data", 16);
                    let slot = quote.mq_decl("slot", header, quote.mq_call(quote.mq_leaf("id", "ptr_from"), [quote.mq_node("deref", ", e: " + quote.mq_var("data"))]));
                    body += "(q.esz == 8 ? " + quote.mq_block([slot, quote.mq_node("store", ", p: " + quote.mq_var("slot") + ", v: " + zero)]) + " : " + quote.mq_node("void") + ")";
                    body += bump("data", "+", "normnode({ eid: 0, k: K.num, line: q.line, col: q.col, v: q.esz as str })");
                    body += word("front", 24);
                    body += bump("front", "+", one);
                } else {
                    // Zero vacated tail slot so GC does not retain popped references.
                    body += word("data", 16);
                    let tail_addr = quote.mq_bin("+", quote.mq_node("deref", ", e: " + quote.mq_var("data")), quote.mq_bin("*", end, quote.mq_leaf("num", "8")));
                    let slot = quote.mq_decl("slot", header, quote.mq_call(quote.mq_leaf("id", "ptr_from"), [tail_addr]));
                    body += "(q.esz == 8 ? " + quote.mq_block([slot, quote.mq_node("store", ", p: " + quote.mq_var("slot") + ", v: " + zero)]) + " : " + quote.mq_node("void") + ")";
                };
                nodes += quote.mq_if(quote.mq_bin(">", limit, zero), body);
                nodes += result;
            } else {
                nodes += quote.mq_decl("arr", "q.arr", "q.obj");
                nodes += quote.mq_decl("idx", no_type, idx);
                nodes += quote.mq_decl("count", no_type, count);
                if (n == 2) {
                    let invalid = quote.mq_bin("||", quote.mq_bin("||", quote.mq_bin("<", ix, zero), quote.mq_bin("<", ci, zero)),
                        quote.mq_bin("||", quote.mq_bin(">", ix, limit), quote.mq_bin(">", ci, quote.mq_bin("-", limit, ix))));
                    nodes += quote.mq_if(invalid, [quote.mq_index(a, quote.mq_leaf("num", "-1"))]);
                };
                let removed = n == 2 ? quote.mq_node("slice", ", arr: " + a + ", lo: " + ix + ", hi: " + quote.mq_bin("+", ix, ci)) : quote.mq_index(a, ix);
                nodes += quote.mq_decl("out", "q.result", removed);
                nodes += quote.mq_decl("end", no_type, quote.mq_bin("-", limit, ci));
                nodes += quote.mq_decl("i", no_type, ix);
                nodes += quote.mq_loop(quote.mq_bin("<", i, end), [quote.mq_put(a, i, quote.mq_index(a, quote.mq_bin("+", i, ci))), quote.mq_op("+", i, one)]);
                nodes += quote.mq_decl("header", header, quote.mq_node("narrow", ", e: " + a + ", typ: " + header));
                nodes += quote.mq_node("store", ", p: " + quote.mq_var("header") + ", v: " + end);
                nodes += result;
            };
            let name = "array_lower_" + key + n as str;
            out += "def " + name + "(q: ArrayLowerCtx) -> Node { " + quote.mq_block(nodes) + " };\n";
            dispatch += "if (key == \"" + key + "\"" + (key == "remove" ? " && len(q.args) == " + n as str : "") + ") { return " + name + "(q); };\n";
        };
    };
    let peek_nodes = [
        quote.mq_decl("arr", "q.arr", "q.obj"),
        quote.mq_decl("out", "q.result", quote.mq_leaf("id", "none")),
        quote.mq_if(quote.mq_bin(">", quote.mq_call(quote.mq_leaf("id", "len"), [a]), zero),
            [quote.mq_set("out", quote.mq_call(quote.mq_leaf("id", "some"), [quote.mq_index(a, quote.mq_bin("-", quote.mq_call(quote.mq_leaf("id", "len"), [a]), one))]))]),
        result,
    ];
    out += "def array_lower_peek(q: ArrayLowerCtx) -> Node { " + quote.mq_block(peek_nodes) + " };\n";
    dispatch += "if (key == \"peek\") { return array_lower_peek(q); };\n";
    foreach (key in ["push", "enq", "unshift"]) {
        let call = quote.mq_call(quote.mq_leaf("id", key == "unshift" ? "prepend" : "push"), ["q.obj", "q.args[0]"]);
        out += "def array_lower_" + key + "(q: ArrayLowerCtx) -> Node { " + quote.mq_call(quote.mq_leaf("id", "len"), [call]) + " };\n";
        dispatch += "if (key == \"" + key + "\") { return array_lower_" + key + "(q); };\n";
    };
    out + dispatch + "eprint(\"internal error: no lowering for array.\" + key); exit(1); q.obj };\n"
}#
