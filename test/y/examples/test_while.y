// Test while loop
let i = 0;
let sum = 0;
while (i < 10) {
    sum = sum + i;
    i = i + 1;
};
println("while sum 0..9 = " + sum);

// Test while with early termination via condition
let count = 0;
while (count < 5) {
    count = count + 1;
};
println("while count = " + count);
