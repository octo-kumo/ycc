let bytes: {byte => str} = {};
bytes['a'] = "letter";
println(bytes['a']!);

let flags: {bool => long} = {};
flags[true] = 1;
flags[false] = 0;
println(flags[true]!);
println(flags[false]!);

let fractions: {float => str} = {};
fractions[1.5] = "three halves";
println(fractions[1.5]!);
println(fractions[2.5] == none);
