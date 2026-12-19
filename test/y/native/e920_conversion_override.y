// expect-error: cannot override built-in conversion long to byte
// expect-error: cannot override built-in conversion str to long
// expect-error: cannot override built-in conversion bool to str
type Num = long;
def truncate(n: Num) -> byte? { some(n as byte) };
def parse(s: str) -> Num? { s to long };
def show(b: bool) -> str? { some(b as str) };
convert Num to byte = truncate;
convert str to Num = parse;
convert bool to str = show;
