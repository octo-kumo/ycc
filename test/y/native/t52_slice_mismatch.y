// a slice assignment whose lengths disagree stops the program
let xs = [1, 2, 3, 4];
println("before");
xs[0:2] = [9, 9, 9];
println("not reached");
