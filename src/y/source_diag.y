import json;
import render from "./diag_render.y";

let diagnostic_json = false;

let diagnostic_pending: [render.DiagNote] = [];

def diagnostic_json_line(code: str, severity: str, msg: str, file: str, line: long, col: long) -> void {
    eprint("{\"code\":\"" + code + "\",\"severity\":\"" + severity + "\",\"message\":\"" + json.escape(msg)
        + "\",\"file\":\"" + json.escape(file) + "\",\"line\":" + line as str + ",\"column\":" + col as str + "}\n");
};

def diagnostic_configure(prefs: { str => str }) -> void {
    render.diag_render_configure(prefs);
};

def diagnostic_set_mode(mode: str) -> void {
    render.diag_render_set_mode(mode);
};

def diagnostic_set_color(mode: str) -> void {
    render.diag_render_set_color(mode);
};

def diagnostic_enabled() -> bool {
    !diagnostic_json && render.diag_render_enabled()
};

def diagnostic_begin() -> void {
    diagnostic_pending = [];
};

// `location` is the compact position prefix without the column: `line` for
// the root file in bare mode, or `file:line` otherwise.
def diagnostic_add(code: str, severity: str, msg: str, file: str, line: long, col: long,
    location: str, help: str = "") -> void {
    let n: render.DiagNote = { code: code, severity: severity, msg: msg, file: file,
        line: line, col: col, location: location, help: help };
    diagnostic_pending += n;
};

def diagnostic_flush() -> void {
    if (len(diagnostic_pending) == 0) { return; };
    if (diagnostic_json) {
        foreach (n in diagnostic_pending) {
            diagnostic_json_line(n.code, n.severity, n.msg, n.file, n.line, n.col);
        };
    } else {
        render.diag_render_notes(diagnostic_pending);
    };
    diagnostic_pending = [];
};

def diagnostic_emit(code: str, severity: str, msg: str, file: str, line: long, col: long,
    location: str, help: str = "") -> void {
    diagnostic_begin();
    diagnostic_add(code, severity, msg, file, line, col, location, help);
    diagnostic_flush();
};

def diagnostic_fatal(code: str, msg: str, text: str, file: str = "", line: long = 0, col: long = 0) -> void {
    if (diagnostic_json) {
        diagnostic_json_line(code, "error", msg, file, line, col);
    } else if (diagnostic_enabled() && len(file) > 0 && line > 0) {
        let location = file + ":" + line as str;
        diagnostic_emit(code, "error", msg, file, line, col, location);
    } else {
        eprint(text + "\n");
    };
    exit(1);
};
