// expect-error: 8:20: error: expected an enum case, got '3'
// expect-error: 8:22: error: expected an expression, got '}'
// expect-error: 9:12: error: expected a record payload, got 'Pairs'
// expect-error: 10:26: error: expected ',' or '}', got 'Right'
// expect-error: 10:35: error: expected an expression, got '}'
// expect-error: 11:25: error: expected '{' and the cases of the enum, got 'A'
enum Missing { Empty };  // a case needs no fields
enum Number { One, 3 };
enum Map { Pairs { str => long } };
enum Separator { Left {} Right {} };
enum Shared(line: long) A;
