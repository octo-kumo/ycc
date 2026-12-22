let src = "let x = \"hi\\n\";";
println("src = " + src);
println("len = " + len(src) as str);
let i = 8;
let n = len(src);
println("starting at i=" + i as str + " char=" + src[i:i + 1]);
i = i + 1;
let buf = "";
let open = true;
while (open && i < n) {
    let ch = src[i:i + 1];
    println("i=" + i as str + " ch=" + ch);
    if (ch == "\\") {
        let esc = src[i + 1:i + 2];
        println("  escape: " + esc);
        if (esc == "n") { buf = buf + "\n"; i = i + 2; }
        else { buf = buf + esc; i = i + 2; };
    } else if (ch == "\"") {
        println("  closing quote");
        i = i + 1;
        open = false;
        0;
    } else {
        buf = buf + ch;
        i = i + 1;
    };
};
println("buf = " + buf);
println("done");
