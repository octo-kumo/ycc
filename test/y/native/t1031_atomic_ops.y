let c32: [i32] = [0];
let old1 = atomic_add(c32, 0, 5);
let old2 = atomic_add(c32, 0, 7);
println("i32=", old1, " ", old2, " ", c32[0]);

let c64: [long] = [10];
let cas_miss = atomic_cas(c64, 0, 99, 42);
let cas_hit = atomic_cas(c64, 0, 10, 42);
println("cas=", cas_miss, " ", cas_hit, " ", c64[0]);

let mm: [i32] = [50];
atomic_min(mm, 0, 80);
atomic_min(mm, 0, -5);
atomic_max(mm, 0, -10);
atomic_max(mm, 0, 12);
println("mm=", mm[0]);

let mu: [u32] = [10];
atomic_min(mu, 0, 3);
atomic_max(mu, 0, 100);
println("mu=", mu[0]);

// Multi-threaded atomic increment contention.
let shared: [long] = [0];
def worker(arr: [long]) -> void {
    for i in 0..5000 {
        atomic_add(arr, 0, 1);
    };
};
let t1 = spawn { worker(shared); };
let t2 = spawn { worker(shared); };
let t3 = spawn { worker(shared); };
let t4 = spawn { worker(shared); };
join(t1);
join(t2);
join(t3);
join(t4);
println("mt=", shared[0]);
