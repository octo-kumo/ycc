import std.par;

println("cpus_ok=", par.threads() >= 1);

let p = par.pool(4);
let out: [long] = [0; 1000];
p.for_range(0, 1000, (i: long) => { out[i] = i * 2; });
let s = 0;
for i in 0..1000 { s += out[i]; };
println("for_range=", s);

let grid: [long] = [0; 64];
p.for_2d(8, 8, (x: long, y: long) => { grid[y * 8 + x] = x + y * 10; });
println("for_2d=", grid[0], " ", grid[7], " ", grid[63]);

let res: [long] = [0; 2];
p.scope((sc) => {
    sc.spawn(() => { res[0] = 111; });
    sc.spawn(() => { res[1] = 222; });
});
println("scope=", res[0], " ", res[1]);

let xs: [long] = [];
for i in 0..1000 { xs += 999 - i; };
let piped = par.arr(xs)
    .filter((x: long) => x % 2 == 0)
    .map((x: long) => x * 3)
    .sort()
    .collect();
println("pipe_len=", len(piped), " first=", piped[0], " last=", piped[len(piped) - 1]);

let sum = par.arr(xs).map((x: long) => x).reduce(10, (a: long, b: long) => a + b);
println("reduce=", sum);

let fxs = par.map_to(par.arr(xs).with_pool(p), (x: long) => (x as f32) * 0.5f).collect();
let rsum = par.reduce_to(par.arr(xs).with_pool(p), 0.0, (acc: float, x: long) => acc + (x as float), (a: float, b: float) => a + b);
println("map_reduce_to=", len(fxs), " ", f"{fxs[0]:.1f}", " ", f"{rsum:.1f}");

// Nested parallelism on the same pool must not deadlock.
let nested: [long] = [0; 64];
p.for_range(0, 8, (r: long) => {
    p.for_range(0, 8, (c: long) => {
        nested[r * 8 + c] = r * 10 + c;
    });
});
println("nested=", nested[0], " ", nested[63]);

let v = try grid.view([8, 8]) catch { _ => { exit(1); } };
println("view=", v[2][3], " clamp=", v.clamped(-1, 9), " pad=", v.at(9, 9, -7));

p.close();
// Running on a closed pool falls back inline instead of hanging.
let after: [long] = [0; 4];
p.for_range(0, 4, (i: long) => { after[i] = i + 1; });
println("after_close=", after[0] + after[1] + after[2] + after[3]);
