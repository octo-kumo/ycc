// Strings that are still in use when their owner lets go of them, one shape
// each. Under --gc=never the old bytes would be reused, under --gc=poison they
// are overwritten: every line must be what a collected build prints.
let g = "";
for i in 0..3 { g = "g" + i as str }

// a store goes to the array its name meant before the value was worked out
let a = ["a"];
let b = ["b"];
let first = a;
for i in 0..3 { a[0] = i as str }
def other() -> str { a = b; "x" }
a[0] = other();
println(first, a, b);
a = first;
a.push(other());
println(first, a, b);
a = first;
a += other();
println(first, a, b);

// a new array holds its strings for itself
let fixed = ["f"];
let sum = fixed + g;
let front = g :: fixed;
let both = [g] + fixed;
g = "g" + 7 as str;
println(sum, front, both);

// what runs at the end of a scope runs after its value and its saved arguments
def late() -> str { defer { g = "late" + 1 as str }; g }
println(late(), g);
def saved(n: long) -> void { defer println("saved", g, n); defer { g = "saved" + n as str }; g = "now" + n as str }
for i in 0..2 { saved(i) }
for i in 0..2 { let x = { defer { g = "in" + i as str }; g }; println(x, g) }
let queue = ["q0", "q1"];
def unqueue() -> void { defer queue.pop(); println(queue.length) }
unqueue();
unqueue();
println(queue);

// a store's own value, returned or kept
let slot = [""];
def put(s: str) -> str { slot[0] = s }
for i in 0..2 { let v = put("abc"); slot[0] = i as str; println(v.length, slot) }

// push and unshift count
let counted: [str] = [];
for i in 0..3 { println(counted.push(i as str), counted.unshift("-" + i as str)); if counted.length > 4 { counted.pop() } }
println(counted);

// the loop's own name is given a borrowed string
for i in 0..2 { for e in ["p", "q"] { e = g; g = "e" + i as str; println(e) } }

// a callback nobody names here
let turn = (n: long) => { g = "turn" + n as str; };
for i in 0..3 { let was = g; [i].foreach(turn); println(was, g) }

// arrays that a function returns are made of its literals too
def pair(k: long) -> [str] { if k > 1 { ["x", "y"] } else { ["z"] } }
let made = pair(2);
for i in 0..3 { made[i % 2] = i as str }
println(made);
def step() -> str { g = g + "k"; "c" }
def listed() -> [str] { let x = g; [step(), x] }
for i in 0..3 { println(listed(), g) }
let drop = (xs: [str]) => { xs.pop(); };
let given = ["one", "two"];
drop(given);
println(given);
