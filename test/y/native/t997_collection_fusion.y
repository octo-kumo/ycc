def even(x: long) { x % 2 == 0 }
def square(x: long) { x * x }
def sum(xs: [long]) {
    xs.filter(even).map(square).reduce((s, x) => s + x, 7)
}
let xs = [1, 2, 3, 4, 5, 6];
let empty: [long] = [];
println(sum(xs), " ", sum(empty));
let selected = xs.filter(even).map((x, i) => x + 10 * i);
selected += 99;
println(selected, " ", xs);
println(xs.map((x, i) => x + i).filter((x, i) => i % 2 == 0)
    .filter((x, i) => i != 1).map((x, i) => x + i));
println(xs.map(x => x > 3).filter(x => x));
let b: [byte; 3] = [1, 2, 3];
println(b.filter(x => x > 1).map(x => x + 3).reduce((s, x) => s + x, 0));

// Source and seed run once. Observable calls keep stage order.
let trace = "";
def source() { trace += "S"; [1, 2, 3] }
def seed() { trace += "I"; 10 }
let result = source().filter(x => { trace += "F"; x > 1 })
    .map(x => { trace += "M"; x * 2 })
    .reduce((s, x) => { trace += "R"; s + x }, seed());
println(trace, " ", result)
