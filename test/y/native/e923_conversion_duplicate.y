// expect-error: duplicate checked conversion str to bool ('one' and 'two')
type Text = str;
def one(s: str) -> bool? { some(s == "1") };
def two(s: Text) -> bool? { some(s == "2") };
convert str to bool = one;
convert Text to bool = two;
