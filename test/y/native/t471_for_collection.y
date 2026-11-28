def values() -> [long] { [1, 2, 3, 4] };
let total = 0;
for item in values() {
    if (item == 2) { continue; };
    if (item == 4) { break; };
    total += item;
};
print(total);
let table = {"b": 2, "a": 1};
for key in table { print(key, "=", table[key]!); };
for key in keys(table) { print(key); };
for c in "ab" { let n: long = c; print(n); };
