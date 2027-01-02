// Qualifiers written in a packed template must not depend on the caller's
// package bindings or local variables, even at the specialization site.
import std.input as controls;
import { Actions as Mapping, key } from std.input;
import std.window;
import std.test as checks;

enum Order { Defend, March }
let input = 15
let keys = new controls.Actions<Order>()
keys.bind(Order.Defend, controls.key(input))
keys.feed({ kind: window.KEY, a: input, b: 1, c: 0, d: 0 })
let local = new Mapping<long>()
local.bind(3, key('A'))
assert keys.held(Order.Defend) && !local.held(3)
let spy = checks.mock<long, long>(x => x + 1)
assert spy.f(4) == 5 && spy.calls_here() == [4]
assert keys.axis(Order.March, Order.Defend) == 1
println("ok")
