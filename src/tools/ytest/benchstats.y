// A row is one workload and one metric. Never combine different units.
import math;
import algo;

export { output, median, summarize, Interval, delta, count }

// Only these two workloads print their own stopwatch. Keep the row names,
// numerical sinks, checks and all other output (including final newline).
def output(src: str, text: str) -> str {
    let suffix = src.ends_with("/bench/y/fmath.y") ? " ns/element" : " ns/call";
    if !src.ends_with("/bench/y/fmath.y") && !src.ends_with("/bench/y/tmath.y") { return text }
    let lines = text.split("\n");
    for i, line in lines {
        let colon = line.index_of(":");
        if colon >= 0 && line.ends_with(suffix) {
            let value = line[colon + 1:len(line) - len(suffix)].trim();
            if (value to float) != none { lines[i] = line[:colon + 1] + suffix }
        }
    }
    join(lines, "\n") + (text.ends_with("\n") ? "\n" : "")
}

def median(xs: [long]) -> long {
    let mid = len(xs) / 2;
    let upper = algo.kth_smallest(xs, mid)!;
    len(xs) % 2 == 1 ? upper : (algo.kth_smallest(xs, mid - 1)! + upper) / 2
}

// Parts per million, positive = more time/work. Inputs are positive microseconds.
def delta(b: long, n: long) -> long { (n - b) * 1000000 / b }
type Interval = { change: long, low: long, high: long, verdict: str }

// Two-sided distribution-free 95% median interval by inversion of the sign
// test. Requires 6..200 independent pairs. No sequential stopping on the CI.
def summarize(ratios: [long]) -> Interval {
    let n = len(ratios);
    if n < 6 || n > 200 { eprintln("invalid pair count"); exit(2) }
    let mass = 1.0;
    for i in 0..n { mass *= 0.5 }
    let tail = 0.0;
    let k = 0;
    while tail + mass <= 0.025 {
        tail += mass;
        mass = mass * ((n - k) to float)! / ((k + 1) to float)!;
        k++
    }
    let lo = algo.kth_smallest(ratios, k - 1)!;
    let hi = algo.kth_smallest(ratios, n - k)!;
    { change: median(ratios), low: lo, high: hi,
      verdict: lo > 0 ? "REGRESSION" : hi < 0 ? "WIN" : "inconclusive" }
}

// Estimate cost and jitter from separate pilot pairs. Spend at most ~2s
// per row beyond the requested minimum, with more pairs for short/noisy rows.
def count(rounds: long, elapsed: long, spread: long) -> long {
    let wanted = spread > 50000 ? 32 : spread > 15000 ? 16 : 8;
    let budget = 4000000 / (elapsed + 1);
    let n = math.max(math.max(6, rounds), math.min(wanted, budget));
    n + n % 2
}
