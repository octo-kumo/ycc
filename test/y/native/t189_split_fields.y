// split: the rule the manual states, and the reason it is that rule (m9).
//
// A trailing empty piece is dropped -- exactly one -- and an empty string
// gives an empty array. That is Python's splitlines rule rather than its
// split, and it is what makes split(s, "\n") and s.lines() the same answer
// for every input; the shapes below check that they do agree.
println("a,b".split(","));
println("a,".split(","));      // the trailing empty is dropped
println(",a".split(","));      // a leading one is not
println("a,,b".split(","));    // an interior one is not
println("a,,".split(","));     // exactly one is dropped, not all of them
println(",,a".split(","));
println("".split(","));        // no pieces at all
println("abc".split(","));     // no separator, one piece
println("a".split(",,"));
println(",".split(",,"));     // the piece is the separator itself
println("".split(""));         // an empty separator gives nothing

// The same separator as a newline, against lines(): they agree, every shape.
println("a\nb".split("\n"), " ", "a\nb".lines());
println("a\n\nb".split("\n"), " ", "a\n\nb".lines());
println("a\n".split("\n"), " ", "a\n".lines());
println("\na".split("\n"), " ", "\na".lines());
println("\n".split("\n"), " ", "\n".lines());
println("".split("\n"), " ", "".lines());
// lines() also drops the CR of a CRLF pair, so the two agree on the pieces
// except for that: lengths make it visible where printing cannot.
let crlf_split = "a\r\nb\r\n".split("\n");
let crlf_lines = "a\r\nb\r\n".lines();
println([len(crlf_split), crlf_split[0].length, len(crlf_lines), crlf_lines[0].length]);

// The consequence worth knowing: joining the pieces back reproduces the
// string exactly unless it ends in the separator.
println(join("a,b,c".split(","), ","));
println(join("a,b,".split(","), ","));      // the trailing separator is lost
println(join("a,b,".split(",") + [","], ","));   // so put it back by hand