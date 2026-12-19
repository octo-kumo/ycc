// expect-error: let 'untyped': expected
// expect-error: record field 'down': expected bool, got str
import gui;
let untyped: gui.Event = { kind: 4, a: 3, b: 5, c: 3, d: 1 };
let bad_button: gui.Button = { x: 3, y: 5, button: gui.BTN_RIGHT, down: "yes" };
