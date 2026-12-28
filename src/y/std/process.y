// Child processes. The owner closes the child; its three streams are borrowed.
import io;
import fs;
import env;

export {
    Command, Status, Child, Output, Error,
    command, shell, run, succeeded, start, close, communicate, capture
};

type Command = { program: str, args: [str], via_shell: bool };
type Status = { code: long, signal: long };
type Child = { pid: long, stdin: io.Writer, stdout: io.Reader, stderr: io.Reader,
    close_input: () -> Result<void, io.Error>, close_output: () -> Result<void, io.Error>, close_error: () -> Result<void, io.Error>,
    status: Status? };
type Output = { status: Status, stdout: [byte], stderr: [byte] };
type Error = { operation: str, code: long, status: Status? };

/** Execute a program directly. Each element is one argument, excluding argv[0]. */
def command(program: str, args: [str]) -> Command {
    { program: program, args: args, via_shell: false }
};

/** Interpret a trusted command as shell source, including redirections. */
def shell(script: str) -> Command {
    { program: script, args: [], via_shell: true }
};

// In a quoted Windows argument, double backslashes before a quote or the
// closing delimiter. Backslashes elsewhere are literal. An empty word is "".
def windows_word(word: str) -> str {
    let out = "\"";
    let slashes = 0;
    for i in 0..len(word) {
        if (word[i] == '\\') { slashes++; continue; };
        if (word[i] == '"') { slashes = 2 * slashes + 1; };
        while (slashes > 0) { out += '\\'; slashes--; };
        out += word[i];
    };
    for i in 0..2 * slashes { out += '\\'; };
    out + "\""
};

// The storage is immutable after taking the addresses; it must stay live
// through the syscall, not just through construction of the pointer array.
type Vector = { storage: [byte], pointers: [long] };
def vector(words: [str]) -> Vector {
    let data = bytes(join(words, "\x00") + "\x00");
    let pointers: [long] = [];
    let pos = 0;
    foreach (word in words) {
        pointers += ptr_addr(&data[pos]);
        pos += len(word) + 1;
    };
    pointers += 0;
    { storage: data, pointers: pointers }
};

// Windows temporarily marks the child's three handles inheritable. Serialize
// that interval, not the child's lifetime or any of the pipe transfers.
let inherit_guard = mutex();

def launch(cmd: Command, input: long, output: long, errors: long) -> long {
    if (cmd.program.contains("\x00") || (!cmd.via_shell && len(cmd.program) == 0)) { return io.INVALID; };
    foreach (arg in cmd.args) { if (arg.contains("\x00")) { return io.INVALID; }; };
    if (os_call("y_os_environ", 0, 0) == -2) {
        let line = "";
        if (cmd.via_shell) {
            line = "cmd.exe /d /s /c \"" + cmd.program + "\"";
        } else {
            if (cmd.program.contains("\"")) { return io.INVALID; };
            line = windows_word(cmd.program);
            foreach (arg in cmd.args) { line += " " + windows_word(arg); };
        };
        let text = bytes(line);
        text += 0;
        return lock inherit_guard { os_call("y_os_spawn", &text[0], 0, 0, input, output, errors) };
    };
    let entries = env.entries();
    let paths: [str] = [];
    let args: [str] = [];
    if (cmd.via_shell) {
        paths += "/bin/sh";
        args = ["/bin/sh", "-c", cmd.program];
    } else {
        args = cmd.program + cmd.args;
        if (cmd.program.contains("/")) {
            paths += cmd.program;
        } else {
            let path = "/usr/bin:/bin";
            foreach (entry in entries) {
                if (entry.starts_with("PATH=")) { path = entry[5:]; break; };
            };
            foreach (dir in split(path, ":")) {
                if (dir == "") { paths += cmd.program; } else { paths += dir + "/" + cmd.program; };
            };
        };
    };
    let names = vector(paths);
    let av = vector(args);
    let ep = vector(entries);
    os_call("y_os_spawn", &names.pointers[0], &av.pointers[0], &ep.pointers[0], input, output, errors)
};

def reap(pid: long) -> Result<Status, io.Error> {
    let status: [long; 1] = [0; 1];
    let w = os_call("y_os_wait4", pid, &status[0]);
    while (w == -4) { w = os_call("y_os_wait4", pid, &status[0]); };
    if (w < 0) { return { error: io.error("wait", w) }; };
    let signal = status[0] & 127;
    let code = if (signal == 0) { status[0] >>> 8 } else { -1 };
    { value: { code: code, signal: signal } }
};

/** Run with inherited stdin, stdout and stderr. A nonzero exit is still a status. */
def (cmd: Command) run() -> Result<Status, io.Error> {
    y_stdin_sync();
    let pid = launch(cmd, -1, -1, -1);
    if (pid < 0) { return { error: io.error("spawn", pid) }; };
    reap(pid)
};

/** True only for a normal exit with code zero. */
def succeeded(result: Result<Status, io.Error>) -> bool {
    match result { { value: s } => s.code == 0, { error: _ } => false }
};

// Linux child stdin is a socket pair so a disconnected reader results in
// EPIPE rather than a fatal SIGPIPE. Windows uses an ordinary file handle.
def input_writer(pipe: fs.File) -> io.Writer {
    if (os_call("y_os_environ", 0, 0) == -2) { return pipe.writer(); };
    def write(buf: [byte], offset: long, count: long) -> long {
        if (pipe.fd < 0) { return io.CLOSED; };
        if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
        if (count == 0) { return 0; };
        os_call("y_os_send", pipe.fd, &buf[offset], count, 16384)
    };
    { write: write }
};

/** Start with three independent pipes. Drain both outputs concurrently when
writing unbounded input; communicate does this and reaps the child. */
def (cmd: Command) start() -> Result<Child, io.Error> {
    let pairs: [long; 3] = [0; 3];
    for i in 0..3 {
        let code = os_call("y_os_pipe", i == 0, &pairs[i]);
        if (code < 0) {
            for j in 0..i {
                os_call("y_os_close", pairs[j] & 4294967295);
                os_call("y_os_close", pairs[j] >>> 32);
            };
            return { error: io.error("pipe", code) };
        };
    };
    let input = pairs[0] & 4294967295;
    let output = pairs[1] >>> 32;
    let errors = pairs[2] >>> 32;
    let pid = launch(cmd, input, output, errors);
    os_call("y_os_close", input);
    os_call("y_os_close", output);
    os_call("y_os_close", errors);
    let pin = fs.from_fd(pairs[0] >>> 32);
    let pout = fs.from_fd(pairs[1] & 4294967295);
    let perr = fs.from_fd(pairs[2] & 4294967295);
    if (pid < 0) {
        pin.close();
        pout.close();
        perr.close();
        return { error: io.error("spawn", pid) };
    };
    let child: Child = { pid: pid, stdin: input_writer(pin), stdout: pout.reader(), stderr: perr.reader(),
        close_input: def () -> Result<void, io.Error> { pin.close() },
        close_output: def () -> Result<void, io.Error> { pout.close() },
        close_error: def () -> Result<void, io.Error> { perr.close() }, status: none };
    { value: child }
};

/** Close all three streams and wait once. Repeated calls return the saved status. */
def (child: Child) close() -> Result<Status, io.Error> {
    if let some(status) = child.status {
        return { value: status };
    };
    let input = child.close_input();
    let output = child.close_output();
    let errors = child.close_error();
    let result = reap(child.pid);
    match result {
        { value: done } => { child.status = some(done); },
        { error: err } => { return { error: err }; }
    };
    if let {error: e} = input { return { error: io.error("close stdin", e.code) }; };
    if let {error: e} = output { return { error: io.error("close stdout", e.code) }; };
    if let {error: e} = errors { return { error: io.error("close stderr", e.code) }; };
    result
};

// Close the failed reader immediately, before joining any other thread. In
// particular a limit error must not leave a child blocked writing to a full pipe.
def drain(stream: io.Reader, finish: () -> Result<void, io.Error>, limit: long) -> Result<[byte], io.Error> {
    let result = stream.read_all(limit);
    let closed = finish();
    if let {error: e} = closed { return { error: io.error("close", e.code) }; };
    result
};

def feed(child: Child, data: [byte]) -> Result<long, io.Error> {
    let result = child.stdin.write_all(data);
    let closed = child.close_input();
    if let {error: e} = closed { return { error: io.error("close", e.code) }; };
    result
};

def failed(op: str, code: long, status: Status?) -> Result<Output, Error> {
    { error: { operation: op, code: code, status: status } }
};

/** Consume the child, feeding stdin while draining stdout and stderr. The
limit is per output stream; a transfer failure retains the reaped status. */
def (child: Child) communicate(input: [byte], max_bytes: long = 16777216) -> Result<Output, Error> {
    if (max_bytes < 0) {
        child.close();
        return failed("limit", io.INVALID, child.status);
    };
    let errors = spawn { drain(child.stderr, child.close_error, max_bytes) };
    let transfer = if (len(input) == 0) {
        let sent = feed(child, input);
        { sent: sent, out: drain(child.stdout, child.close_output, max_bytes) }
    } else {
        let send = spawn { feed(child, input) };
        let out = drain(child.stdout, child.close_output, max_bytes);
        { sent: join send, out: out }
    };
    let err = join errors;
    let done = child.close();
    let stdout: [byte] = [];
    let stderr: [byte] = [];
    match transfer.out {
        { value: ok } => { stdout = ok; },
        { error: e } => { return failed(e.operation + " stdout", e.code, child.status); }
    };
    match err {
        { value: ok } => { stderr = ok; },
        { error: e } => { return failed(e.operation + " stderr", e.code, child.status); }
    };
    match transfer.sent {
        { value: _ } => {},
        { error: e } => { return failed(e.operation + " stdin", e.code, child.status); }
    };
    match done {
        { error: e } => failed(e.operation, e.code, child.status),
        { value: ok } => { value: { status: ok, stdout: stdout, stderr: stderr } }
    }
};

/** Run and return both output streams and the termination status. */
def (cmd: Command) capture(input: [byte], max_bytes: long = 16777216) -> Result<Output, Error> {
    if (max_bytes < 0) { return failed("limit", io.INVALID, none); };
    match cmd.start() {
        { value: ok } => ok.communicate(input, max_bytes),
        { error: e } => failed(e.operation, e.code, none)
    }
};
