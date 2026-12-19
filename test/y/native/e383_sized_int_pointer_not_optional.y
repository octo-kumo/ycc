// expect-error: u32be is a storage type
// Endianness applies to a stored integer, not to an option box.
let a: *u32be? = none;
