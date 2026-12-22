def values() -> [long] { [1, 2, 3, 4] };
let total = 0;
for item in values() {
    if (item == 2) { continue; };
    if (item == 4) { break; };
    total += item;
};
println(total);
let table = {"b": 2, "a": 1};
for key in table { println(key, "=", table[key]!); };
for key in keys(table) { println(key); };
for c in "ab" { let n: long = c; println(n); };
