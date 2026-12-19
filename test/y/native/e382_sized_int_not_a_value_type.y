// expect-error: i16be is a storage type; use it as a pointer target or in a packed record
// expect-error: u32le is a storage type; use it as a pointer target or in a packed record
let a: [i16be] = [];
let b = 10 as u32le;
