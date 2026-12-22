type Problem = { message: str, code: long };
type Success = { value: str };
type Failure = { error: Problem };
let calls = 0;
def fetch(x: long) -> Result<long, Problem> {
    calls++;
    if (x < 0) { return { error: { message: "negative", code: x } }; };
    { value: x }
}
// Reordered structural result, different success type, same error type.
def format(x: long) -> Failure | Success {
    defer println("leave ", x);
    for n in 0..2 {
        defer println("turn ", n);
        let y = try fetch(x - n) + 10;
        if (n == 1) { return { value: y as str }; };
    }
    { value: "unreachable" }
}
for x in 0..2 {
    let r = format(x);
    println(match r { Success s => s.value, Failure e => e.error.message + e.error.code as str });
}
println(calls);

def compare(r: Result<long, Problem>) -> Result<bool, Problem> {
    defer println("compared");
    { value: 9 < try r }
}
type Compared = { value: bool };
let ok = compare(fetch(10)) as Compared;
let bad = compare(fetch(-2)) as Failure;
println(ok.value, " ", bad.error.code);

// The caller's region can be unwound safely when the Err predates it.
def guarded(r: Result<long, Problem>) -> Result<long, Problem> {
    defer println("end");
    region {
        let a = [2, 5];
        defer println("cleanup ", a[0]);
        println(try r);
    }
    r
}
let same = guarded(fetch(-3)) as Failure;
println(same.error.message, " ", same.error.code);

// A typed binding widens a member literal to Result before the block
// returns it. Do not infer only the initializer's type for the tag test.
def local_result() -> Result<long, str> {
    let n = try { let r: Result<long, str> = { error: "context" }; r };
    { value: n + 1 }
}
type TextError = { error: str };
let local_error = local_result() as TextError;
println(local_error.error);

def contextual(early: bool) -> Result<str, str> {
    let s = try if (early) { return { error: "early" }; }
        else { let r: Result<str, str> = { value: "context" }; r };
    { value: s + "!" }
}
let success = contextual(false) as Success;
println(success.value);
let failure = contextual(true) as TextError;
println(failure.error);
