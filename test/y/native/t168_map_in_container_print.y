// Printing a map nested inside another value used to print its heap address:
// gen_val_tostr_rax (the walk that formats a value already in hand) had arms
// for str, bool, float, arrays, options, records and unions, and fell through
// to y_long_tostr for anything else -- so a map inside an array, an option or
// a record came out as `[140062647910408]`, a number that changes every run
// and describes nothing. The map now formats the way `as str` gives it, with
// its keys quoted when they are strings (04-types.tex: maps as "{"k": v, ...}").
let d = { "k": 1, "j": 26 };
let empt: {str => long} = { };
let raw: [byte] = [1, 2, 255];
// a literal's keys are strings; a long-keyed map is built from an annotated
// empty one (04-types.tex, Maps)
let nums: {long => str} = { };
nums[1] = "one";
nums[2] = "two";

// every container that reaches the value walk
println("in array: ", [d, d]);
println("in fixed array: ", [d; 2]);
println("in option: ", some(d));
println("in array of options: ", [some(d), none]);
println("alone: ", d);
println("empty: ", empt, " ", [empt]);
println("long keys: ", [nums, nums]);
println("deep: ", { "outer": [d, d] });
println("map of maps: ", { "a": { "b": 1 } });
println("map of options: ", { "p": some(1), "q": none });
println("map of arrays: ", { "xs": [1, 2], "ys": [3] });
println("map of bytes: ", { "raw": raw });
println("map of long-keyed maps: ", { "outer": nums });

// the nested form and `as str` of the same value agree
let boxed = [d, d];
let longboxed = [nums, nums];
println(boxed[0] as str == d as str);
println(longboxed[1] as str == nums as str);
println([empt] as str == "[{}]");
// and the entries are the map's own
println(d["k"], " ", d["j"], " ", nums[2]);
// two equal maps print the same, and compare equal
println(boxed[0] == d, " ", [d] == [d]);