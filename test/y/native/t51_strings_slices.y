// string indexing and slicing, character literals, slice assignment
let text = "hello world";
println(text[2:5]);
println(text[1]);
println(text[:5], "|", text[6:], "|", text[:]);
println(text[8:100], "|", text[5:2], "|");
println(text[0] == 'h');

let c = 'a';
println(c);
println(c + 1);
let nl = '\n';
println(nl);

// count vowels byte by byte
let vowels = 0;
for (let i = 0; i < len(text); i++) {
    let ch = text[i];
    if (ch == 'e' || ch == 'o') { vowels++; };
}
println(vowels);

let buf: [byte] = [1, 2, 3, 4, 5];
let buf2: [byte] = [6, 7, 8];
buf[0:3] = buf2;
println(buf);
buf[2:4] = buf2[0:2];
println(buf);

let xs = [1, 2, 3, 4, 5];
xs[1:3] = [20, 30];
println(xs);
xs[3:] = [40, 50];
println(xs);
xs[:] = [0, 0, 0, 0, 0];
println(xs);
let names = ["a", "b", "c"];
names[0:2] = ["x", "y"];
println(names);
