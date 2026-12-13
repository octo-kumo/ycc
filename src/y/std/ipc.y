// std/ipc.y — Unix-domain stream sockets. Use net.reader, net.writer,
// net.wait_readable and net.close exactly as for a TCP connection.
import io;
import net;

export { connect };

/** Connect to a filesystem socket. The returned socket belongs to the caller. */
def connect(path: str) -> net.SocketResult {
    if (len(path) > 107) { return io.error("Unix socket path", -36); };
    if (len(path) == 0) { return io.error("Unix socket path", io.INVALID); };
    let a: [byte; 110] = [0; 110];
    a[0] = 1;
    for i in 0..len(path) {
        if (path[i] == 0) { return io.error("Unix socket path", io.INVALID); };
        a[2 + i] = path[i];
    };
    let fd = os_call("y_os_socket", 1, 524289, 0);
    if (fd < 0) { return io.error("Unix socket", fd); };
    let code = os_call("y_os_connect", fd, &a[0], 3 + len(path));
    if (code < 0) {
        os_call("y_os_closesocket", fd);
        return io.error("connect Unix socket", code);
    };
    let ok: net.Connected = { value: { handle: fd } };
    ok
};
