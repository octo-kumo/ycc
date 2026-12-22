// flags: --gc=never
// The owned-string runtime on its own: reuse, append in place, both layouts.
ndef own_free(s: str) -> long = "y_own_free";
ndef own_dup(s: str) -> str = "y_own_dup";
ndef own_keep(s: str) -> str = "y_own_keep";
ndef own_app(s: str, x: str, own: str) -> str = "y_own_app";
ndef own_appb(s: str, b: byte, own: str) -> str = "y_own_appb";
import std.memstat;
let sum = 0;
// 300k strings of 1 KB, 300 MB in all, one alive at a time
let base = "0123456789abcdef".repeat(64);
for i in 0..3000 { let s = own_dup(base); sum += s.length + s[i % 1024] as long; own_free(s) }
println(sum);
// a queue of live strings among the dead ones
let q: [str] = [];
for i in 0..64 { q.push(own_dup("slot")) }
let bad = 0;
for i in 0..4000 {
    let k = (i * 7919) % 64;
    let old = q[k];
    if old.length != 4 && old[0] as long != 97 + (old.length % 26) { bad += 1 }
    own_free(old);
    let n = 5 + (i * 31) % 700;
    let t = own_dup("");
    let c = (97 + n % 26) as byte;
    t = own_appb(t, c, t);
    // a doubling fill keeps the buffer path busy
    while t.length * 2 <= n { t = own_app(t, t, t) }
    while t.length < n { t = own_appb(t, c, t) }
    q[k] = t
}
println(bad);
// large blocks go back to the system
let big = base.repeat(400);
for i in 0..20 { let s = own_dup(big); sum += s.length; own_free(s) }
println(sum);
// 0 owns nothing: s += x on a borrowed value copies it
let lit = "lit";
let a = own_app(lit, "eral", lit[3:3]);
println(a, lit, own_keep(a) == a);
// nor does it grow another owner's buffer in place, though there is room
let c = own_app(a, "!", lit[3:3]);
println(a, c);
