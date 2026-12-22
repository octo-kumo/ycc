// flags: --ob=full --ob-seed=17
#{
    let text = "";
    for i in 0..120 {
        text += "def arm_page_" + i as str + "(x: long) -> long { let a = x;";
        for j in 0..16 { text += "a = (a * 3 + " + j as str + ") ^ x;"; };
        text += " a & 255 };\n";
    };
    text += "def work() -> long { let sum = 0;";
    for i in 0..120 { text += "sum += arm_page_" + i as str + "(" + i as str + ");"; };
    text += "sum };\n";
    text += "let first = spawn(() => work()); let second = spawn(() => work());";
    text += "println(work() == join(first), \" \", work() == join(second));";
    text
}#
