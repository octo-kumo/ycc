// Linux descriptor operations. The returned File owns the descriptor.
import fs;
import io;

/** Open an existing path without following a symlink in any component. */
def open_path(path: str) -> fs.OpenResult {
    if (path.contains("\x00")) { return io.error("open_path", io.INVALID); };
    let fd = os_call("y_os_open_path", path);
    if (fd < 0) { return io.error("open_path", fd); };
    let opened: fs.Opened = { value: fs.from_fd(fd) };
    opened
};

/** Borrow a file and return its mount ID as reported by statx. */
def mount_id(file: fs.File) -> io.CountResult {
    if (file.fd < 0) { return io.error("mount_id", io.CLOSED); };
    let id = os_call("y_os_mount_id", file.fd);
    // Some statx implementations advertise the mask but omit the value.
    // fdinfo also addresses the open file, without resolving the path again.
    if (id == 0 || id == -95 || id == -38) {
        let lines = try fs.read_lines("/proc/self/fdinfo/" + file.fd as str, 4096);
        for line in lines {
            if (line.starts_with("mnt_id:")) {
                let parsed = line[7:].trim() to long;
                if (parsed != none) { id = parsed!; };
            };
        };
        if (id <= 0) { return io.error("mount_id", -95); };
    };
    if (id < 0) { return io.error("mount_id", id); };
    let result: io.Count = { value: id };
    result
};

export { open_path, mount_id };
