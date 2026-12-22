// none is the empty option; x! unwraps (like unwrap(x)); void is "no value".
let a: long? = none;
let b: long? = some(41);
println(a);
println(b);
println(a == none);
println(b == none);
println(b! + 1);
println(unwrap(b) == b!);
println(typeof(none));
println(typeof(b));
println(a as str);

// ! is postfix: it binds tighter than unary !
let f: bool? = some(false);
println(!f!);

// an option of a record, unwrapped then read
let r: {x: long}? = some({x: 7});
println(r!.x);

// disagreeing if arms make a void statement -- legal on its own
if (b! > 0) { 1 } else { "neg" };

// a def with a bare return is void; -> void discards the tail
def log(msg: str) {
    if (len(msg) == 0) { return; };
    println("log: " + msg);
};
log("");
log("hello");
def noisy(x: long) -> void { println(x); x * 100 };
noisy(3);