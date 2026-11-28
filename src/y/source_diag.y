import json;

let diagnostic_json = false;

def diagnostic_json_line(code: str, severity: str, msg: str, file: str, line: long, col: long) -> void {
    eputs("{\"code\":\"" + code + "\",\"severity\":\"" + severity + "\",\"message\":\"" + json.escape(msg)
        + "\",\"file\":\"" + json.escape(file) + "\",\"line\":" + tostring(line) + ",\"column\":" + tostring(col) + "}\n");
};

def diagnostic_fatal(code: str, msg: str, text: str, file: str = "", line: long = 0, col: long = 0) -> void {
    if (diagnostic_json) { diagnostic_json_line(code, "error", msg, file, line, col); }
    else { puts(text + "\n"); };
    exit(1);
};
