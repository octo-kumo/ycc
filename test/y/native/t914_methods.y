type Rectangle = { width: long, height: long };
type Alias = Rectangle;
type Other = { width: long, height: long }; // expect-warning: type 'Other' is the same type as 'Rectangle'

def (r: Rectangle) area() -> long { r.width * r.height };
def (r: Other) area() -> long { r.width + r.height };
def (r: Alias) widen(amount: long = 1) -> Rectangle {
    r.width += amount;
    r
};
def (r: Rectangle) repeat(n: long) -> long {
    if (n == 0) { return r.area(); };
    self(r.widen(), n - 1)
};

def area() -> long { 99 };
let r: Rectangle = { width: 2, height: 3 };
let alias = r;
let other: Other = r;
let log = "";
def receiver() -> Alias { log += "r"; alias };
def argument() -> long { log += "a"; 2 };
println(receiver().widen(argument()).area());
println(log);
println(r.width);
println(other.area());
println(area());
println(r.repeat(2));
println(alias.width);

type Handler = { run: (long) -> long };
def (h: Handler) run(n: long) -> long { 0 };
def twice(x: long) -> long { x * 2 };
let h: Handler = { run: twice };
println(h.run(7));

type Stack = [long];
def (s: Stack) pop() -> long { 0 };
def (s: Stack) top() -> long { s[len(s) - 1] };
let s: Stack = [8, 9];
println(s.pop());
println(s.top());
