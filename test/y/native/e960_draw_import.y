// expect-error: record has no field 'fill_rect'
import std.img;
let canvas = img.new_image(4, 4);
canvas.fill_rect(0, 0, 4, 4, 0xff0000ff);
