let src = "hi\\n";
println("src len = " + len(src) as str);
let i = 0;
let n = len(src);
while (i < n) {
    let ch = src[i:i + 1];
    println("i=" + i as str + " ch=" + ch + " ord=" + ord(ch) as str);
    if (ch == "\\") {
        println("  backslash, next=" + src[i + 1:i + 2]);
        i = i + 2;
    } else {
        i = i + 1;
    };
};
println("done");
