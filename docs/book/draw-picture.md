# std.draw — Draw a Lighthouse

The earlier [drawing examples](std-draw.md) check individual pixels. Here we will see the pictures. We will try the parts separately before painting a small lighthouse from back to front. The last three steps transform existing images.

Save one program at a time as `picture.y` in a fresh directory. Run `ycc run picture.y` and open `figure.png`. Every listing writes **that same filename**. Save any version you want to keep under another name before continuing. No window library is involved. In the illustrated book, the picture after each program is the file it produced.

## Place a horizon

```y,image alt="A dark blue horizontal line on a cream background."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(255, 244, 215))
im.line(24, 64, 295, 64, img.rgb(23, 66, 91), 3)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

The first pair of numbers is the start. The second pair is the end. Both vertical coordinates are 64, so the line is level. Change only the second 64 to 24. The right side rises because smaller row numbers are higher on the page. The last argument controls stroke width.

## Leave an opening

```y,image alt="A narrow blue rectangular frame with a cream interior."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(255, 244, 215))
im.rect(138, 14, 44, 72, img.rgb(23, 66, 91), 5)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

This time the second pair is a **size**, not an end position. The border is five pixels wide. The interior keeps its old color. Use `fill_rect` without the stroke width when you want a solid door instead.

## Outline a lamp

```y,image alt="A gold ring centered on a dark blue field."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(23, 66, 91))
im.circle(160, 50, 34, img.rgb(255, 202, 84), 5)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

The point `(160, 50)` is the center. The radius is 34, not the diameter. The center itself is still blue. Replace `circle` with `fill_circle` and remove the final width to light the whole disk.

## Stretch a ring

```y,image alt="A wide gold ellipse centered on dark blue."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(23, 66, 91))
im.ellipse(160, 50, 92, 34, img.rgb(255, 202, 84), 5)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

The horizontal and vertical radii are now independent. Only the horizontal one has grown. Set both to 34 and compare the result with the preceding ring.

## Paint an island

```y,image alt="A low dark island interrupts the bottom edge of a blue image."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(51, 138, 160))
im.fill_ellipse(160, 106, 128, 36, img.rgb(23, 66, 91))
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

The center is below the last row. The top of the ellipse is still inside the picture, at row 70. The image boundary clips the rest. Move the center up to row 50 to see the whole shape.

## Make a roof

```y,image alt="A solid red triangular roof centered on cream."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(255, 244, 215))
im.fill_triangle(90, 78, 160, 16, 230, 78, img.rgb(210, 68, 62))
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

Read the three points in order: left end of the base, peak, right end of the base. The two base points share row 78. Which single coordinate would move the peak to the left without moving the base?

## Taper a wall

```y,image alt="A cream tower wall with a narrower top than base on blue."
import std.img;
import std.draw;
let im = img.create(320, 100)
im.fill(img.rgb(51, 138, 160))
im.fill_trapezoid(138, 44, 112, 96, 10, 89, img.rgb(255, 244, 215))
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

This operation takes two horizontal spans. At the top, the left edge is at 138 and the width is 44. At the bottom they are 112 and 96. The two **row numbers** come next. Both rows are included. The middle stays aligned because we moved the left edge out by half the increase in width.

## Put color in the sky

```y,image alt="A vertical gradient from pale blue at the top to peach at the bottom."
import std.img;
import std.draw;
let im = img.create(320, 100)
let sky = img.rgb(93, 171, 197)
let dusk = img.rgb(255, 208, 153)
im.gradient_v(0, 0, im.w, im.h, sky, dusk)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

Each row has a single color. The first gets `sky` and the last gets `dusk`. Reverse the final arguments to reverse the direction, without changing a single coordinate.

## Paint from back to front

Now assemble the parts. Before running, find the line that will cover the bottom of the tower. Find the two calls that place light inside the lantern.

```y,image alt="A red and cream lighthouse on a dark island, with a gold sun, a blue sea and a peach horizon."
import std.img;
import std.draw;
let im = img.create(320, 192)
let dark = img.rgb(23, 66, 91)
let cream = img.rgb(255, 244, 215)
let red = img.rgb(210, 68, 62)
let gold = img.rgb(255, 202, 84)
im.gradient_v(0, 0, 320, 136, img.rgb(93, 171, 197), img.rgb(255, 208, 153))
im.fill_circle(239, 76, 30, gold)
im.fill_rect(0, 136, 320, 56, img.rgb(51, 138, 160))
im.line(0, 136, 319, 136, cream, 2)
im.fill_trapezoid(143, 34, 126, 68, 67, 169, cream)
im.fill_trapezoid(138, 44, 134, 52, 97, 121, red)
im.fill_rect(151, 136, 18, 30, dark)
im.fill_rect(141, 38, 38, 30, dark)
im.fill_circle(160, 53, 10, gold)
im.fill_triangle(130, 38, 160, 15, 190, 38, red)
im.fill_ellipse(160, 201, 140, 43, dark)
if let { error: e } = im.save("figure.png") { eprintln(e.message) }
```

The lantern starts as a dark rectangle. A smaller circle overwrites its middle. The island is painted **last** and hides the bottom edge of the tower. Try moving the call that paints the sea to the end. The numbers have not changed, but the foreground has.

## Reflect a roof

```y,image alt="A red roof above its upside-down reflection on a cream background."
import std.img;
import std.draw;
let roof = img.create(240, 56)
roof.fill(img.rgb(255, 244, 215))
roof.fill_triangle(55, 50, 120, 8, 185, 50, img.rgb(210, 68, 62))
let pair = img.create(240, 112)
pair.blit(roof, 0, 0)
pair.blit(roof.flip_v(), 0, 56)
if let { error: e } = pair.save("figure.png") { eprintln(e.message) }
```

`flip_v` produces a copy with the rows reversed. It does not reverse the columns. Two calls to `blit` let us compare the original and the copy in one file.

## Enlarge a small tile

```y,image alt="A small red and cream checkerboard enlarged into four crisp squares."
import std.img;
let tile = img.create(2, 2)
tile.fill(img.rgb(255, 244, 215))
let red = img.rgb(210, 68, 62)
tile.set_pixel(0, 0, red)
tile.set_pixel(1, 1, red)
let enlarged = tile.resize(128, 128, smooth: false)
if let { error: e } = enlarged.save("figure.png") { eprintln(e.message) }
```

There are only four source pixels. With smoothing off each becomes a solid block. Now omit the named argument. Look at the center of the larger image. Smoothing interpolates between neighboring samples. Choose the version that suits the data: a blended color may make sense for a photograph but not for a tile number.

## Compare brightness without hue

```y,image alt="Red, green and blue stripes above their three gray equivalents. The middle gray is lightest."
import std.img;
import std.draw;
let stripes = img.create(300, 48)
stripes.fill_rect(0, 0, 100, 48, img.rgb(255, 0, 0))
stripes.fill_rect(100, 0, 100, 48, img.rgb(0, 255, 0))
stripes.fill_rect(200, 0, 100, 48, img.rgb(0, 0, 255))
let pair = img.create(300, 96)
pair.blit(stripes, 0, 0)
pair.blit(stripes.to_gray(), 0, 48)
if let { error: e } = pair.save("figure.png") { eprintln(e.message) }
```

The three bands each have one channel set to 255, yet their gray equivalents differ. `to_gray` gives green the largest weight, then red, then blue. It returns a new image. Use this check when deciding whether viewers will still be able to distinguish the parts of a chart without color.

**Try it.** Add a second stripe to the lighthouse. Decide first what width the wall has at each end of your stripe. Then open a grayscale copy of the finished picture and check that you can still pick out the stripe.
