import http_server;

let args = argv();
let port = tolong(args[1])!;
let limit = if (len(args) > 2) { tolong(args[2])! } else { 2 };

def handler(req: str) -> str { http_server.response(200, "http-ok") };

if let some(err) = http_server.serve(port, handler, limit) {
    print(err.operation, ": ", err.code);
    exit(1);
};
