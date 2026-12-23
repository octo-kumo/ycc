// expect-error: 4:15: error: 'self' outside of a function
// expect-error: 5:16: error: unary '-': expected long, got str
// expect-error: 6:16: error: unary '!': [long] is true even when it is empty; test '.length'
let outside = self;
let negative = -"x";
let inverted = ![1];
