// A wrapped branch and a plain success, including the payload-free case.
type Msg = { text: str }
type Code = { code: long }
def pick(n: long) -> Result<long, Msg> {
    if n > 0 { n } else { {error: {text: "missing"}} }
}
def save(n: long) -> Result<void, str> {
    if n > 0 {} else { {error: "no"} }
}
let done: Result<void, Msg> = {} as Ok<void>
println(done, " ", save(0), " ", save(1))
println(pick(1).fold(x => x, e => 0), " ", pick(0).fold(x => x, e => len(e.text)))
// The catch variable has one type, not a union of two copies of str.
try { try save(1); try save(0); } catch e => println(e)
def fault(i: long) {
    if i == 0 { fail {text: "bad"} }
    if i == 1 { fail {code: i} }
    if i == 2 { fail {text: "again"} }
    i
}
def forward(n: long) {
    let x = try fault(n)
    if x == 3 { fail {code: 3} }
    try pick(x)
}
def explain(t: Result<long, Msg | Code>) -> str {
    match t {
        {value: x} => "ok:" + x as str,
        {error: e} => match e {
            Msg m => m.text,
            Code c => "code:" + c.code as str
        }
    }
}
for i in 0..5 { println(explain(forward(i))) }
