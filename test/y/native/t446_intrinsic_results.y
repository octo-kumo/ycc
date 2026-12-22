// Intrinsic result types must preserve option payloads and overloaded calls.
let worker = spawn { some(41) };
let answer = join worker;
let gate = mutex();
let words = lock gate { ["left", "right"] };
println(join(words, "|"), " ", unwrap(answer) + 1);
println("27" to long, " ", "2.5" to float, " ", bytes("ok"));
let entries = {"first": some(3), "second": some(5)};
println(keys(entries), " ", values(entries));
println(from_bytes(bytes("roundtrip")), " ", is_some(answer));
