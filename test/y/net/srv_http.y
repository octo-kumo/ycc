import http_server;

let args = argv();
let port = (args[1] to long)!;
let limit = if (len(args) > 2) { (args[2] to long)! } else { 2 };

def handler(req: str) -> str { http_server.response(200, "http-ok") };

if let some(err) = http_server.serve(port, handler, limit) {
    println(err.operation, ": ", err.code);
    exit(1);
};
