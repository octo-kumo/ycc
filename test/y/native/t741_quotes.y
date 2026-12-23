// Quotes: the code as written, inserts in code, names, literals and f-strings,
// and nested through an insert. An f-string or a quote after a block is no call.
let name = "x\"y\n";
let n = 3;
println(${ def get_#{ "abc" }#() -> long { #{n}# } }$);
println(${ println("hi #{name}#", 'c', f"{a.#{ "f" }#} {{}} #{ "{" + name }#"); // it's #{ n }# }$
}$);
println(${
    let a = 1;
    #{ join(["a", "b"].map(x => ${ use(#{x}#, "}$"); }$), "\n    ") }#
}$ + "|" + ${}$ + ${ plain }$);
enum Color { Red, Green };
println(${ c == #{ Color.Red }# && #{ 1.5 }# #{ true }# #{ 'a' }# }$);
def f(x: str) { ${ [#{x}#] }$ }
println(f("1, 2"));
def after(n: long) -> str {
    let out = "";
    if n > 1 { out = "big " }
    f"{out}{n}"
}
def lines(xs: [str]) -> str {
    let out = "";
    for x in xs { out += x }
    ${ [#{ out }#] }$
}
def inline(n: long) -> str { let out = ""; if n > 1 { out = "big " } f"{out}{n}" }
println(inline(2), after(1), after(2), lines(["a", "b"]));
println(${ // a comment with }$ in it, and #{ this }# is text
    x /* }$ */ + 1 }$.length);
println(${
    let s = """two "lines"
#{ name }#""";
}$);
println(${ f"{ if #{ true }# { 1 } else { 2 } } #{ "{}" }#" }$, " ", ${ $ # } }$, " ", ${ '#{ "'" }#' }$);
