import std.game;

let sixty = new game.Clock()
let n = 0
def tick() -> void { n++; }
for i in 0..1000 { sixty.advance(1000, tick) }
assert n == 60 && sixty.ticks == 60 && sixty.alpha == 0
let c = new game.Clock(20, max_steps: 2)
assert c.advance(25000, tick) == 0 && c.alpha == 0.5
c.speed = 4
assert c.advance(50000, tick) == 2 && c.pending == 2 && c.alpha == 1
c.paused = true
assert c.advance(1000000, tick) == 0 && c.pending == 2
c.step(tick)
assert c.ticks == 3 && c.pending == 2
c.paused = false
assert c.advance(0, tick) == 2 && c.pending == 0 && c.alpha == 0.5
c.speed = 0.125
assert c.advance(200000, tick) == 1 && c.alpha == 0
assert c.advance(1200000, () => { tick(); c.paused = true; }) == 1
assert c.pending == 2 && c.paused && c.discard_backlog() == 2
assert c.pending == 0 && c.ticks == 7 && n == 67
let long_sleep = new game.Clock(4096, max_steps: 1)
long_sleep.speed = 128
assert long_sleep.advance(86400000000, tick) == 1
assert long_sleep.pending == 86400 * 4096 * 128 - 1 && long_sleep.alpha == 1
println("fixed steps ok")
