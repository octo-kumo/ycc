// Framing owns its read buffer and preserves exact body bytes.
import rpc from "../../../y/lsp/rpc.y";

def reader(text: str) -> In { { buf: bytes(text), pos: 0, eof: true } }
let r = reader("cOnTeNt-LeNgTh: 2\r\nX-Other: ignored\r\n\r\néContent-Length: 3\n\nabc");
println("UTF-8 body: " + rpc.read_frame(r, -1)!);
println("next frame: " + rpc.read_frame(r, -1)!);
println("EOF: " + !is_some(rpc.read_frame(r, -1)) as str);
rpc.in_fill(r, -1);
println("consumed released: " + (len(r.buf) == 0 && r.pos == 0) as str);
let partial = reader("oldNEXT");
partial.pos = 3;
rpc.in_fill(partial, -1);
println("unread retained: " + from_bytes(partial.buf));
println("truncated body: " + rpc.read_frame(reader("Content-Length: 8\r\n\r\nshort"), -1)!);
println("empty stream: " + !is_some(rpc.read_frame(reader(""), -1)) as str);
println("header spaces: [" + rpc.header_value("CONTENT-LENGTH:   42", "content-length") + "]");
println("wrong header: [" + rpc.header_value("Content-Lengthy: 4", "content-length") + "]");

// Force several refills without creating a file in the checkout.
let fd = syscall(319, "lsp-framing", 1);
if (fd < 0) { eprint("memfd failed"); exit(1); };
let body = "x".repeat(150000);
fs.write_all(fs.from_fd(fd), bytes("Content-Length: " + len(body) as str + "\r\n\r\n" + body));
syscall(8, fd, 0, 0);
let stream = rpc.in_new();
println("large body exact: " + (rpc.read_frame(stream, fd)! == body) as str);
println("buffer bounded: " + (len(stream.buf) <= 65536) as str);
fs.close(fs.from_fd(fd));
