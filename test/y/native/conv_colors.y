type Color = { n: long };
def parse(text: str) -> Color? {
    if (text == "blue") { some({ n: 17 }) } else { none }
};
def dark(c: Color) -> bool? { some(c.n < 128) };
convert str to Color = parse;
convert Color to bool = dark;
export { Color };
