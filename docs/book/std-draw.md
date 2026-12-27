# std.draw — Draw on an image

This module adds methods to `img.Image`. Import both modules: one defines the storage and the other supplies the drawing operations. The examples check selected pixels so you can run them without a display. To see larger examples and put the parts together, [draw a lighthouse](draw-picture.md).

## Paint a rectangle

```y,runnable
import std.img;
import std.draw;
let im = img.create(6, 4)
let ink = img.rgb(30, 90, 180)
im.fill_rect(1, 1, 3, 2, ink)
println(im.pixel(3, 2) == ink)
println(im.pixel(4, 2) == ink)
```

```output
true
false
```

The filled columns are 1, 2 and 3. The next column remains outside. Use `rect` to draw only a border. A line takes two endpoints instead of a size, and accepts a stroke width.

## Join several segments

```y,runnable
import std.img;
import std.draw;
let im = img.create(9, 9)
let points: [draw.Point] = [{ x: 1, y: 1 }, { x: 7, y: 1 }, { x: 7, y: 7 }]
let ink = img.rgb(0, 180, 90)
im.polyline(points, ink)
println(im.pixel(7, 4) == ink)
```

```output
true
```

The corner is shared by consecutive segments. Pass `closed: true` to connect the last point back to the first. For a filled three-sided region use `fill_triangle` instead.

## Outline a triangle

```y,runnable
import std.img;
import std.draw;
let image = img.create(9, 9)
let ink = img.rgb(30, 60, 90)
image.triangle(1, 7, 4, 1, 7, 7, ink)
println(image.pixel(4, 7) == ink)
println(image.pixel(4, 4) == ink)
```

```output
true
false
```

The three coordinate pairs are the corners. The library closes the outline by joining the last corner back to the first. The first test lies on that horizontal base. The second lies inside. Replace `triangle` with `fill_triangle` to color the interior too.

## Paint around a center

```y,runnable
import std.img;
import std.draw;
let im = img.create(11, 11)
let red = img.rgb(200, 0, 0)
im.fill_circle(5, 5, 3, red)
println(im.pixel(5, 5) == red)
```

```output
true
```

A circle takes a center and a radius. `circle` draws an outline; `fill_circle` includes the center. An ellipse has separate horizontal and vertical radii. Use `gradient_h` or `gradient_v` for a rectangular transition between two colors.

## Check whether a point belongs to a shape

```y,runnable
import std.draw;
println(draw.in_ellipse(4, 4, 3, 1, 7, 4))
println(draw.in_ellipse(4, 4, 3, 1, 4, 6))
```

```output
true
false
```

The ellipse extends three pixels horizontally and one vertically from its center at (4, 4). The first point is on its right edge and counts as inside. The second is too far below the center. Use the same center and radii with `fill_ellipse` for a drawing that agrees with this test.

## Interpolate across a row

```y,runnable
import std.img;
import std.draw;
import std.color;
let strip = img.create(3, 1)
let black = color.rgb(0, 0, 0)
let red = color.rgb(200, 0, 0)
strip.gradient_h(0, 0, 3, 1, black, red)
for x in 0..3 {
    println(color.red(strip.pixel(x, 0)))
}
```

```output
0
99
200
```

A horizontal gradient includes both endpoints. Why 99 rather than 100? The position is first scaled to an integer from 0 to 255. Halfway becomes 127. The red channel is then `200 * 127 / 255`, again using integer division. Use `gradient_v` for a change down a column. If the width itself must vary between rows, `fill_trapezoid` instead interpolates the left edge and width, drawing a single color.

## Measure a fill

```y,runnable
import std.img;
import std.draw;
let im = img.create(6, 6)
im.fill(img.rgb(0, 0, 0))
let area: draw.Bounds = { x: 0, y: 0, w: 0, h: 0 }
println(im.flood_fill(1, 1, img.rgb(255, 255, 255), area))
println(area.w, " by ", area.h)
```

```output
36
6 by 6
```

The seed point starts a connected fill. All 36 black pixels are connected. The optional `Bounds` record is an output, not a clipping rectangle. The method writes the affected rectangle into it, here 6 by 6. Use that rectangle to know what needs repainting.

## Place one image over another

```y,runnable
import std.img;
import std.draw;
let page = img.create(8, 8)
let tile = img.create(2, 2)
let blue = img.rgb(0, 0, 255)
tile.fill(blue)
page.blit(tile, 3, 4)
println(page.pixel(3, 4) == blue)
```

```output
true
```

The receiver is the destination. The first coordinate pair places the top left of the tile. Optional source coordinates and dimensions select just a portion. Use `blend_pixel` for a single translucent overlay instead of replacing the destination pixel.

## Blend instead of replacing

```y,runnable
import std.img;
import std.draw;
let image = img.create(1, 1)
let ink = img.rgb(0, 0, 255)
image.fill(ink)
image.blend_pixel(0, 0, img.rgba(255, 0, 0, 0))
println(image.pixel(0, 0) == ink)
```

```output
true
```

Transparent red contributes nothing, so the blue pixel remains. Try `set_pixel` in place of `blend_pixel`. That operation stores the supplied color itself, including its zero alpha. The answer is now false.

**Try it.** Make a 32 by 32 image. Fill the background before adding a circle. Save it with the technique in [std.img](std-img.md), then change one operation to an outline. Check a center pixel and a corner before looking at the saved file.

## Read a complete drawing

[The poster program](../../examples/play/poster.y) paints the background first, then a disc and then three layers of ridges. Pick a column through the disc and follow the vertical lines drawn there. The order of drawing determines what remains visible. The program writes `sunset.png` and `notes.txt`; use a scratch directory if running it.
