type Entity = { id: long }
type Named = { name: str } extends Entity;
type Tracked = { active: bool } extends Entity;
type User = {} extends Named, Tracked;

def label<T: Named>(x: T) { x.name }
def label(x: long) { "ID " + (x as str) }
let user: User = { id: 7, name: "Ada", active: true };
println(label(user));
println(label(7));

def describe(x: { city: str } extends Named, Tracked, prefix: str) {
    prefix + x.name + " in " + x.city
}
let local: { city: str } extends User = { ...user, city: "Toronto" };
println(describe(local, "User "));
println(label(local));

def combine(a: long, b: long = 2) { a + b }
def combine(a: float, b: float) { a - b }
def combine(a: str, b: str) { a + b }
let order = 0;
def mark(n: long) -> float {
    order = order * 10 + n;
    n as float
}
println(combine(1), " ", combine(b: mark(3), a: mark(2)), " ", order);
println(combine("hello", "!"));
let subtract: (float, float) -> float = combine;
def apply(f: (long, long) -> long) { f(2, 3) }
println(subtract(5.0, 3.0), " ", apply(combine));

def pick<T>(xs: [T]) { xs[0] }
def pick<T>(xs: [T], i: long) { xs[i] }
def pick(x: str) { x + "!" }
println(pick([3, 5]), pick([3, 5], 1), pick("ok"));
def classify<T>(x: T) { "generic" }
def classify(x: long) { "concrete" }
println(classify(5), " ", classify(true));
def access<T>(x: T) { x.name }
def access(x: long) { x + 2 }
println(access(3), " ", access(user));
let at: ([long], long) -> long = pick<long>;
println(at([1, 2], 1), " ", pick<long>([7]));
let describeUser: (User) -> str = label;
let describeId: (long) -> str = label;
println(describeUser(user), " ", describeId(user.id))
