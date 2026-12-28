# std.ui — Present Data and Charts

Start with [the frame loop](std-ui.md). Each program below describes a small, complete window. Start with a value and choose what a person needs to do with it: **change** it, **compare** it or simply **recognize** it. Read the text label as well as the picture. A picture alone may not give an exact number.

## Adjust a count

```y,ui alt="A Copies label followed by minus, the number 3 and plus."
import std.ui;
ui.window("Print", 320, 84)
let copies = 3
while ui.frame() {
    ui.row(() => {
        ui.text("Copies")
        ui.spacer()
        copies = ui.number(copies, 1, 9)
    })
}
```

Click plus until the count reaches nine. The control disables the operation that would move outside the range. For a change of two at a time, pass `step: 2`. The control returns the new value; the binding **outside** the loop keeps it for the next frame.

## Set a preference

```y,ui alt="An enabled switch labelled Show totals."
import std.ui;
ui.window("Preferences", 320, 76)
let totals = true
while ui.frame() {
    totals = ui.toggle("Show totals", totals)
}
```

A switch represents a lasting state. An ordinary button represents an action. Try dropping the assignment. The original `true` goes back to the switch on every frame, no matter how often you click.

## Give an icon an action

```y,ui alt="A star button with the text Not saved beside it."
import std.ui;
ui.window("Favorite", 320, 84)
let saved = false
while ui.frame() {
    ui.row(() => {
        let star = ui.icon_button("star").tip("Toggle favorite")
        if star.clicked() { saved = !saved }
        ui.text(if saved { "Saved" } else { "Not saved" })
    })
}
```

Hold the pointer over the button to see the tip. Then click and read the adjacent label. `ui.icon("star")` would draw a symbol. `icon_button` supplies a button around it. The label makes the state visible without relying on a color change.

## Show a keyboard hint

```y,ui alt="A search icon and Find with separate Ctrl and K key labels."
import std.ui;
ui.window("Find", 340, 76)
while ui.frame() {
    ui.row(() => {
        ui.icon("search")
        ui.text("Find")
        ui.spacer()
        ui.kbd("Ctrl")
        ui.kbd("K")
    }).gap(6)
}
```

`kbd` only draws a key label. It does not register a shortcut. Use `ui.key("ctrl+k")` for the event and test the action as in [Input, Events and Feedback](ui-events.md). Keep the labels in sync with the keys you actually handle.

## Identify a person

```y,ui alt="A circle with the initials ML next to Mira Lee and the smaller label Reviewer."
import std.ui;
ui.window("Review", 340, 104)
while ui.frame() {
    ui.row(() => {
        ui.avatar("Mira Lee", 40)
        ui.column(() => {
            ui.text("Mira Lee").medium()
            ui.text("Reviewer").small().muted()
        }).gap(2)
    }).gap(12)
}
```

The avatar does not require a photo. The name supplies initials and a color. Two people can share initials, so keep the name beside the circle. Try changing only the name passed to `avatar`, then make both places read one shared string.

## Put a number beside progress

```y,ui alt="3 of 8 above a partly filled progress bar."
import std.ui;
ui.window("Import", 360, 99)
let done = 3
let total = 8
while ui.frame() {
    ui.text(f"{done} of {total}")
    ui.progress(done as float / total as float)
}
```

The bar expects a fraction in the interval 0 to 1. Both operands start as integers. Without the conversion the first three of eight steps could look like no progress. If the total is unknown, use a status label or `ui.spinner()` instead of inventing a denominator.

## Compare categories

```y,ui alt="A chart of six, two and four pages. Mon is tallest, Wed next, Tue shortest."
import std.ui;
ui.window("Pages", 360, 200)
let pages = [6.0, 2.0, 4.0]
while ui.frame() {
    ui.heading("Pages read")
    ui.bars(pages, ["Mon", "Tue", "Wed"], high: 110)
}
```

The arrays are paired by position. Change the order of the names only and you will get a perfectly drawn chart with the wrong labels. Use nonnegative quantities here. The highest value sets the scale, so a bar height is not an absolute number of pixels.

## Follow a series

```y,ui alt="A smooth line through six readings, rising overall with a dip after the fourth."
import std.ui;
ui.window("Readings", 360, 190)
let samples = [2.0, 4.0, 3.0, 7.0, 4.0, 8.0]
while ui.frame() {
    ui.heading("Temperature")
    ui.plot(samples, high: 100, fill: false)
}
```

A plot places successive samples at equal horizontal intervals. It needs at least two points. The vertical scale follows the minimum and maximum. Add 100 to every reading: the curve keeps its shape. Use a separate label for the actual value when the level matters. The smooth part between two samples is **drawn**, not measured.

## Draw a fraction of a turn

```y,ui alt="A blue arc covers three quarters of a pale circular track."
import std.ui;
ui.window("Progress", 240, 152)
while ui.frame() {
    ui.canvas(112, c => {
        let x = c.width() / 2.0
        c.ring(x, 56.0, 42.0, ui.theme.edge, width: 10.0)
        c.ring(x, 56.0, 42.0, ui.theme.accent, width: 10.0, turn: 0.75)
    })
}
```

The first ring supplies a complete track. The second paints only three quarters of it. Here a turn is a fraction of a circle **clockwise from the top**, not an angle in radians. Try `from: 0.25` on the second call. Which part of the track stays visible?

## Shade down to a baseline

```y,ui alt="A rising teal segment with a shaded area below it and a thin horizontal baseline."
import std.ui;
ui.window("Interval", 360, 152)
while ui.frame() {
    ui.canvas(112, c => {
        let right = c.width() - 10.0
        let ink = ui.rgb(14, 128, 123)
        c.area(10.0, 82.0, right, 12.0, 98.0, ink, ui.opacity(ink, 5))
        c.line(10.0, 82.0, right, 12.0, ink, 2.0)
        c.line(10.0, 98.0, right, 98.0, ui.theme.muted)
    })
}
```

The slanted edge has two endpoints. The fifth coordinate of `area` is a **row**, the floor of the fill. Both endpoints lie above it. Keep the edge fixed and move the floor to 108. The shaded area changes even though the rate of increase does not.

## Show an image from a file

Run in a fresh directory. This example writes `strip.png` before opening the window. It makes a file so that you can try the example without downloading an asset.

```y,ui alt="A long red, cream and blue strip above the label strip.png."
import std.img;
import std.ui;
let strip = img.create(3, 1)
strip.set_pixel(0, 0, img.rgb(200, 50, 50))
strip.set_pixel(1, 0, img.rgb(255, 238, 200))
strip.set_pixel(2, 0, img.rgb(30, 90, 160))
if let { error: e } = strip.save("strip.png") {
    eprintln(e.message)
    exit(1)
}
ui.window("Image", 300, 152)
while ui.frame() {
    ui.image("strip.png", 180)
    ui.text("strip.png").muted()
}
```

We supplied the displayed width only. The three-to-one image should occupy a rectangle 180 units wide and 60 high. A path is resolved relative to the running program's working directory. For an image that is already in memory use `bitmap` instead of saving a file on every frame.

## Give two views the same source

```y,ui alt="An activity summary with a 12 pages total and three daily bars."
import std.ui;
ui.window("Notebook", 380, 214)
let pages = [6.0, 2.0, 4.0]
let total = pages.reduce((a, b) => a + b, 0.0)
while ui.frame() {
    ui.row(() => {
        ui.heading("This week")
        ui.spacer()
        ui.badge(f"{total:.0f} pages")
    })
    ui.bars(pages, ["Mon", "Tue", "Wed"], high: 128)
}
```

The badge and the chart use the same array. Change Tuesday from two pages to five before starting the program. The total and its bar must both change. Here the input never changes during the loop, so calculating the total once is appropriate. If an editor changes the array, recompute the total when it changes. See [the gallery](../../examples/ui/gallery.y) for more ways to present the same controls.
