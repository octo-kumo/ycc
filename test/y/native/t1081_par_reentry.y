import std.par;

let p = par.pool(4);
let done = [0; 3];
p.scope(sc => {
    for i in 0..32 {
        sc.spawn(() => {
            atomic_add(done, 0, 1);
            sc.spawn(() => {
                atomic_add(done, 1, 1);
                sc.spawn(() => { atomic_add(done, 2, 1); });
            });
        });
    };
});
println(done);

// A callback can close the pool while other workers still need to join
// this dispatch. The in-flight job must finish before they stop.
let hits = [0; 8];
p.for_range(0, 8, i => {
    p.close();
    atomic_add(hits, i, 1);
});
p.close();
p.for_range(0, 8, i => { hits[i] += 1; });
println(hits);
