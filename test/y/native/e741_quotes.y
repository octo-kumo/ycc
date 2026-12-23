// expect-error: 11:14: error: a quote takes a string, number, bool or enum case, got [long]; join its parts first, as in 'join(parts, "\n")'
// expect-error: 12:14: error: a quote takes a string, number, bool or enum case, got long?
// expect-error: 13:15: error: undefined variable 'b'
// expect-error: 14:16: error: an insert is one expression and ends with '}#', got ';'
// expect-error: 15:12: error: empty insert in a quote
// expect-error: 16:14: error: a quote takes a string, number, bool or enum case, got (long, long)
// expect-error: 17:12: error: a quote inside a quote belongs in an insert: #{ ${ ... }$ }#
// expect-error: 20:11: error: '*' left operand: expected long, got str
// expect-error: 22:12: error: unterminated literal in a quote
let a = 1;
println(${ #{ [a] }# }$);
println(${ #{ some(a) }# }$);
println(${ #{ b }# }$);
println(${ #{ 1; 2 }# }$);
println(${ #{ }# }$);
println(${ #{ a, 2 }# }$);
println(${ ${ a }$ }$);
println(${
   #{ a +
      "s" * 2 }#
}$);
println(${ "abc }$);
