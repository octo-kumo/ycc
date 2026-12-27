# std.ui — Size and Arrange Elements

Start with the [window and frame loop](std-ui.md). Here the data stays fixed so you can see what happens when you resize the window. Run each listing separately. If a layout surprises you, put a border on one element at a time.

## Reserve a width

```y,ui alt="A narrow File column followed by a wider box containing notes.txt."
import std.ui;
ui.window("File", 420, 80)
while ui.frame() {
    ui.row(() => {
        ui.text("File").w(80).border()
        ui.text("notes.txt").wide().border()
    })
}
```

The label asks for 80 logical pixels. The second element takes the remaining width. Make the window wider: the second box should change, not the first. A fixed height is written `h`; `tall` requests spare height.

## Share the remaining space

```y,ui alt="Two bordered boxes. Two takes twice the width of One."
import std.ui;
ui.window("Weights", 420, 80)
while ui.frame() {
    ui.row(() => {
        ui.text("One").wide(1).border()
        ui.text("Two").wide(2).border()
    }).gap(12)
}
```

The weights divide available width in a ratio of one to two **after** the gap. They are not pixel sizes. Use `grow` for the main direction of the container. In a row this is width; in a column it is height.

## Set a range instead of one size

```y,ui alt="The Preview box occupies half the available width."
import std.ui;
ui.window("Preview", 420, 80)
while ui.frame() {
    ui.text("Preview").part_w(50).min_w(100).max_w(280).border()
}
```

Try a narrow window and then a wide one. The target is half of the container width, constrained by the minimum and maximum. The corresponding vertical operations are `part_h`, `min_h` and `max_h`. A minimum is not a guarantee that the parent has enough room. Test the smallest supported window.

## Align a group of actions

```y,ui alt="Cancel and Save are grouped at the right edge of a row."
import std.ui;
ui.window("Actions", 400, 90)
while ui.frame() {
    ui.row(() => {
        ui.button("Cancel").ghost()
        ui.button("Save").primary()
    }).pack(ui.END).gap(8)
}
```

`pack` tells the row where to place its children **along** the row. Change `END` to `START`. To position children **across** the row use `items`; `align` changes one child's cross-axis preference. `center` centers content both ways. The visual style of a button does not attach an action.

## Wrap when space runs out

```y,ui alt="Three tags fit on the first row; sea and ridge wrap to the second."
import std.ui;
ui.window("Tags", 230, 112)
while ui.frame() {
    ui.row(() => {
        for word in ["forest", "trail", "clouds", "sea", "ridge"] {
            ui.badge(word)
        }
    }).gap(8).wrap()
}
```

The badges have different natural widths. At this width the first three tags fit on one row. The wrapping row moves `sea` and `ridge` to a second line. Widen it until all five fit. That is different from requesting equal-width columns.

## Choose a column count

```y,ui alt="Alpha and Beta above Gamma and Delta, all in equal-width cells."
import std.ui;
ui.window("Columns", 400, 142)
while ui.frame() {
    ui.grid(2, () => {
        for name in ["Alpha", "Beta", "Gamma", "Delta"] {
            ui.text(name).pad(12).border()
        }
    }).gap(8)
}
```

Here there should always be two columns. Replace `ui.grid(2,` with `ui.tiles(160,`. Now 160 is a minimum tile width and the number of columns can change with the available room. The same four children serve both layouts.

## Let the reader move a divider

```y,ui alt="A divider between Folders on the left and Document on the right."
import std.ui;
ui.window("Panes", 480, 150)
let width = 200
while ui.frame() {
    ui.row(() => {
        ui.sidebar(() => { ui.heading("Folders") }, width)
        width = ui.split(width, 120, 320)
        ui.text("Document").wide()
    }).tall()
}
```

`split` returns a width. Store it just as you would the result of a slider. The divider changes the width of the preceding pane between 120 and 320. Use `after: true` to size a pane on its other side. Keeping `width` in the loop body would reset the divider on each frame.

## Separate related content

```y,ui alt="The Release card groups a heading, a caption and a Version 1.0 row."
import std.ui;
ui.window("Release", 360, 180)
while ui.frame() {
    ui.card(() => {
        ui.heading("Release")
        ui.caption("Local build")
        ui.separator()
        ui.row(() => {
            ui.label("Version")
            ui.space(12)
            ui.code("1.0")
        })
    })
}
```

A card supplies a container for related items. A separator draws a boundary; `space` inserts a fixed gap; `spacer` stretches to use the room left over. For an overlay instead of vertical placement use `stack`. To place a child explicitly relative to its parent use `at(x, y)`.

## Keep text within its box

```y,ui alt="The path ends in an ellipsis where the available space runs out."
import std.ui;
ui.window("Path", 260, 76)
while ui.frame() {
    let name = "projects/2026/exhibitions/measurements.txt"
    ui.text(name).w(190).truncate().tip(name)
}
```

Change the width. `truncate` marks text that does not fit. The tooltip supplies the complete name without changing the value stored by the application. Use `nowrap` to request one line and `clip` to constrain drawing to an element's bounds.

## Choose a visual hierarchy

```y,ui alt="Run results heading, Current label, crossed-out Previous and monospaced duration."
import std.ui;
ui.window("Results", 320, 165)
while ui.frame() {
    ui.heading("Run results")
    ui.text("Current").medium()
    ui.text("Previous").strike().faint()
    ui.text("Duration: 25 ms").mono()
}
```

Each change applies to the one element just returned. Use `italic` or `underline` when they carry a meaning, and `leading` for line spacing. `kbd` represents a key name, `icon` and `avatar` show a small symbol or identity, and `icon_button` adds an action. Give an unfamiliar symbol a descriptive `tip`. Adjust a button with `small()` or `large()` to change its padding, minimum height and type size together.

## Choose colors once

```y,ui alt="A green Apply button and pale text on a dark background."
import std.ui;
ui.window("Theme", 300, 110)
ui.dark(true)
ui.accent(ui.rgb(40, 144, 104))
while ui.frame() {
    ui.button("Apply").primary()
    ui.text("A preview").color(ui.theme.text)
}
```

The theme defines colors shared by the controls. Select the theme before drawing them. A local `color` or `bg` sets the foreground or background on one element. A `gradient` supplies two colors instead of one. To choose a single intermediate color, `ui.lerp(a, b, 25)` gives the color a quarter of the way from `a` to `b`. For channel operations see [std.color](std-color.md).

## Give an element a shape

```y,ui alt="A pale note card with three round corners and a square lower-left corner."
import std.ui;
ui.window("Note", 240, 90)
while ui.frame() {
    ui.text("Note")
        .pad_each(12, 6, 12, 6)
        .bg(ui.theme.surface)
        .round_each(12, 12, 12, 0)
        .shadow()
}
```

Padding uses left, top, right and bottom. Corner radii go clockwise from the top left. Here only the bottom left is square. Remove the shadow to inspect the outline. Apply `opacity` when an entire element should fade; use `disabled` when it should stop accepting interaction. They solve different problems.
