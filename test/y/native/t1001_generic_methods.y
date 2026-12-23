// Generic receiver methods (`def (s: Stack<T>) push(x: T)`), multiple
// instantiations, constrained methods, and generic operators.
type Stack<T> = { items: [T] };
def new Stack<T>() { { items: [] } }
def (s: Stack<T>) push(x: T) -> void { s.items += x; }
def (s: Stack<T>) len() -> long { len(s.items) }
def (s: Stack<T>) top() -> T { s.items[len(s.items) - 1] }

let ints = new Stack<long>();
ints.push(10);
ints.push(20);
println(ints.len(), " ", ints.top());

let strs = new Stack<str>();
strs.push("a");
strs.push("b");
println(strs.len(), " ", strs.top());
