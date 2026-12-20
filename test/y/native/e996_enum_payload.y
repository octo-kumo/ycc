// expect-error: expected an enum case with a record payload, got 'Empty'
// expect-error: expected a record payload, got 'Pairs'
// expect-error: expected ',' or '}', got 'Right'
enum Missing { Empty };
enum Map { Pairs { str => long } };
enum Separator { Left {} Right {} };
