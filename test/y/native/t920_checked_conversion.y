type Color = { n: long };
type Ink = Color;
type Other = { n: long };
type Text = str;
type Ticket = { value: long };
let evaluations = 0;
let calls = 0;
def convert() -> str { evaluations++; "red" };
let ink: Color? = convert() to Ink;
println(ink!.n, " ", evaluations, " ", calls);
println("green" to Color == none, " ", calls);
println(("red" to Other)!.n);
println((7 to Ink)!.n, " ", -1 to Color == none);
println((("red" to Color)! to Ticket)!.value);
println(300 to byte == none, " ", 300 as byte, " ", ("42" to byte)!);

convert str to Color = parse_color;
convert Text to Other = parse_other;
convert long to Ink = number;
convert Color to Ticket = ticket;
def parse_color(text: Text) -> Ink? {
    calls++;
    if (text == "red") { some({ n: 255 }) } else { none }
};
def parse_other(text: str) -> Other? { some({ n: len(text) }) };
def number(n: long) -> Color? { if (n < 0) { none } else { some({ n: n }) } };
def ticket(c: Ink) -> Ticket? { some({ value: c.n + 1 }) };
