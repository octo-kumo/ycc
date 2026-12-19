import conv_colors;
def from_number(n: long) -> conv_colors.Color? {
    if (n to byte == none) { none } else { some({ n: n }) }
};
convert long to conv_colors.Color = from_number;
const limit = 255;
