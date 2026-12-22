// flags: --gc=never
// expect-error: lifetime: this string would have two owners
// expect-error: 'queue' already holds it
// Only on the path that did not give 't' a string of its own.
let queue: [str] = [];
let all: [str] = [];
for i in 0..6 {
    let s = "job " + i as str;
    let t = s;
    if i % 2 == 0 { t = "even " + i as str }
    queue.push(s);
    all.push(t);
    if queue.length > 1 { queue.shift() }
}
println(queue, all);
