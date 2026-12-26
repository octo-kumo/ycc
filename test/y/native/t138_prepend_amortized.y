// a *= v inserts at the front, in place, in amortized O(1): the header's
// fourth word counts the free slots before data, a prepend steps data
// back one slot, and when there is no room the elements move right
// by max(len, 8) slots, in the same block if pops have made room.

// a random mix of prepends and pushes agrees with a model: the prepended
// values in reverse, then the pushed ones
let seed = 12345;
def rnd(n: long) -> long {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    seed % n
};
def check(a: [long], fr: [long], bk: [long]) -> bool {
    let n = len(fr);
    let ok = len(a) == n + len(bk);
    for j in 0..n { if (a[j] != fr[n - 1 - j]) { ok = false; }; };
    for k in 0..len(bk) { if (a[n + k] != bk[k]) { ok = false; }; };
    ok
};
let a: [long] = [];
let fr: [long] = [];
let bk: [long] = [];
let ok = true;
for i in 0..3000 {
    if (rnd(3) == 0) { a += i; bk += i; } else { a *= i; fr += i; };
    if (i % 101 == 0) { ok = ok && check(a, fr, bk); };
};
println(ok && check(a, fr, bk));
println(len(a));

// packed bytes, the same way
let b: [byte] = [];
let bf: [long] = [];
let bb: [long] = [];
let bok = true;
for i in 0..3000 {
    let v = i % 251;
    if (rnd(2) == 0) { b += v as byte; bb += v; } else { b *= v as byte; bf += v; };
};
let wide: [long] = [];
foreach (x in b) { wide += x; };
println(check(wide, bf, bb));

// the header never moves: an alias sees every prepend and push
let al = a;
al *= -1;
al += -2;
println(a[0]);
println(a[len(a) - 1]);
println(len(al) == len(a));

// copies and slices own their elements
let cp = a[0:4];
cp *= 99;
println(cp);
println(a[0:4]);

// a literal has no room in front; strings and nested arrays prepend too
let lit = [3, 4];
lit *= 2;
lit *= 1;
println(lit);
let ss = ["c"];
ss *= "b";
ss *= "a";
println(ss);
let nn = [[3]];
nn *= [2];
nn += [4];
nn *= [1];
println(nn);

// many prepends: linear time, and memory within a small factor of the data
let h = heap_used();
let big: [long] = [];
for i in 0..20000 { big *= i; };
println(heap_used() - h <= 5 * 8 * 20000);
println(big[0] + big[19999]);

// A reverse queue must reuse space at the back. Check both the small
// allocation floor and a full-length slide, through aliases and a later push.
let q = [0];
let alias = q;
let packed: [byte] = [0; 13];
let sum = 0;
for i in 0..16 { alias.unshift(i); q.pop(); packed.unshift(i as byte); packed.pop(); }
let before = heap_used();
for i in 16..4096 {
    alias.unshift(i);
    sum += q.pop()!;
    packed.unshift((i % 251) as byte);
    if packed.pop()! != ((i - 13) % 251) as byte { exit(1); }
}
println(heap_used() == before, " ", sum, " ", q[0]);
packed.push(7);
println(packed[0] as long, " ", packed[12] as long, " ", packed[13] as long);
