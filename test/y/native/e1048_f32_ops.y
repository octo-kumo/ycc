// expect-error: '&=' needs an integer target, got f32
// expect-error: f32 literal magnitude out of range
let x = 2f;
x &= 1f;
let _ = 2e100001f;
