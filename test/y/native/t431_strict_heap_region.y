// flags: -W heap
// The heap report and regions: a region places what it allocates, and what the defs it calls allocate:
// none of this repeats unfreed. `heap { .. }` takes its block back out.
def scratch(i: long) -> [long] { [i, i * 2] }
let cache: [str] = [];
for i in 0..3 {
    region {
        let row = scratch(i) + [i];
        let s = row.length as str + "x";
        heap { cache += "c" + i as str; } // expect-warning: heap: this string concatenation repeats in a loop // expect-warning: heap: this conversion repeats in a loop
        println(s);
    }
}
println(cache);
