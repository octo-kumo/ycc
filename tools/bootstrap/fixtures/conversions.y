// Native and hosted execution must agree at the signed and unsigned limits.
print(300 as byte, (300 to byte) == none, (255 to byte)!);
print("letter:" + (65 as byte), (65 as byte) as str, b"xy\n" as str);
print(255 as i8, -1 as u16, 65535 as i16, -1 as u32);
let high = ("18446744073709551615" to u64)!;
print(high as str, high as long, (high to long) == none);
print(("18446744073709551616" to u64) == none, ("-1" to u64) == none);
print((" -128 " to i8)!, ("128" to i8) == none, ("7\x00" to long) == none);
print(("+.25" to float)!, ("1e3" to float) == none, (0 to float) == none);
print(-3.75 as long, (-3.75 to long) == none, (-3.0 to long)!);
print((9007199254740993 to float) == none, (9007199254740994 to float)!);
print((9223372036854775808.0 to long) == none, (-9223372036854775808.0 to long)!);

type Plain = { x: long };
type Text = { x: str };
type Mixed = Plain | Text;
let word: Text = { x: "text" };
let mixed: Mixed = word;
print((mixed to Plain) == none, (mixed as Text).x);
type Extra = { x: long, y: long };
type Point = Plain | Extra;
type Value = Plain | Extra | str;
let p: Plain = { x: 3 };
let value: Value = p;
let calls = 0;
def read_value() -> Value { calls++; value };
let point = (read_value() to Point)!;
print((point as Plain).x, (point to Extra) == none, calls);
print((value to str) == none);
value = "text";
print((value to Point) == none, (value to str)!);
// An assertion, unlike a checked downcast, stops on a mismatch.
print((value as Plain).x);
