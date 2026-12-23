// su_inline.y -- the snippet suites: loops and comprehensive.
//
// Each program runs through BOTH copies -- compiled by the reference and run,
// and compiled by the C copy and run -- and the expected text must appear in
// each side's output, checked separately so one engine regressing alone still
// fails. A compile failure is that side's output, so the same check covers the
// error-message cases. The whole-file loop cases must print the same bytes and
// exit the same way, 0 or 1.
import fs;
import yt;
import yc;

// The C copy's side: compile, run; a failed compile answers its diagnostics.
def copy_run(file: str) -> yt.Res {
    let b = yt.tmp("bin");
    let r = yc.compile(yc.CYCC, [], file, b, 60);
    if (r.code != 0) {
        return { code: 1, out: r.out, err: "", timed_out: false, ms: 0, us: 0 };
    };
    let o = yc.run_bin(b, [], "", 10);
    fs.remove_file(b);
    o
};

def snippet(name: str, code: str, want: str) {
    let f = yt.tmp("src") + ".y";
    yt.write(f, code);
    let r = yc.ref_run(f, "", 10 * yt.SCALE);
    let c = copy_run(f);
    fs.remove_file(f);
    let rok = r.out.contains(want);
    let cok = c.out.contains(want);
    if (rok && cok) {
        yt.pass(name);
    } else {
        yt.fail(name, "");
        if (!rok) { yt.say("  REF missing: " + want + " (got: " + r.out + ")"); };
        if (!cok) { yt.say("  CPY missing: " + want + " (got: " + c.out + ")"); };
    };
};

def silent(name: str, code: str) {
    let f = yt.tmp("src") + ".y";
    yt.write(f, code);
    let r = yc.ref_run(f, "", 10 * yt.SCALE);
    let c = copy_run(f);
    fs.remove_file(f);
    yt.check(name, r.code == 0 && c.code == 0 && r.out == "" && c.out == "",
        "REF(ec=" + r.code as str + "): '" + r.out + "' / CPY(ec=" + c.code as str + "): '" + c.out + "'");
};

def whole(name: str, file: str) {
    let r = yc.ref_run(file, "", 10 * yt.SCALE);
    let b = yt.tmp("bin");
    let cc = yc.compile(yc.CYCC, [], file, b, 60);
    if (cc.code != 0) {
        yt.fail(name + " (compilation failed)", yt.clip(cc.out, 300));
        return;
    };
    let c = yc.run_bin(b, [], "", 10);
    fs.remove_file(b);
    if (r.code != 0 && r.code != 1) {
        yt.fail(name + " (reference side crashed/hung, exit=" + r.code as str + ")", "");
    } else if (c.code != 0 && c.code != 1) {
        yt.fail(name + " (binary crashed/hung, exit=" + c.code as str + ")", "");
    } else {
        yt.check(name, r.out == c.out && r.code == c.code, "REF(ec=" + r.code as str + "): " + yt.clip(r.out, 200)
            + " / CPY(ec=" + c.code as str + "): " + yt.clip(c.out, 200));
    };
};

// The loop-suite programs run whole: both copies print the same and exit 0 or 1.
let LOOP_FILES = [
    "test_while.y",
    "test_for.y",
    "test_foreach.y",
    "test_forrange.y",
    "helloworld.y",
    "pi.y",
    "array.y",
    "leftfold.y",
];

// [name, program, text the output must hold]: the loop cases, then the
// precedence regressions the audit turned up.
let LOOPS = [
    // Regression: existing examples
    ["while: basic counter", "let i = 0; while (i < 5) { i = i + 1; }; println(i);\n", "5"],
    ["while: accumulator", "let s = 0; let i = 1; while (i <= 100) { s = s + i; i = i + 1; }; println(s);\n", "5050"],
    ["while: zero iterations", "let x = 42; while (false) { x = 0; }; println(x);\n", "42"],
    ["while: nested", "let total = 0; let i = 0; while (i < 3) { let j = 0; while (j < 3) { total = total + 1; j = j + 1; }; i = i + 1; }; println(total);\n", "9"],
    ["for: basic", "let s = 0; for (let i = 0; i < 5; i = i + 1) { s = s + i; }; println(s);\n", "10"],
    ["for: countdown", "let s = \"\"; for (let i = 5; i > 0; i = i - 1) { s = s + i as str; }; println(s);\n", "54321"],
    ["for: step by 3", "let c = 0; for (let i = 0; i < 10; i = i + 3) { c = c + 1; }; println(c);\n", "4"],
    ["for: no init", "let i = 3; let s = 0; for (; i > 0; i = i - 1) { s = s + i; }; println(s);\n", "6"],
    ["for: zero iterations", "let x = 99; for (let i = 10; i < 5; i = i + 1) { x = 0; }; println(x);\n", "99"],
    ["for: nested", "let s = 0; for (let i = 0; i < 4; i = i + 1) { for (let j = 0; j < 4; j = j + 1) { s = s + 1; }; }; println(s);\n", "16"],
    ["foreach: sum array", "let s = 0; foreach (x in [10, 20, 30]) { s = s + x; }; println(s);\n", "60"],
    ["foreach: string concat", "let r = \"\"; foreach (w in [\"a\", \"b\", \"c\"]) { r = r + w; }; println(r);\n", "abc"],
    ["foreach: empty array", "let x = 42; foreach (i in []) { x = 0; }; println(x);\n", "42"],
    ["foreach: over range()", "let s = 0; foreach (i in range(5)) { s = s + i; }; println(s);\n", "10"],
    ["foreach: nested", "let s = 0; foreach (a in [1, 2]) { foreach (b in [10, 20]) { s = s + a * b; }; }; println(s);\n", "90"],
    ["foreach: single element", "let s = 0; foreach (x in [7]) { s = x; }; println(s);\n", "7"],
    ["range: 0..5", "let s = 0; for i in 0..5 { s = s + i; }; println(s);\n", "10"],
    ["range: 3..7", "let s = 0; for i in 3..7 { s = s + i; }; println(s);\n", "18"],
    ["range: empty (start==end)", "let x = 42; for i in 5..5 { x = 0; }; println(x);\n", "42"],
    ["range: empty (start>end)", "let x = 42; for i in 10..3 { x = 0; }; println(x);\n", "42"],
    ["range: nested", "let s = 0; for i in 0..3 { for j in 0..3 { s = s + i + j; }; }; println(s);\n", "18"],
    ["range: expression bounds", "let n = 3; let s = 0; for i in 0..n*2 { s = s + 1; }; println(s);\n", "6"],
    ["range: variable used after loop", "let last = 0; for i in 0..10 { last = i; }; println(last);\n", "9"],
    ["loop in function", "def sum_to(n: long) -> long { let s = 0; for i in 0..n+1 { s = s + i; }; s }; println(sum_to(10));\n", "55"],
    ["function with while", "def fib(n: long) -> long { let a = 0; let b = 1; let i = 0; while (i < n) { let t = a + b; a = b; b = t; i = i + 1; }; a }; println(fib(10));\n", "55"],
    ["foreach with function call", "def double(x: long) -> long { x * 2 }; let s = 0; foreach (v in [1, 2, 3]) { s = s + double(v); }; println(s);\n", "12"],
    ["loop building array result", "let s = 0; for i in 1..6 { s = s + i * i; }; println(s);\n", "55"],
    ["precedence: mul before add", "println(2 * 3 + 4);\n", "10"],
    ["precedence: left-assoc subtraction", "println(10 - 2 - 3);\n", "5"],
    ["precedence: left-assoc division", "println(100 / 10 / 2);\n", "5"],
    ["precedence: mixed", "println(2 + 3 * 4 - 1);\n", "13"],
    ["precedence: comparison lower than arithmetic", "println(2 + 3 > 4);\n", "true"],
    ["precedence: parens override", "println((2 + 3) * 4);\n", "20"],
    ["negative float", "println(-3.14);\n", "-3.14"],
    ["negative float: -0.5", "println(-0.5);\n", "-0.5"],
    ["else if chain", "let x = 2; if (x == 1) { println(\"one\"); } else if (x == 2) { println(\"two\"); } else { println(\"other\"); };\n", "two"],
    ["else if: falls to else", "let x = 9; if (x == 1) { println(\"one\"); } else if (x == 2) { println(\"two\"); } else { println(\"other\"); };\n", "other"],
    ["if without else", "if (true) { println(\"yes\"); };\n", "yes"],
    ["cons operator", "println(0 :: [1, 2, 3]);\n", "[0, 1, 2, 3]"],
    ["empty array slice", "let a: [long] = []; println(a[0:1]);\n", "[]"],
    ["modulo precedence", "println(10 % 3 + 1);\n", "2"],
];

// [name, program, text the output must hold], by feature group. A compile
// failure is the copy's output, so the error-message cases use the same check.
let COMP = [
    // Builtins: typeof
    ["typeof: long", "println(typeof(42));\n", "long"],
    ["typeof: float", "println(typeof(3.14));\n", "float"],
    ["typeof: str", "println(typeof(\"hi\"));\n", "str"],
    ["typeof: bool", "println(typeof(true));\n", "bool"],
    ["typeof: none", "println(typeof(none));\n", "none"],
    ["typeof: option", "let o: long? = some(1); println(typeof(o));\n", "long?"],
    ["typeof: array", "println(typeof([1,2]));\n", "[long]"],
    // The spelling is the one a diagnostic gives the same type (m16): types.y has
    // one renderer, so `typeof` and "expected { a: long }" cannot drift apart.
    ["typeof: record", "println(typeof({a:1}));\n", "{ a: long }"],
    ["typeof: function", "def f(x: long) -> long { x }; println(typeof(f));\n", "(long) -> long"],
    ["typeof: nested function", "def g(f: (long) -> long) -> long { f(1) }; println(typeof(g));\n", "((long) -> long) -> long"],
    ["typeof: fixed array", "let a: [long; 2] = [1,2]; println(typeof(a));\n", "[long; 2]"],
    ["typeof: mutex", "let m = mutex(); println(typeof(m));\n", "mutex"],
    // Builtins: as str
    ["as str: long", "println(42 as str);\n", "42"],
    ["as str: float", "println(3.14 as str);\n", "3.140000"],
    ["as str: bool", "println(true as str);\n", "true"],
    ["as str: none", "println(none as str);\n", "none"],
    ["as str: array", "println([1,2] as str);\n", "[1, 2]"],
    ["as str: map", "println({a:1} as str);\n", "{a: 1}"],
    // Builtins: to long
    ["to long: integer string", "println(\"123\" to long);\n", "123"],
    ["to long: float string is not a whole number", "println(\"3.14\" to long);\n", "none"],
    ["to long: negative", "println(\"-42\" to long);\n", "-42"],
    // print separates its arguments with a space only when they are strings, so
    // two longs come out as "2-2": the point here is that -2.75 gives -2 and not
    // -3, which is what separates truncation from floor.
    ["as long: float truncates toward zero", "println(2.75 as long, -2.75 as long);\n", "2-2"],
    ["to long: rejects fractions", "println(2.75 to long);\n", "none"],
    // Builtins: to float
    ["to float: fraction", "println(\"3.14\" to float);\n", "3.140000"],
    ["to float: negative", "println(\"-0.5\" to float);\n", "-0.500000"],
    ["to float: long widens", "println(7 to float);\n", "7.000000"],
    ["to float: precision loss", "println(9007199254740993 to float);\n", "none"],
    // An exponent is not read: the scan stops at the 'e', the same way to long
    // stops at the '.' -- one tolerance for both, so a value cannot behave
    // differently depending on which conversion it went through.
    ["to float: no exponent is not read", "println(\"1e9\" to float);\n", "none"],
    // Builtins: len
    ["len: string", "println(len(\"hello\"));\n", "5"],
    ["len: array", "println(len([1,2,3]));\n", "3"],
    ["len: empty array", "println(len([]));\n", "0"],
    ["len: empty string", "println(len(\"\"));\n", "0"],
    // Builtins: ord/chr
    ["ord: A", "println(ord(\"A\"));\n", "65"],
    ["ord: a", "println(ord(\"a\"));\n", "97"],
    ["chr: 65", "println(chr(65));\n", "A"],
    ["chr: 97", "println(chr(97));\n", "a"],
    // String slicing
    ["slice: middle", "println(\"hello\"[1:4]);\n", "ell"],
    ["slice: from start", "println(\"hello\"[:2]);\n", "he"],
    ["slice: to end", "println(\"hello\"[3:]);\n", "lo"],
    ["slice: empty", "println(\"hello\"[2:2]);\n", ""],
    // Builtins: split/join
    ["split: comma", "println(split(\"a,b,c\", \",\"));\n", "[a, b, c]"],
    ["split: space", "println(split(\"x y z\", \" \"));\n", "[x, y, z]"],
    ["join: dash", "println(join([\"x\",\"y\",\"z\"], \"-\"));\n", "x-y-z"],
    ["join: empty sep", "println(join([\"a\",\"b\",\"c\"], \"\"));\n", "abc"],
    // Builtins: trim
    ["trim: spaces", "println(trim(\"  hi  \"));\n", "hi"],
    ["trim: tabs", "println(trim(\"\\t\\thello\\t\\t\"));\n", "hello"],
    ["trim: no whitespace", "println(trim(\"clean\"));\n", "clean"],
    // Builtins: index_of/last_index_of
    ["index_of: found", "println(index_of(\"hello\", \"ll\"));\n", "2"],
    ["index_of: not found", "println(index_of(\"hello\", \"xyz\"));\n", "-1"],
    ["last_index_of: found", "println(last_index_of(\"hello\", \"l\"));\n", "3"],
    ["last_index_of: not found", "println(last_index_of(\"hello\", \"xyz\"));\n", "-1"],
    // Removed builtins
    ["push is gone", "let a = [1,2]; println(push(a, 3));\n", "undefined function 'push'"],
    ["prepend is gone", "let a = [1,2]; println(prepend(0, a));\n", "undefined function 'prepend'"],
    // Builtins: map_get/map_set
    // Maps (dynamic) are a separate type from records (static structs):
    // {K: V} with a hashable key type K and one homogeneous value type V.
    // Quoted keys make a map literal; record keys are identifiers. Keying is
    // symbolic: a.key for records, a['key'] for maps. (map_get/map_set/push
    // are gone -- symbol ops replace them.)
    ["map: get existing", "let m = {\"a\": 1}; println(m[\"a\"]);\n", "1"],
    ["map: get missing", "let m = {\"a\": 1}; println(m[\"b\"]);\n", "none"],
    ["map: set overwrite", "let m = {\"a\": 1}; m[\"a\"] = 2; println(m[\"a\"]);\n", "2"],
    ["map: set new key", "let m = {\"a\": 1}; m[\"b\"] = 3; println(m[\"b\"]);\n", "3"],
    ["map: homogeneous values", "let m = {\"a\": 1, \"b\": 2}; println(m[\"b\"]);\n", "2"],
    ["map_get is gone", "let m = {\"a\": 1}; println(map_get(m, \"a\"));\n", "undefined function 'map_get'"],
    ["map_set is gone", "let m = {\"a\": 1}; map_set(m, \"a\", 2);\n", "undefined function 'map_set'"],
    // Records: spread
    ["spread: after explicit keys", "let b = {x: 1, y: 2}; println({a: 0, ...b});\n", "{a: 0, x: 1, y: 2}"],
    ["spread: two sources, later wins", "let b = {x: 1, y: 2}; let c = {y: 9, z: 3}; println({...b, ...c});\n", "{x: 1, y: 9, z: 3}"],
    ["spread: explicit key after spread wins", "let b = {x: 1, y: 2}; println({...b, y: 100});\n", "{x: 1, y: 100}"],
    ["spread: copy", "let b = {x: 1, y: 2}; println({...b});\n", "{x: 1, y: 2}"],
    ["spread: source untouched", "let b = {x: 1}; let d = {...b, w: 4}; println(b);\n", "{x: 1}"],
    ["spread: field read from result", "let b = {x: 1}; let d = {...b, w: 4}; println(d.w);\n", "4"],
    // Records: field assignment
    ["dot-assign: overwrite", "let s = {a: 1, b: 2}; s.a = 9; println(s.a);\n", "9"],
    ["dot-assign: leaves others", "let s = {a: 1, b: 2}; s.a = 9; println(s.b);\n", "2"],
    // A record's shape is fixed at compile time (struct layout): writing a
    // field the shape does not have is a compile error.
    ["dot-assign: new key is rejected", "let s = {a: 1}; s.c = 7; println(s.c);\n", "record has no field 'c'"],
    ["dot-assign: string key form is map-only", "let r = {k: \"v\"}; r[\"k\"] = \"w\"; println(r.k);\n", "cannot index { k: str } (only arrays and maps)"],
    ["index-assign: map string key", "let m = {\"k\": \"v\"}; m[\"k\"] = \"w\"; println(m[\"k\"]!);\n", "w"],
    ["dot-assign: visible through an alias", "let n = {inner: {n: 1}}; let t = n.inner; t.n = 5; println(n.inner.n);\n", "5"],
    ["index-assign still works", "let a = [1,2,3]; a[1] = 20; println(a);\n", "[1, 20, 3]"],
    // Postfix: field access
    ["dot then index", "let m = { xs: [10, 20, 30] }; println(m.xs[1]);\n", "20"],
    ["dot then index in arithmetic", "let m = { xs: [10, 20, 30] }; println(m.xs[0] + m.xs[2]);\n", "40"],
    ["not of a field", "let m = { flag: false }; println(!m.flag);\n", "true"],
    ["negate a field", "let m = { n: 5 }; println(-m.n);\n", "-5"],
    ["index then dot", "let arr = [{v: 7}, {v: 8}]; println(arr[1].v);\n", "8"],
    ["nested fields", "let n = { inner: { deep: 5 } }; println(n.inner.deep);\n", "5"],
    ["field of a string", "let m = { name: \"hi\" }; println(m.name);\n", "hi"],
    // Operators: short-circuit logic
    ["and: truth table TT", "println(true && true);\n", "true"],
    ["and: truth table TF", "println(true && false);\n", "false"],
    ["or: truth table FT", "println(false || true);\n", "true"],
    ["or: truth table FF", "println(false || false);\n", "false"],
    ["and: right side not evaluated", "def boom() -> bool { println(999); true }; if (false && boom()) { println(\"bad\"); } else { println(\"ok\"); };\n", "ok"],
    ["or: right side not evaluated", "def boom() -> bool { println(999); true }; if (true || boom()) { println(\"ok\"); };\n", "ok"],
    ["and: guards an out-of-range index", "let a = [1,2]; let i = 5; if (i < len(a) && a[i] == 1) { println(\"bad\"); } else { println(\"guarded\"); };\n", "guarded"],
    ["or: guards an out-of-range index", "let a = [1,2]; let i = 5; if (i >= len(a) || a[i] == 1) { println(\"guarded\"); };\n", "guarded"],
    // Operators: array concat and compound assignment
    ["array + array", "let a = [1,2]; let b = [3,4]; println(a + b);\n", "[1, 2, 3, 4]"],
    ["array + element", "let a = [1,2]; println(a + 9);\n", "[1, 2, 9]"],
    ["element + array", "let a = [1,2]; println(0 + a);\n", "[0, 1, 2]"],
    ["array literals on both sides", "println([1,2] + [3]);\n", "[1, 2, 3]"],
    ["array + leaves operands alone", "let a = [1,2]; let b = a + 3; println(a);\n", "[1, 2]"],
    ["array + with strings stays an array", "let s = [\"x\"]; println(s + \"y\");\n", "[x, y]"],
    ["empty array + element", "println([] + 1);\n", "[1]"],
    ["array + empty array", "let a = [1]; println(a + []);\n", "[1]"],
    ["compound: array append", "let a = [1,2]; a += 3; println(a);\n", "[1, 2, 3]"],
    ["compound: array concat", "let a = [1]; a += [2,3]; println(a);\n", "[1, 2, 3]"],
    ["compound: numeric add", "let n = 10; n += 5; println(n);\n", "15"],
    ["compound: numeric sub", "let n = 10; n -= 3; println(n);\n", "7"],
    ["compound: numeric mul", "let n = 10; n *= 3; println(n);\n", "30"],
    ["compound: numeric div", "let n = 12; n /= 4; println(n);\n", "3"],
    ["compound: string append", "let s = \"ab\"; s += \"cd\"; println(s);\n", "abcd"],
    ["compound: in a loop", "let i = 0; while (i < 3) { i += 1; }; println(i);\n", "3"],
    // Operators: arithmetic
    ["add", "println(2 + 3);\n", "5"],
    ["subtract", "println(10 - 4);\n", "6"],
    ["multiply", "println(3 * 4);\n", "12"],
    ["divide", "println(20 / 4);\n", "5"],
    ["modulo", "println(10 % 3);\n", "1"],
    ["precedence: mul before add", "println(2 + 3 * 4);\n", "14"],
    ["precedence: parens", "println((2 + 3) * 4);\n", "20"],
    ["precedence: left-assoc div", "println(100 / 10 / 2);\n", "5"],
    ["precedence: left-assoc sub", "println(10 - 2 - 3);\n", "5"],
    // Signed division: operands are NOT wrapped through unsigned (an older
    // engine did that to dodge signed-overflow UB in + - *, which silently turned
    // / and % into UNSIGNED division -- 7 / -2 gave 0 and -7 / 2 gave
    // 9223372036854775804). These cases pin the current, signed result.
    ["divide: negative divisor", "println(7 / -2);\n", "-3"],
    ["divide: negative dividend", "println(-7 / 2);\n", "-3"],
    ["divide: both negative", "println(-7 / -2);\n", "3"],
    ["modulo: negative divisor", "println(7 % -2);\n", "1"],
    ["modulo: negative dividend", "println(-7 % 2);\n", "-1"],
    // LONG_MIN / -1 overflows: idiv raises #DE, so both compilers wrap to
    // LONG_MIN (and LONG_MIN % -1 is 0) instead of trapping.
    ["divide: LONG_MIN by -1", "let mn = -9223372036854775807 - 1; println(mn / -1);\n", "-9223372036854775808"],
    ["modulo: LONG_MIN by -1", "let mn = -9223372036854775807 - 1; println(mn % -1);\n", "0"],
    // Operators: comparison
    ["less than: true", "println(1 < 2);\n", "true"],
    ["less than: false", "println(2 < 1);\n", "false"],
    ["greater than: true", "println(3 > 2);\n", "true"],
    ["greater than: false", "println(2 > 3);\n", "false"],
    ["less or equal: true", "println(2 <= 2);\n", "true"],
    ["greater or equal: true", "println(3 >= 3);\n", "true"],
    // Lexicographic string ordering (both compilers; strcmp semantics).
    ["str less than: true", "println(\"a\" < \"b\");\n", "true"],
    ["str less than: false", "println(\"b\" < \"a\");\n", "false"],
    ["str prefix is smaller", "println(\"ab\" < \"abc\");\n", "true"],
    ["str empty is smallest", "println(\"\" < \"a\");\n", "true"],
    ["str case: upper before lower", "println(\"Z\" < \"a\");\n", "true"],
    ["str greater or equal", "println(\"apple\" >= \"apple\");\n", "true"],
    // byte type and byte/string conversion
    ["bytes: length", "println(len(bytes(\"Hello\")));\n", "5"],
    ["bytes: first element", "let b = bytes(\"Hello\"); println(b[0]);\n", "72"],
    ["bytes: round trip", "println(from_bytes(bytes(\"round trip\")));\n", "round trip"],
    ["bytes: empty string", "println(len(bytes(\"\")));\n", "0"],
    ["from_bytes: literal", "let b: [byte] = [104, 105]; println(from_bytes(b));\n", "hi"],
    ["byte: annotated array literal", "let b: [byte] = [1, 2, 3]; println(b as str);\n", "b'\\x01\\x02\\x03'"],
    ["byte: widens to long", "let b: [byte] = [41]; let n = b[0] + 1; println(n);\n", "42"],
    ["byte: unsigned above 127", "let b: [byte] = [200]; println(b[0]);\n", "200"],
    ["byte: push and index", "let b: [byte] = []; b += 65; b += 66; println(from_bytes(b));\n", "AB"],
    ["byte: slice", "let b: [byte] = [97, 98, 99, 100]; println(from_bytes(b[1:3]));\n", "bc"],
    ["as str: array of long", "println([1, 2, 3] as str);\n", "[1, 2, 3]"],
    ["as str: array of str", "println([\"a\", \"b\"] as str);\n", "[a, b]"],
    ["as str: nested array", "println([[1, 2], [3]] as str);\n", "[[1, 2], [3]]"],
    ["equal: true", "println(5 == 5);\n", "true"],
    ["equal: false", "println(5 == 6);\n", "false"],
    ["not equal: true", "println(5 != 6);\n", "true"],
    ["not equal: false", "println(5 != 5);\n", "false"],
    // Operators: logical
    ["and: true", "println(true && true);\n", "true"],
    ["and: false", "println(true && false);\n", "false"],
    ["or: true", "println(false || true);\n", "true"],
    ["or: false", "println(false || false);\n", "false"],
    ["not: true", "println(!false);\n", "true"],
    ["not: false", "println(!true);\n", "false"],
    ["complex logical", "println(1 < 2 && 3 > 2 || false);\n", "true"],
    // Operators: unary
    ["unary minus", "println(-5);\n", "-5"],
    ["unary minus expr", "println(-(2 + 3));\n", "-5"],
    ["double negative", "println(-(-5));\n", "5"],
    ["prefix -- is decrement", "let x = 5; --x; println(x);\n", "4"],
    // Operators: cons
    ["cons: to array", "println(0 :: [1,2,3]);\n", "[0, 1, 2, 3]"],
    ["cons: to empty", "println(42 :: []);\n", "[42]"],
    ["cons: chained", "println(1 :: 2 :: [3]);\n", "[1, 2, 3]"],
    // Operators: slice
    // A postfix chain straight off an array literal parses fine: the parser runs
    // parse_primary (which builds the literal) and then its own postfix loop, so
    // [1,2,3][0:2] slices the literal itself — no binding needed.
    ["slice: full", "let a = [1,2,3,4]; println(a[0:4]);\n", "[1, 2, 3, 4]"],
    ["slice: literal operand", "println([1,2,3][0:2]);\n", "[1, 2]"],
    ["index: literal operand", "println([1,2,3][1]);\n", "2"],
    ["slice: partial", "let a = [1,2,3,4]; println(a[1:3]);\n", "[2, 3]"],
    ["slice: from start", "let a = [1,2,3,4]; println(a[:2]);\n", "[1, 2]"],
    ["slice: to end", "let a = [1,2,3,4]; println(a[2:]);\n", "[3, 4]"],
    ["slice: all", "let a = [1,2,3,4]; println(a[:]);\n", "[1, 2, 3, 4]"],
    ["slice: empty result", "let a = [1,2,3]; println(a[2:1]);\n", "[]"],
    // Literals: numeric formats
    ["hex literal", "println(0xff);\n", "255"],
    ["hex literal: uppercase", "println(0xFFAB);\n", "65451"],
    ["hex literal: mixed case prefix", "println(0XFF);\n", "255"],
    ["binary literal", "println(0b101);\n", "5"],
    ["binary literal: uppercase prefix", "println(0B1111);\n", "15"],
    ["radix: arithmetic", "println(0x10 + 0b10);\n", "18"],
    ["radix: underscores", "println(0xdead_beef);\n", "3735928559"],
    ["radix: negative", "println(-0x10);\n", "-16"],
    ["exponent: integer mantissa", "println(1e3);\n", "1000.000000"],
    ["exponent: float mantissa", "println(1.5e2);\n", "150.000000"],
    ["exponent: negative exponent", "println(2.5e-2);\n", "0.025000"],
    ["decimal still works", "println(42);\n", "42"],
    ["float still works", "println(1.25);\n", "1.250000"],
    // Functions: basic
    ["function: simple", "def add(a: long, b: long) -> long { a + b }; println(add(2, 3));\n", "5"],
    ["function: no params", "def answer() -> long { 42 }; println(answer());\n", "42"],
    ["function: string return", "def greet(name: str) -> str { \"Hello \" + name }; println(greet(\"World\"));\n", "Hello World"],
    // Functions: recursion
    ["recursion: factorial", "def fact(n: long) -> long { if (n <= 1) { 1 } else { n * self(n - 1) } }; println(fact(5));\n", "120"],
    ["recursion: fibonacci", "def fib(n: long) -> long { if (n < 2) { n } else { self(n-1) + self(n-2) } }; println(fib(10));\n", "55"],
    ["recursion: countdown", "def count(n: long) -> str { if (n <= 0) { \"done\" } else { n as str + \" \" + self(n-1) } }; println(count(3));\n", "3 2 1 done"],
    ["self: still the recursion handle", "def fact(n: long) -> long { if (n <= 1) { 1 } else { n * self(n - 1) } }; println(fact(5));\n", "120"],
    ["self: usable as a parameter name", "def f(self: long) -> long { self + 1 }; println(f(41));\n", "42"],
    ["self: usable as a local name", "def g() -> long { let self = 5; self * 2 }; println(g());\n", "10"],
    // Functions: early return
    ["return: guard clause", "def f(n: long) -> long { if (n < 0) { return 0 - n; }; n * 2 }; println(f(-5));\n", "5"],
    ["return: falls through", "def f(n: long) -> long { if (n < 0) { return 0 - n; }; n * 2 }; println(f(3));\n", "6"],
    ["return: skips rest of body", "def f() -> long { return 1; 999 }; println(f());\n", "1"],
    ["return: out of a while loop", "def f(xs: [long]) -> long { let i = 0; while (i < len(xs)) { if (xs[i] > 10) { return xs[i]; }; i = i + 1; }; 0 - 1 }; println(f([1, 2, 42, 7]));\n", "42"],
    ["return: loop finishes without returning", "def f(xs: [long]) -> long { let i = 0; while (i < len(xs)) { if (xs[i] > 10) { return xs[i]; }; i = i + 1; }; 0 - 1 }; println(f([1, 2]));\n", "-1"],
    ["return: bare return makes a void def", "def f() { return; }; println(f());\n", "got void"],
    ["return: bare return in a typed def", "def f() -> long { return; }; println(f());\n", "'return': expected long, got void"],
    ["return: -> void discards the tail", "def f(x: long) -> void { println(x); x }; f(4);\n", "4"],
    ["return: value in a void def", "def f() -> void { return 1; };\n", "'return': expected void, got long"],
    ["return: nested in inner function", "def outer() -> long { def inner(n: long) -> long { if (n > 0) { return 7; }; 0 }; inner(1) + 1 }; println(outer());\n", "8"],
    // Void: disagreeing if arms
    // When the arms of an if/else disagree on a type, the whole if is void: a
    // statement, legal on its own, rejected wherever a value is needed.
    ["void-if: legal as a statement", "if (true) { 1 } else { \"a\" }; println(2);\n", "2"],
    ["void-if: agreeing arms keep their type", "let x = if (false) { 1 } else { 2 }; println(x);\n", "2"],
    ["void-if: cannot be bound", "let x = if (true) { 1 } else { \"a\" };\n", "cannot bind a void value to 'x'"],
    ["void-if: cannot be printed", "println(if (true) { 1 } else { \"a\" });\n", "got void"],
    ["void-if: cannot be an argument", "def f(v) { v }; f(if (true) { 1 } else { \"a\" });\n", "'f' arg 0: cannot pass a void value"],
    ["void-if: cannot be returned as a value", "def f() -> long { if (true) { 1 } else { \"a\" } };\n", "branch value: expected long, got str"],
    // Options: none and postfix !
    ["none: prints as none", "let a: long? = none; println(a);\n", "none"],
    ["none: is-none check", "let a: long? = none; println(a == none);\n", "true"],
    ["none: some is not none", "let a: long? = some(0); println(a == none);\n", "false"],
    ["none: a plain value is not an option", "let a: long? = 5;\n", "expected long?, got long"],
    ["none: str is not optional", "let s = \"x\"; println(s == none);\n", "'==' compares str with none"],
    ["null: is gone", "let x = null;\n", "undefined variable 'null'"],
    ["unwrap-!: some value", "let a: long? = some(41); println(a! + 1);\n", "42"],
    ["unwrap-!: same as unwrap()", "let a: str? = some(\"hi\"); println(a! == unwrap(a));\n", "true"],
    ["unwrap-!: on a map read", "let m = {\"k\": 7}; println(m[\"k\"]! * 6);\n", "42"],
    ["unwrap-!: binds tighter than unary !", "let b: bool? = some(false); println(!b!);\n", "true"],
    ["unwrap-!: none traps", "let a: long? = none; println(a!);\n", "runtime error: unwrap of none"],
    ["unwrap-!: != still lexes", "let a = 1; println(a != 2);\n", "true"],
    ["unwrap-!: needs an option", "let a = 1; println(a!);\n", "unwrap needs an option"],
    // Functions: closures
    ["closure: capture", "def outer() { let x = 10; def inner() { x + 5 }; inner() }; println(outer());\n", "15"],
    ["closure: counter", "def make_counter() { let n = 0; def inc() { n = n + 1; n }; inc }; let c = make_counter(); c(); c(); println(c());\n", "3"],
    // Functions: higher-order
    ["HOF: map", "def map(f: (long) -> long, xs: [long]) -> [long] { let r: [long] = []; foreach (x in xs) { r += f(x) }; r }; def double(x: long) { x * 2 }; println(map(double, [1,2,3]));\n", "[2, 4, 6]"],
    ["HOF: filter", "def filter(p: (long) -> bool, xs: [long]) -> [long] { let r: [long] = []; foreach (x in xs) { if (p(x)) { r += x; 0; } else { 0; }; 0 }; r }; def is_even(x: long) { x % 2 == 0 }; println(filter(is_even, [1,2,3,4,5]));\n", "[2, 4]"],
    ["HOF: reduce", "def reduce(f: (long, long) -> long, acc: long, xs: [long]) -> long { foreach (x in xs) { acc = f(acc, x) }; acc }; def add(a: long, b: long) { a + b }; println(reduce(add, 0, [1,2,3,4,5]));\n", "15"],
    // Functions: anonymous
    ["anonymous: immediate", "println((def(x: long) { x * 2 })(5));\n", "10"],
    ["anonymous: as arg", "def apply(f: (long) -> long, x: long) { f(x) }; println(apply(def(n: long) { n + 1 }, 10));\n", "11"],
    // Data types: arrays
    ["array: literal", "println([1, 2, 3]);\n", "[1, 2, 3]"],
    ["array: empty", "println([]);\n", "[]"],
    ["array: index", "let a = [10, 20, 30]; println(a[1]);\n", "20"],
    ["array: nested", "let a = [[1,2], [3,4]]; println(a[1][0]);\n", "3"],
    ["array: mixed types is rejected", "println([1, \"two\", true, none]);\n", "array element: expected long, got str"],
    // Data types: maps
    ["map: literal", "println({a: 1, b: 2});\n", "{a: 1, b: 2}"],
    ["map: empty", "println({});\n", "{}"],
    ["map: dot access", "let m = {x: 42}; println(m.x);\n", "42"],
    ["map: nested", "let m = {a: {b: 1}}; println(m.a.b);\n", "1"],
    ["map: function value", "let m = {f: def(x: long) { x * 2 }}; println(m.f(5));\n", "10"],
    // Data types: strings
    ["string: concat", "println(\"Hello\" + \" \" + \"World\");\n", "Hello World"],
    ["string: with number", "println(\"Value: \" + 42 as str);\n", "Value: 42"],
    ["string: escapes", "println(\"Line1\\nLine2\");\n", "Line1\nLine2"],
    ["string: tab", "println(\"Col1\\tCol2\");\n", "Col1\tCol2"],
    ["string: hex escape", "println(\"\\x41\\x42\\x43\");\n", "ABC"],
    // Control flow: if/else
    ["if: true branch", "if (true) { println(\"yes\"); };\n", "yes"],
    ["if: false branch", "if (false) { println(\"no\"); } else { println(\"yes\"); };\n", "yes"],
    ["if-else chain", "let x = 2; if (x == 1) { println(\"one\"); } else if (x == 2) { println(\"two\"); } else { println(\"other\"); };\n", "two"],
    ["if: nested", "if (true) { if (false) { println(\"inner\"); } else { println(\"outer\"); } };\n", "outer"],
    // Control flow: while
    ["while: counter", "let i = 0; while (i < 5) { i = i + 1 }; println(i);\n", "5"],
    ["while: accumulator", "let s = 0; let i = 1; while (i <= 10) { s = s + i; i = i + 1 }; println(s);\n", "55"],
    ["while: nested", "let total = 0; let i = 0; while (i < 3) { let j = 0; while (j < 3) { total = total + 1; j = j + 1 }; i = i + 1 }; println(total);\n", "9"],
    // Control flow: for
    ["for: basic", "let s = 0; for (let i = 0; i < 5; i = i + 1) { s = s + i }; println(s);\n", "10"],
    ["for: countdown", "let s = \"\"; for (let i = 5; i > 0; i = i - 1) { s = s + i as str }; println(s);\n", "54321"],
    ["for: nested", "let s = 0; for (let i = 0; i < 3; i = i + 1) { for (let j = 0; j < 3; j = j + 1) { s = s + 1 } }; println(s);\n", "9"],
    // Control flow: foreach
    ["foreach: sum", "let s = 0; foreach (x in [1,2,3,4,5]) { s = s + x }; println(s);\n", "15"],
    ["foreach: string concat", "let r = \"\"; foreach (w in [\"a\", \"b\", \"c\"]) { r = r + w }; println(r);\n", "abc"],
    ["foreach: nested", "let s = 0; foreach (a in [1,2]) { foreach (b in [10,20]) { s = s + a * b } }; println(s);\n", "90"],
    // Control flow: for..in range
    ["range: 0..5", "let s = 0; for i in 0..5 { s = s + i }; println(s);\n", "10"],
    ["range: 3..7", "let s = 0; for i in 3..7 { s = s + i }; println(s);\n", "18"],
    ["range: nested", "let s = 0; for i in 0..3 { for j in 0..3 { s = s + i + j } }; println(s);\n", "18"],
    // Declarations
    ["let: basic", "let x = 42; println(x);\n", "42"],
    ["let: reassign", "let x = 1; x = 2; println(x);\n", "2"],
    ["const: basic", "const x = 42; println(x);\n", "42"],
    ["def: function", "def f() { 99 }; println(f());\n", "99"],
    // Edge cases
    ["trailing comma: array", "println([1, 2, 3,]);\n", "[1, 2, 3]"],
    ["trailing comma: map", "println({a: 1, b: 2,});\n", "{a: 1, b: 2}"],
    ["nested structures", "let data = {arr: [1, 2], val: 3}; let a = data.arr; println(a[1] + data.val);\n", "5"],
    ["deep nesting", "let a = [[[[42]]]]; println(a[0][0][0][0]);\n", "42"],
    // Error cases
    // A type/name error is a STATIC error: the checker rejects the file, the
    // compiler prints "L:C: error: ..." and exits 1 without writing a binary.
    // Both compilers must say it, so these cases match the diagnostic itself.
    ["undefined variable", "println(undefined_var);\n", "undefined_var"],
    ["type error: call non-function", "let x = 42; x();\n", "is not a function"],
    // An unterminated literal list is a syntax error, not a silently dropped
    // expression: the parser plants an "err" node and the checker reports it.
    ["unclosed paren is rejected", "println((1 + 2);\n", "unexpected ';' (expected ',' or ')')"],
    ["unclosed bracket is rejected", "let a = [1, 2; println(a);\n", "unexpected ';' (expected ',' or ']')"],
    // Arity is a STATIC error, reported by the type checker with the call's
    // line:col ("'add' takes 2 args, got 1"); nothing is emitted, nothing runs.
    // (It was a run-time check in the old engines, where a short call read the
    // argument array past its end -- see test/y/native/e05_badcall.y.)
    ["arity: too few args", "def add(a: long, b: long) -> long { a + b }; println(add(1));\n", "takes 2 args, got 1"],
    ["arity: too many args", "def one(a: long) -> long { a }; println(one(1, 2));\n", "takes 1 args, got 2"],
    ["arity: args to a no-arg function", "def z() -> long { 7 }; println(z(1));\n", "takes 0 args, got 1"],
    // Self-hosted compiler
];

// Programs that must print nothing and exit 0.
let SILENT = [
    ["empty program", "\n"],
];

def loops() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (n in LOOP_FILES) {
        let f = yc.ROOT + "/test/y/examples/" + n;
        cs += yt.case_of("loops", n, () => whole(n, f));
    };
    foreach (t in LOOPS) {
        cs += yt.case_of("loops", t[0], () => snippet(t[0], t[1], t[2]));
    };
    cs
};

def comprehensive() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (t in COMP) {
        cs += yt.case_of("comprehensive", t[0], () => snippet(t[0], t[1], t[2]));
    };
    foreach (t in SILENT) {
        cs += yt.case_of("comprehensive", t[0], () => silent(t[0], t[1]));
    };
    cs
};

export { loops, comprehensive, snippet };
