// lexicographic string comparison
println("a" < "b");
println("b" < "a");
println("a" < "a");
println("a" <= "a");
println("a" >= "a");
println("abc" < "abd");
println("abc" < "ab");
println("ab" < "abc");
println("" < "a");
println("" < "");
println("Z" < "a");
println("apple" > "Apple");
println("apple" >= "apple");

// through variables, and on values built at run time
let x = "kiwi";
let y = "lemon";
println(x < y);
println(y < x);
println(x + "!" > x);
println("zebra"[:1] > "a");

// a comparison-driven sort (insertion sort over strings)
let names = ["pear", "apple", "fig", "date"];
let i = 1;
while (i < len(names)) {
    let j = i;
    while (j > 0) {
        let a = names[j - 1];
        let b = names[j];
        if (a > b) {
            names[j - 1] = b;
            names[j] = a;
            j = j - 1;
        } else {
            j = 0;
        };
    };
    i = i + 1;
};
println(join(names, ","));
