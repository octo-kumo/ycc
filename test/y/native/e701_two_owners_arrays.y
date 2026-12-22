// flags: --gc=never
// expect-error: lifetime: this string would have two owners
// expect-error: 'queue' already holds it
let queue: [str] = [];
let all: [str] = [];
for i in 0..5 {
    let s = "job " + i as str;
    queue.push(s);
    all.push(s);
    if queue.length > 2 { queue.shift() }
}
println(queue, all);
