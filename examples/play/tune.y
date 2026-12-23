// A plucked string (Karplus-Strong): a burst of noise goes round a delay line
// and loses its high notes on the way. Listen, and watch the waveform.
import std.random;
import std.audio;

const RATE = 22050;
const STEP = 5000;      // samples between two plucks
let rng = random.seeded(7);

// `count` samples of a string tuned to `hz`, added to `mix`.
def pluck(mix: [float], at: long, hz: float) {
    let line: [float] = range((RATE as float / hz) as long).map(_ => (random.below(rng, 2001) - 1000) as float / 1000.0);
    let n = len(line);
    for i in 0..RATE {
        if at + i >= len(mix) { break }
        let v = line[i % n];
        line[i % n] = (v + line[(i + 1) % n]) * 0.498;
        mix[at + i] += v * 0.3;
    }
}

let notes = [261.6, 329.6, 392.0, 523.3, 392.0, 329.6, 293.7, 349.2, 440.0, 587.3, 440.0, 349.2, 261.6, 329.6, 392.0, 523.3];
let mix: [float] = range(len(notes) * STEP + RATE).map(_ => 0.0);
for i in 0..len(notes) { pluck(mix, i * STEP, notes[i]) }

if let { value: out } = audio.open_output(RATE, 1) {
    let chunk: [byte] = [];
    for v in mix {
        let s = (clamp(v, -1.0, 1.0) * 32000.0) as long;
        chunk += (s & 255) as byte;
        chunk += ((s >> 8) & 255) as byte;
        if len(chunk) == 4096 { audio.write(out, chunk); chunk = [] }
    }
    audio.write(out, chunk);
    audio.drain(out);
    audio.close(out);
} else { println("No sound device here.") }
