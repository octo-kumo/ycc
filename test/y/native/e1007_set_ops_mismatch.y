// expect-error: set difference: expected {long}, got {str}
// expect-error: set operation '|': expected {long}, got {str}
let a = set{1} - set{"a"};
let b = set{1} | set{"a"};
