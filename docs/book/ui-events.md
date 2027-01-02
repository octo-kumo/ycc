# std.ui — Input, Events and Feedback

A text field returns a value on every frame. A click, on the other hand, should cause an action once. Learn to tell an ongoing condition from an event before attaching file or network operations. These examples build on the [first window](std-ui.md).

## Track one selection index

```y,ui alt="Inbox is selected instead of Archive. The heading below also reads Inbox."
import std.ui;
ui.window("Mailbox", 300, 110)
let at = 0
let names = ["Inbox", "Archive"]
while ui.frame() {
    at = ui.tabs(at, names)
    ui.heading(names[at])
}
```

The index starts at zero. The same variable selects a tab and the heading below it. Keep this index valid if the list of choices changes. Replace `tabs` with `select` to use a compact list of the same choices.

## Give every control a name

Tab and Shift+Tab move between controls. Arrow keys move within tabs; Home and End select the first and last tab. Tab moves out of a suggestion list without choosing a value. Enter and Space activate a focused button. On a `ui.split` divider, Left and Right resize the panel; Home and End take it to its minimum and maximum widths. A dialog keeps keyboard focus inside it and restores focus to its opener when dismissed. A disabled control is skipped.

Visible labels and input hints supply names. Use `ui.icon_button("plus").accessible("Add task")` for an icon alone, `ui.last().accessible("Volume")` just after a slider, and `.accessible("…")` on a picture for alternative text. A tooltip also names an otherwise unlabeled icon button. The browser and AppKit expose a semantic view to assistive technology. Password field contents are excluded. This is not a native screen reader bridge on Linux or Windows.

`ui.high_contrast()` strengthens outlines and text. `ui.reduce_motion()` stops built-in animation, including blinking and smooth scrolling. For a custom animation, check `ui.reduced_motion()` before reading `ui.time()` or `ui.dt()`: both request another frame. The browser, Windows and macOS can supply system preferences at startup. On Linux set `UI_HIGH_CONTRAST=1` or `UI_REDUCE_MOTION=1`.

For a decorative label over an interactive view, use `ui.text("Paused").at(12, 12).pass_through()`. The label still draws, but pointer input reaches what is behind it. On a container this includes its children. Use it for decoration, not for disabling a control: keyboard focus and separate popups are unaffected.

## Filter and disclose

```y,ui alt="A city search with a Favorites filter and a collapsed Details section."
import std.ui;
ui.window("Places", 360, 260)
let city = ""
let favorites = false
let details = false
while ui.frame() {
    city = ui.autocomplete(city, ["Lagos", "Lima", "London"], "City")
    favorites = ui.chip("Favorites", favorites)
    details = ui.disclosure("Details", details, () => {
        ui.text(city == "" ? "No city selected" : city)
    })
}
```

An autocomplete field accepts free text. Use Up and Down to highlight a suggestion, Enter to accept it and Escape to keep your typing. For a plain filter use `query = ui.search(query, "Filter")`; the clear button or Escape clears it. Left closes a disclosure and Right opens it. `ui.accordion(index, labels, body)` opens one section at a time and passes its index to `body`; `-1` closes all. `ui.breadcrumbs(parts)` returns the clicked ancestor index or `-1`.

Use `ui.alert(message, ui.WARNING)` for a persistent notice. Other tones are `INFO`, `SUCCESS` and `ERROR`. While waiting for content, `ui.skeleton()` reserves a line of space. Once loading finishes, `ui.empty_state("No results", "Try a shorter search.")` explains an empty collection.

## Share a choice between radio buttons

```y,ui alt="Daily is selected, Weekly is unselected and the text reads Every day."
import std.ui;
ui.window("Schedule", 300, 130)
let at = 0
while ui.frame() {
    at = ui.radio("Daily", at, 0)
    at = ui.radio("Weekly", at, 1)
    ui.caption(at == 0 ? "Every day" : "Once a week")
}
```

The final argument identifies a choice. Both controls read and update the same index. Two independent Booleans could admit the contradictory state where both alternatives are selected.

## Keep a multi-line draft

```y,ui alt="An empty multi-line note field with a count of 0 bytes."
import std.ui;
ui.window("Draft", 370, 204)
let draft = ""
while ui.frame() {
    draft = ui.textarea(draft, "Write a note", rows: 5)
    ui.caption(f"{draft.length} bytes")
}
```

A newline becomes part of the document. Contrast this with a single-line `input` for which a submit action may finish an edit. A byte count is not a display width or a character count; see [std.utf8](std-utf8.md).

## Enable an action only when ready

```y,ui alt="The name field is empty. The Greet button is disabled."
import std.ui;
ui.window("Greeting", 360, 128)
let name = ""
while ui.frame() {
    name = ui.input(name, "Name")
    let ready = name.trim() != ""
    if ui.button("Greet").disabled(!ready).clicked() {
        ui.toast("Hello, " + name.trim())
    }
}
```

Try an empty string, then just spaces, then a name. The toast appears in response to a click. Moving `toast` outside the condition would request it repeatedly. Use `good: false` to distinguish a failed operation. For work that has not finished yet, `spinner` indicates activity without claiming a percentage.

## Copy text on a click

Run this locally. Clicking the link replaces the current clipboard text. Merely displaying the window should not change the clipboard.

```y,ui alt="Room 12 above a Copy room name link."
import std.ui;
ui.window("Room", 260, 100)
while ui.frame() {
    ui.text("Room 12")
    if ui.link("Copy room name").clicked() {
        ui.copy("Room 12")
    }
}
```

The link supplies a visual cue and a click target. It does not launch a browser. An action such as `ui.open_url(url)` belongs inside the same sort of click test. For the page-host operation with a Boolean result, see [std.web](std-web.md).

## Tell a held button from a click

```y,ui alt="The Hold me button and the status Away, before pointer input."
import std.ui;
ui.window("State", 270, 115)
while ui.frame() {
    let pad = ui.button("Hold me")
    if pad.pressed() {
        ui.text("Down")
    } else if pad.hovered() {
        ui.text("Over")
    } else {
        ui.text("Away")
    }
}
```

Move the pointer onto the button before pressing it. Hold, then release. A click is an event. The states here can hold for many frames. `double_clicked` and `right_clicked` test other events. `cursor(ui.HAND)` selects a pointer shape, not a click handler.

## Respond to submission

```y,ui alt="An empty field prompts the reader to type and press Enter."
import std.ui;
ui.window("Send", 360, 110)
let draft = ""
let saved = ""
while ui.frame() {
    draft = ui.input(draft, "Type and press Enter")
    if ui.last().submitted() {
        saved = draft
        ui.focus_nothing()
    }
    ui.text(saved)
}
```

Inspect `last` immediately after the input. Describing another element first would test the wrong one. `focused` is a current condition; `focus` requests focus and `autofocus` requests it on first appearance. `focus_nothing` clears focus when the edit is complete.

## Offer a menu

```y,ui alt="The Direction menu is closed and the current value is Up."
import std.ui;
ui.window("Direction", 320, 168)
let direction = "Up"
while ui.frame() {
    ui.button("Direction").menu(() => {
        if ui.item("Up").clicked() { direction = "Up" }
        if ui.item("Down").clicked() { direction = "Down" }
    })
    ui.text(direction)
}
```

`menu` manages showing and dismissing the list. Its callback is not the place to store the current choice. Use `context_menu` for a menu opened by a right click. For custom contents that need an explicit open flag, use `popup` and keep its returned Boolean.

## Drag a value, not a widget

```y,ui alt="A Parcel is above an empty box labeled Drop here."
import std.ui;
ui.window("Drop", 360, 172)
let received = false
while ui.frame() {
    ui.text("Parcel").pad(12).border().drag(7)
    let zone = ui.text("Drop here").pad(24).border()
    if zone.dropped() == 7 { received = true }
    if received { ui.badge("Delivered") }
}
```

The target receives the number 7, not a reference to the source element. Use a stable identifier for each item in a real list. The result `-1` means no drop. `ui.dragging()` inspects a drag in progress. For a resize gesture rather than a transfer, inspect `dragged_x` and `dragged_y` while the handle is pressed.

## Draw feedback near the pointer

```y,ui alt="The pointer prompt appears above an empty canvas. No ring is drawn yet."
import std.ui;
ui.window("Pointer", 340, 196)
while ui.frame() {
    ui.caption("Move the pointer below this line")
    ui.canvas(120, c => {
        let ink = ui.rgb(60, 120, 220)
        if c.hovered() {
            c.ring(c.pointer_x(), c.pointer_y(), 10.0, ink)
        }
    })
}
```

Unlike a window position, both coordinates are already relative to the canvas. The ring follows the pointer only while it is over this area. `line` joins endpoints, `rect` uses a width and height, `gradient` fills a rectangle with changing color and `area` fills to a baseline. Compare those calls with [pixel drawing](std-draw.md) on an image you keep.

## Redraw only when needed

```y,ui alt="The timer window shows a tick count after the first interval."
import std.ui;
ui.window("Timer", 290, 88)
let ticks = 0
while ui.frame() {
    if ui.every(1000) { ticks += 1 }
    ui.title(f"Ticks: {ticks}")
}
```

The timer gives the otherwise idle window a reason to wake up. It is not a guarantee of exact wall-clock time. Use `ui.dt()` for the elapsed time of a frame and `ui.redraw()` when another frame is needed immediately. `smooth` approaches a numeric target; an element's `follow` supplies a transition for a Boolean state. Avoid a continuous redraw loop for a static document.

## Handle a close request

```y,ui alt="Draft in progress, before any request to close the window."
import std.ui;
ui.window("Draft", 340, 148)
let confirm = false
while ui.frame() {
    if ui.close_asked() { confirm = true }
    ui.text("Draft in progress")
    if confirm {
        if ui.button("Discard and quit").danger().clicked() {
            ui.quit()
        }
        if ui.button("Keep editing").clicked() { confirm = false }
    }
}
```

Calling `close_asked` tells the library that the program will decide when to close. Do not call it and then ignore the answer. `quit` asks the window loop to end. In contrast, `close` dismisses an open dialog or popup. Use `set_title` to update the window caption, for example to mark unsaved edits.

## Verify an action without a screen

```y,native
import std.ui;
ui.headless(360, 180)
let presses = 0
def step() -> void {
    if ui.frame() {
        if ui.key("ctrl+k") { presses += 1 }
    }
}
for i in 0..40 { step() }
ui.send_key("ctrl+k")
for i in 0..40 { step() }
println(presses)
```

```output
1
```

The count should not grow again as more frames pass. For scroll behavior, move the pointer over the intended view with `send_move` and send a wheel event with `send_wheel`. `backend` and `frames_drawn` can help distinguish a missing window from a gesture that reached the wrong element.
