// Terminal presentation. The runner still validates the complete event log
// and supplies final statuses for scopes that never emitted an end event.
import tui;
import env;
import fs;
import io;
import cfg from "./config.y";

export { Progress, new_progress, register, complete, draw, observe, finish_progress, paint }

type Progress = {
    mode: str, pretty: bool, color: bool, error_color: bool,
    cases: [str], groups: {str => bool}, seen: {str => bool},
    current: str, next_case: long, passed: long, failed: long, skipped: long, blocked: long,
    history: [str], failures: [str], pinned: long, drawn: long, tick: long,
    offset: long, pending: str, buffer: [byte]
}

def new_progress(mode: str, json_flag: bool, colors: str) -> Progress {
    let terminal = !json_flag && tui.is_tty(1)
    if !terminal { mode = "summary" }
    else {
        let prefs = cfg.preferences()
        if !mode { mode = prefs["output.test_progress"] ?? "summary" }
        if !colors { colors = prefs["diagnostics.color"] ?? "auto" }
    }
    let color = !json_flag && !(env.get("NO_COLOR") ?? "") &&
        (colors == "always" || (terminal && colors != "never"))
    if mode != "summary" && tui.size().rows < 2 { mode = "summary" }
    { mode, pretty: terminal || color, color, error_color: color && (colors == "always" || tui.is_tty(2)),
      cases: [], groups: {}, seen: {}, current: "", next_case: 0,
      passed: 0, failed: 0, skipped: 0, blocked: 0, history: [], failures: [],
      pinned: 0, drawn: 0, tick: 0, offset: 0, pending: "", buffer: io.buffer(mode == "summary" ? 0 : 8192) }
}

def paint(on: bool, label: str, text: str) -> str {
    if !on { return text }
    let code = if label == "PASS" { "1;32" }
        else if label == "FAIL" || label == "ERROR" { "1;31" }
        else if label == "SKIP" || label == "BLOCK" { "1;33" }
        else if label == "RUN" { "1;36" }
        else { "2" }
    "\x1b[" + code + "m" + text + "\x1b[0m"
}

def register(p: Progress, id: str, group: bool) -> void {
    p.groups[id] = group
    if !group { p.cases += id }
}

def complete(p: Progress, id: str, status: str) -> void {
    if id in p.seen || !(status in ["pass", "fail", "skip", "blocked"]) { return; }
    let some(group) = p.groups[id] else { return; }
    p.seen[id] = true
    if group && status != "fail" { return; }
    if !group {
        if status == "pass" { p.passed++ }
        if status == "fail" { p.failed++ }
        if status == "skip" { p.skipped++ }
        if status == "blocked" { p.blocked++ }
    }
    if p.mode != "rolling" { return; }
    if status == "fail" { p.failures += "FAIL  " + id }
    else { p.history += (status == "pass" ? "PASS  " : status == "skip" ? "SKIP  " : "BLOCK ") + id }
}

// Consume only complete records, retaining partial writes between ticks.
def observe(p: Progress, path: str) -> void {
    let { value: file } = fs.open(path) else { return; }
    defer { file.close(); }
    if let { error: _ } = file.seek(p.offset) { return; }
    while true {
        let n = file.read_into(p.buffer, 0, len(p.buffer))
        if n <= 0 { break }
        p.offset += n
        let text = p.pending + from_bytes(p.buffer[:n])
        let end = text.last_index_of("\n") + 1
        p.pending = text[end:]
        for line in split(text[:end], "\n") {
            if line.starts_with("S\t") && line[2:] in p.groups { p.current = line[2:] }
            if line.starts_with("E\t") {
                let fields = split(line, "\t")
                if len(fields) >= 5 { complete(p, fields[1], fields[2]) }
            }
        }
    }
}

// Keep the status and the test name when the path would fill the row.
def case_line(line: str, width: long, color: bool) -> str {
    let b = bytes(line)
    for i in 0..len(b) { if b[i] < 32 || b[i] == 127 { b[i] = '?' } }
    let s = from_bytes(b)
    if width <= 7 { return tui.clip_right(s, width); }
    if tui.cell_width(s) > width { s = s[:6] + "…" + tui.clip_left(s[6:], width - 7) }
    // Clip before adding ANSI sequences so they never take up cells.
    paint(color, trim(s[:6]), s[:6]) + s[6:]
}

// Only the tail is transient. Move older failures into ordinary scrollback
// when the pinned stack would crowd out the current case and counters.
def render(p: Progress, final_frame: bool) -> void {
    let size = tui.size()
    let width = max(1, size.cols - 1)
    let out = "\r"
    if p.drawn > 1 { out += "\x1b[" + (p.drawn - 1) as str + "A" }
    if p.drawn { out += "\x1b[J" }
    let lines: [str] = []
    let count = (p.passed + p.failed + p.skipped + p.blocked) as str + "/" + len(p.cases) as str
    if p.mode == "rolling" {
        let upcoming = min(3, max(0, size.rows - 2))
        while len(p.failures) - p.pinned > max(0, size.rows - 2 - upcoming) {
            p.history += p.failures[p.pinned]; p.pinned++
        }
        if len(p.history) {
            out += join(p.history.map(line => case_line(line, width, p.color)), "\n") + "\n"
            p.history = []
        }
        if !final_frame {
            for i in p.pinned..len(p.failures) { lines += p.failures[i] }
            if size.rows >= 2 { lines += "RUN   " + p.current }
            while p.next_case < len(p.cases) && p.cases[p.next_case] in p.seen { p.next_case++ }
            let limit = len(lines) + upcoming
            for i in p.next_case..len(p.cases) {
                if len(lines) >= limit { break }
                let id = p.cases[i]
                if id != p.current && !(id in p.seen) { lines += "NEXT  " + id }
            }
            lines = lines.map(line => case_line(line, width, p.color))
            lines += tui.clip_right(count + " · " + p.passed as str + " passed · " + p.failed as str + " failed · "
                + p.skipped as str + " skipped · " + p.blocked as str + " blocked", width)
        }
    } else if !final_frame {
        let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
        lines += paint(p.color, "RUN", tui.clip_right(frames[p.tick % len(frames)] + " " + count, width))
        p.tick++
    }
    p.drawn = len(lines)
    print(out + join(lines, "\n"))
}

def draw(p: Progress) -> void { render(p, false) }
def finish_progress(p: Progress) -> void {
    if p.mode == "simple" { draw(p) }
    render(p, true)
}
