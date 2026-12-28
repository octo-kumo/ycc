# Workshop: Draw a Color Key

A report needs a small PNG with five equal swatches. They go from blue on the left to orange on the right. No window is required. We will test the edges of the rectangles before trusting the finished picture.

## Locate the columns

Start with a width of only three pixels per swatch. Print the first and last x coordinate for each slot.

```y,runnable
let width = 3
for slot in 0..5 {
    let start = slot * width
    println(start, " through ", start + width - 1)
}
```

```output
0 through 2
3 through 5
6 through 8
9 through 11
12 through 14
```

There should be no gap and no overlap. The image is 15 pixels wide; position 15 itself is not part of it. Once this works we can increase the width without changing the formula.

## Sample five colors

```y,runnable
import std.color;
let cold = color.rgb(20, 80, 200)
let warm = color.rgb(240, 120, 20)
for slot in 0..5 {
    let percent = slot * 100 / 4
    let ink = color.lerp(cold, warm, percent)
    println(percent, "%: red = ", color.red(ink))
}
```

```output
0%: red = 20
25%: red = 75
50%: red = 130
75%: red = 185
100%: red = 240
```

Why divide by four? There are five samples but only four intervals between them. Dividing by five would stop at 80 percent. We check just the red component because it is easy to calculate by hand.

## Check a paint boundary

```y,runnable
import std.img;
import std.draw;
let image = img.create(6, 1)
let blue = img.rgb(20, 80, 200)
let orange = img.rgb(240, 120, 20)
image.fill_rect(0, 0, 3, 1, blue)
image.fill_rect(3, 0, 3, 1, orange)
println(image.pixel(2, 0) == blue)
println(image.pixel(3, 0) == orange)
```

```output
true
true
```

The rectangle takes a starting position and a size, not two corners. Testing neighboring pixels checks the boundary shared by both swatches. Make the second rectangle start one pixel too early. Which test fails?

## Build a larger key

This time we will make the image 200 pixels wide, with 40 pixels for each sample. The function returns pixels rather than saving a file. That makes the same drawing usable in a test or a window.

```y,runnable
import std.img;
import std.draw;
import std.color;
def legend() -> img.Image {
    let image = img.create(200, 32)
    let cold = color.rgb(20, 80, 200)
    let warm = color.rgb(240, 120, 20)
    for slot in 0..5 {
        let ink = color.lerp(cold, warm, slot * 25)
        image.fill_rect(slot * 40, 0, 40, 32, ink)
    }
    image
}
let key = legend()
println(color.red(key.pixel(0, 0)))
println(color.red(key.pixel(199, 31)))
```

```output
20
240
```

Both extremes match the earlier samples. The second test also checks that the last row was painted. A key that looks fine on the first row could still have a gap along the bottom.

## Save and reopen the file

Run this last example in an empty directory. It writes `legend.png`. The drawing is the same. Only the part after the function changes.

```y,native
import std.img;
import std.draw;
import std.color;
def legend() -> img.Image {
    let image = img.create(200, 32)
    let cold = color.rgb(20, 80, 200)
    let warm = color.rgb(240, 120, 20)
    for slot in 0..5 {
        let ink = color.lerp(cold, warm, slot * 25)
        image.fill_rect(slot * 40, 0, 40, 32, ink)
    }
    image
}
let key = legend()
if let { error: e } = key.save("legend.png") {
    eprintln(e.message)
} else {
    match img.load("legend.png") {
        { value: restored } => println(restored.px == key.px),
        { error: e } => eprintln(e.message)
    }
}
```

```output
true
```

The program checks decoded pixels, not the size of the compressed file. Open the file at high zoom. The colors should change in four abrupt steps, not continuously. For a continuous scale, compare the gradient operation in [std.draw](std-draw.md).

**Try it.** Turn the key upright. Make the image 32 pixels wide and 200 high. Use the changing offset for y instead of x and exchange the rectangle dimensions. The opposite corner is now at `(31, 199)`.
