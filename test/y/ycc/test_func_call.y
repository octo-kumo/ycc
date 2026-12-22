def main(argv: [str]) -> long {
    println("in main");
    0
};

let result = main(["ycc", "--emit-c", "/tmp/test.c", "/tmp/test.y"]);
println("result = " + result as str);
