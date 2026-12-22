// The bitwise operators: & | ^ ~ on integers (a byte widens, the result
// is a long), << and the two right shifts, >> (arithmetic: the sign fills
// in) and >>> (logical: zeros fill in), and their compound forms.
println(12 & 10);                     // 8
println(12 | 10);                     // 14
println(12 ^ 10);                     // 6
println(~0);                          // -1
println(~5);                          // -6
println(~~7);                         // 7
println(-~5);                         // 6
println(1 << 10);                     // 1024
println(1024 >> 3);                   // 128
println(1024 >>> 3);                  // 128
println(-16 >> 2);                    // -4
println(-16 >>> 60);                  // 15
println(-1 >>> 1);                    // 9223372036854775807
println(1 << 63);                     // -9223372036854775808
println(-1 ^ 0x7FFF_FFFF_FFFF_FFFF);  // -9223372036854775808
println(0xDEAD_BEEF & 0xFFFF);        // 48879
println(0xDEAD_BEEF >> 16);           // 57005
println(0b1010 | 0b0101);             // 15
println(0xFFFF_FFFF_FFFF_FFFF);       // -1 (a radix literal is its 64 bits)
println(0x8000_0000_0000_0000 >>> 63);  // 1

// precedence: below + - * / %, above the comparisons (unlike C), and
// & before ^ before |
println(6 & 3 == 2);                  // true ((6 & 3) == 2)
println(1 | 2 ^ 3 & 4);               // 3
println(1 << 2 + 3);                  // 32
println(1 + 2 << 3);                  // 24
println(2 * 3 & 4);                   // 4
println(1 << 4 & 0xF0);               // 16
println(1 << 3 > 7);                  // true
println(5 & 4 != 0 && 2 | 1 == 3);    // true
let xs = [9];
println(1 | 2 :: xs);                 // [3, 9] (:: is looser still)
println(~xs[0]);                      // -10 (postfix first)

// the count: 64 or more shifts every bit out (0, or the sign for >>); a
// literal 0 to 63 is an immediate
let n = 3;
println(1 << n);                      // 8
let big = 64;
println(7 << big);                    // 0
println(7 >> big);                    // 0
println(-7 >> big);                   // -1
println(7 >>> big);                   // 0
println(-7 >>> big);                  // 0
let huge = 1000;
println(-7 >> huge);                  // -1
println(1 << 64);                     // 0
println(-1 >> 64);                    // -1
println(-1 >>> 64);                   // 0
println(5 << 0);                      // 5
println(3 << 63);                     // -9223372036854775808
println(1 << 0x10);                   // 65536
let n63 = 63;
println(1 << n63);                    // -9223372036854775808
println(-8 >> n63);                   // -1
println(8 >> n63);                    // 0
let zero = 0;
println(-5 >> zero);                  // -5

// the left operand first, then the right, each once
let trace = "";
def lhs() -> long { trace += "l"; 1 };
def rhs() -> long { trace += "r"; 4 };
println(lhs() << rhs());              // 16
println(lhs() & rhs());               // 0
println(trace);                       // lrlr

// bytes widen: the result is a long, never cut to 8 bits
let b1: byte = 0xF0;
let b2: byte = 0x3C;
println(b1 & b2);                     // 48
println(b1 | b2);                     // 252
println(b1 ^ b2);                     // 204
println(b1 << 4);                     // 3840
println(b1 >> 4);                     // 15
println(~b1);                         // -241
println(typeof(b1 & b2));             // long
let nb = ~b1 as byte;
println(nb);                          // 15 (a byte store keeps the low 8 bits)

// compound forms on every place: a variable, a byte, an element, a field
let x = 0b1100;
x &= 0b1010;
println(x);                           // 8
x |= 3;
println(x);                           // 11
x ^= 0xF;
println(x);                           // 4
x <<= 4;
println(x);                           // 64
x >>= 2;
println(x);                           // 16
x = -1;
x >>>= 60;
println(x);                           // 15
let v = { x ^= 5 };
println(v);                           // 10 (the value stored)
let by: byte = 0xF0;
by |= 0x10F as byte;
println(by);                          // 255 (the low 8 bits of 0x1FF)
by <<= 4;
println(by);                          // 240
by ^= by;
println(by);                          // 0
let arr = [1, 2, 3];
let calls = 0;
def bump() -> long { calls += 1; calls };
arr[bump()] |= 8;
println(arr);                         // [1, 10, 3]
println(calls);                       // 1 (the index is evaluated once)
let bs: [byte] = [0x0F, 0xF0];
bs[0] <<= 5;
bs[1] >>= 4;
println(bs[0]);                       // 224 (0x1E0, packed: 0xE0)
println(bs[1]);                       // 15
let rec = { flags: 0 };
rec.flags |= 1 << 2;
rec.flags |= 1 << 5;
rec.flags &= ~(1 << 2);
println(rec.flags);                   // 32

// a global from a function, and a captured variable
let mask = 0;
def setbit(b: long) { mask |= 1 << b; };
setbit(0);
setbit(3);
println(mask);                        // 9
def collect() -> long {
    let m = 0;
    let set = def(b: long) { m |= 1 << b; };
    set(1);
    set(4);
    m
};
println(collect());                   // 18

// conditions still take a bool: test a bit with != 0
let flags = 0b101;
if (flags & 4 != 0) { println("bit 2"); };
if (flags & 2 == 0) { println("no bit 1"); };

// two everyday uses: counting bits and a hash (FNV-1a, 64 bits)
def popcount(w: long) -> long {
    let c = 0;
    while (w != 0) {
        c += w & 1;
        w >>>= 1;
    };
    c
};
println(popcount(0));                 // 0
println(popcount(0xF0F0));            // 8
println(popcount(-1));                // 64
def fnv1a(s: str) -> long {
    let h = 0xcbf2_9ce4_8422_2325;
    for i in 0..len(s) {
        h ^= byte_at(s, i);
        h *= 0x100_0000_01b3;
    };
    h
};
println(fnv1a(""));                   // -3750763034362895579
println(fnv1a("a"));                  // -5808556873153909620
println(fnv1a("hello"));              // -6615550055289275125

// maximal munch: no spaces needed
let m = -1;
m>>>=60;
println(m);                           // 15
println(m<<2|1);                      // 61
println(m>>1^m&3);                    // 4 ((m >> 1) ^ (m & 3))
println(~m&0xFF);                     // 240
m<<=1;
println(m);                           // 30
